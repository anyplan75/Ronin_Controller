// 송출용 I420 축소·회전. NDI·안드로이드 없이 PC에서도 시험할 수 있게 따로 둔다(test/test_i420_convert.cpp).
#pragma once

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <vector>

namespace i420 {

/// 축소본 한 칸이 덮는 원본 칸들과 비중. 비중의 합은 항상 256.
struct AreaAxis {
    std::vector<int> start;
    std::vector<int> count;
    std::vector<int> offset;
    std::vector<uint16_t> weight;

    void build(int src, int dst) {
        start.resize(dst);
        count.resize(dst);
        offset.resize(dst);
        weight.clear();
        for (int d = 0; d < dst; ++d) {
            // 축소본 칸 d의 범위를 원본 좌표 × dst 로 나타낸 정수 구간 [lo, hi).
            const int64_t lo = static_cast<int64_t>(d) * src;
            const int64_t hi = lo + src;
            const int first = static_cast<int>(lo / dst);
            const int last = static_cast<int>((hi - 1) / dst);
            start[d] = first;
            count[d] = last - first + 1;
            offset[d] = static_cast<int>(weight.size());
            // 누적 비율을 반올림한 뒤 차이를 쓴다. 이렇게 하면 합이 정확히 256이라 밝기가 변하지 않는다.
            int prev = 0;
            for (int s = first; s <= last; ++s) {
                const int64_t end = std::min<int64_t>(hi, static_cast<int64_t>(s + 1) * dst);
                const int cum = static_cast<int>(((end - lo) * 256 + src / 2) / src);
                weight.push_back(static_cast<uint16_t>(cum - prev));
                prev = cum;
            }
        }
    }
};

/// 변환에 쓰는 임시 공간. 프레임마다 다시 할당하지 않게 호출하는 쪽이 들고 있는다.
struct Scratch {
    AreaAxis ax, ay;
    int axSrc = 0, axDst = 0, aySrc = 0, ayDst = 0;
    std::vector<uint16_t> rowSum;
    std::vector<uint8_t> scaled;
};

/// 한 면을 면적 평균으로 줄인다. 덮는 원본 칸을 모두 비중대로 섞어 사선 톱니를 없앤다.
inline void scalePlaneArea(
    const uint8_t* src, int sw, int sh, int sstride,
    uint8_t* dst, int dw, int dh, int dstride, Scratch& s
) {
    if (s.axSrc != sw || s.axDst != dw) {
        s.ax.build(sw, dw);
        s.axSrc = sw;
        s.axDst = dw;
    }
    if (s.aySrc != sh || s.ayDst != dh) {
        s.ay.build(sh, dh);
        s.aySrc = sh;
        s.ayDst = dh;
    }
    if (s.rowSum.size() < static_cast<size_t>(sw)) s.rowSum.resize(sw);
    uint16_t* sum = s.rowSum.data();
    for (int y = 0; y < dh; ++y) {
        // 세로 먼저: 255 × 256 = 65280 이라 16비트에 들어간다.
        const uint16_t* wy = s.ay.weight.data() + s.ay.offset[y];
        for (int k = 0; k < s.ay.count[y]; ++k) {
            const uint8_t* row = src + static_cast<ptrdiff_t>(s.ay.start[y] + k) * sstride;
            const uint16_t w = wy[k];
            if (k == 0) {
                for (int x = 0; x < sw; ++x) sum[x] = static_cast<uint16_t>(row[x] * w);
            } else {
                for (int x = 0; x < sw; ++x) sum[x] = static_cast<uint16_t>(sum[x] + row[x] * w);
            }
        }
        uint8_t* out = dst + static_cast<ptrdiff_t>(y) * dstride;
        for (int x = 0; x < dw; ++x) {
            const uint16_t* wx = s.ax.weight.data() + s.ax.offset[x];
            const uint16_t* from = sum + s.ax.start[x];
            uint32_t acc = 32768;
            for (int k = 0; k < s.ax.count[x]; ++k) acc += static_cast<uint32_t>(from[k]) * wx[k];
            out[x] = static_cast<uint8_t>(acc >> 16);
        }
    }
}

/// 한 면을 시계 방향으로 0/90/180/270도 돌린다. 90·270이면 결과는 h×w. 결과는 빈틈없이 채운다.
inline void rotatePlane(const uint8_t* src, int w, int h, int sstride, uint8_t* dst, int degrees) {
    if (degrees == 0) {
        for (int y = 0; y < h; ++y) {
            std::memcpy(dst + static_cast<ptrdiff_t>(y) * w, src + static_cast<ptrdiff_t>(y) * sstride, w);
        }
        return;
    }
    if (degrees == 180) {
        for (int y = 0; y < h; ++y) {
            const uint8_t* row = src + static_cast<ptrdiff_t>(y) * sstride;
            std::reverse_copy(row, row + w, dst + static_cast<ptrdiff_t>(h - 1 - y) * w);
        }
        return;
    }
    // 작은 네모 단위로 돌려 캐시를 덜 놓친다.
    constexpr int kBlock = 32;
    for (int by = 0; by < h; by += kBlock) {
        const int yEnd = std::min(by + kBlock, h);
        for (int bx = 0; bx < w; bx += kBlock) {
            const int xEnd = std::min(bx + kBlock, w);
            for (int y = by; y < yEnd; ++y) {
                const uint8_t* row = src + static_cast<ptrdiff_t>(y) * sstride;
                for (int x = bx; x < xEnd; ++x) {
                    const ptrdiff_t at = degrees == 90
                        ? static_cast<ptrdiff_t>(x) * h + (h - 1 - y)
                        : static_cast<ptrdiff_t>(w - 1 - x) * h + y;
                    dst[at] = row[x];
                }
            }
        }
    }
}

struct Planes {
    const uint8_t* y;
    const uint8_t* u;
    const uint8_t* v;
    int yStride;
    int uStride;
    int vStride;
    int width;
    int height;
};

inline size_t packedSize(int w, int h) {
    return static_cast<size_t>(w) * h + 2 * (static_cast<size_t>(w / 2) * (h / 2));
}

/// 줄인 다음 돌려서 dst에 Y·U·V 순서로 빈틈없이 쓴다. outW·outH는 **돌린 뒤** 크기이고 짝수여야 한다.
/// 원본보다 크게 키우지는 않는다. 원본이 홀수면 색차가 없는 마지막 줄·칸은 버린다.
inline bool convert(const Planes& in, int degrees, int outW, int outH, uint8_t* dst, Scratch& s) {
    if (degrees != 0 && degrees != 90 && degrees != 180 && degrees != 270) return false;
    const int sw = in.width & ~1;
    const int sh = in.height & ~1;
    const bool swap = degrees == 90 || degrees == 270;
    const int w = swap ? outH : outW;
    const int h = swap ? outW : outH;
    if (w < 2 || h < 2 || (w & 1) || (h & 1) || w > sw || h > sh) return false;

    const uint8_t* srcs[3] = {in.y, in.u, in.v};
    const int strides[3] = {in.yStride, in.uStride, in.vStride};
    uint8_t* out = dst;
    for (int p = 0; p < 3; ++p) {
        const int div = p == 0 ? 1 : 2;
        const int psw = sw / div, psh = sh / div, pw = w / div, ph = h / div;
        const size_t area = static_cast<size_t>(pw) * ph;
        if (pw == psw && ph == psh) {
            rotatePlane(srcs[p], pw, ph, strides[p], out, degrees);
        } else if (degrees == 0) {
            scalePlaneArea(srcs[p], psw, psh, strides[p], out, pw, ph, pw, s);
        } else {
            if (s.scaled.size() < area) s.scaled.resize(area);
            scalePlaneArea(srcs[p], psw, psh, strides[p], s.scaled.data(), pw, ph, pw, s);
            rotatePlane(s.scaled.data(), pw, ph, pw, out, degrees);
        }
        out += area;
    }
    return true;
}

} // namespace i420
