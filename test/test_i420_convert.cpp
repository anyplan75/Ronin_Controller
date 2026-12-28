// 안드로이드 Camera 송출용 축소·회전 시험. PC에서 돌린다.
//   c++ -std=c++17 -O2 -Wall -Wextra -o /tmp/t test/test_i420_convert.cpp && /tmp/t
//   /tmp/t --bench       : 이 PC에서의 한 장 처리 시간(폰 시간이 아님)
//   /tmp/t --images 폴더 : 사선 그림의 예전(최근접)·지금(면적 평균) 축소 결과를 PGM으로 저장
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

#include "../android/PhoneCam/app/src/main/cpp/i420_convert.h"

static int fails = 0;

static void expect(bool ok, const std::string& msg) {
  if (!ok) {
    std::printf("실패: %s\n", msg.c_str());
    fails++;
  }
}

using Plane = std::vector<uint8_t>;

// 비교 기준: 예전 Kotlin scaleI420Nearest·rotateI420와 같은 식.
static Plane oldNearest(const Plane& s, int sw, int sh, int dw, int dh) {
  Plane d((size_t)dw * dh);
  for (int y = 0; y < dh; y++)
    for (int x = 0; x < dw; x++) d[(size_t)y * dw + x] = s[(size_t)(y * sh / dh) * sw + x * sw / dw];
  return d;
}

static Plane oldRotate(const Plane& s, int w, int h, int deg) {
  Plane d((size_t)w * h);
  for (int y = 0; y < h; y++)
    for (int x = 0; x < w; x++) {
      size_t at = deg == 90 ? (size_t)x * h + (h - 1 - y)
                : deg == 270 ? (size_t)(w - 1 - x) * h + y
                : deg == 180 ? (size_t)(h - 1 - y) * w + (w - 1 - x)
                             : (size_t)y * w + x;
      d[at] = s[(size_t)y * w + x];
    }
  return d;
}

// 실수로 계산한 면적 평균. 정수 구현이 1단계 넘게 벗어나지 않는지 비교한다.
static double exactArea(const Plane& s, int sw, int sh, int dw, int dh, int dx, int dy) {
  double x0 = (double)dx * sw / dw, x1 = (double)(dx + 1) * sw / dw;
  double y0 = (double)dy * sh / dh, y1 = (double)(dy + 1) * sh / dh;
  double acc = 0;
  for (int y = (int)y0; y < sh && y < y1; y++)
    for (int x = (int)x0; x < sw && x < x1; x++) {
      double wx = std::min<double>(x + 1, x1) - std::max<double>(x, x0);
      double wy = std::min<double>(y + 1, y1) - std::max<double>(y, y0);
      if (wx > 0 && wy > 0) acc += wx * wy * s[(size_t)y * sw + x];
    }
  return acc / ((x1 - x0) * (y1 - y0));
}

struct Frame {
  int w, h;
  Plane y, u, v;
  Frame(int w_, int h_) : w(w_), h(h_), y((size_t)w_ * h_), u((size_t)(w_ / 2) * (h_ / 2)), v(u.size()) {}
  i420::Planes planes() const { return {y.data(), u.data(), v.data(), w, w / 2, w / 2, w, h}; }
};

static Frame noise(int w, int h) {
  Frame f(w, h);
  uint32_t s = 12345;
  auto next = [&] { s = s * 1664525u + 1013904223u; return (uint8_t)(s >> 24); };
  for (auto& p : f.y) p = next();
  for (auto& p : f.u) p = next();
  for (auto& p : f.v) p = next();
  return f;
}

static Plane part(const Plane& out, int w, int h, int which) {
  size_t y = (size_t)w * h, c = (size_t)(w / 2) * (h / 2);
  size_t at = which == 0 ? 0 : which == 1 ? y : y + c;
  return Plane(out.begin() + at, out.begin() + at + (which == 0 ? y : c));
}

static std::string label(int w, int h, int deg, int ow, int oh) {
  char b[96];
  std::snprintf(b, sizeof b, "%dx%d 회전%d -> %dx%d", w, h, deg, ow, oh);
  return b;
}

// 크기를 안 바꾸면 예전 회전 결과와 한 점도 다르지 않아야 한다.
static void testRotateMatchesOld() {
  for (auto [w, h] : {std::pair{1920, 1080}, {1280, 720}, {50, 34}, {2, 2}}) {
    Frame f = noise(w, h);
    for (int deg : {0, 90, 180, 270}) {
      int ow = deg % 180 ? h : w, oh = deg % 180 ? w : h;
      i420::Scratch s;
      Plane out(i420::packedSize(ow, oh));
      expect(i420::convert(f.planes(), deg, ow, oh, out.data(), s), "변환 실패 " + label(w, h, deg, ow, oh));
      expect(part(out, ow, oh, 0) == oldRotate(f.y, w, h, deg), "밝기 회전 " + label(w, h, deg, ow, oh));
      expect(part(out, ow, oh, 1) == oldRotate(f.u, w / 2, h / 2, deg), "U 회전 " + label(w, h, deg, ow, oh));
      expect(part(out, ow, oh, 2) == oldRotate(f.v, w / 2, h / 2, deg), "V 회전 " + label(w, h, deg, ow, oh));
    }
  }
}

// 720p·480p, 네 방향 모두 밝기·색차가 실수 면적 평균과 1단계 안에서 같아야 한다.
static void testScaleIsAreaAverage() {
  Frame f = noise(1920, 1080);
  const Plane* src[3] = {&f.y, &f.u, &f.v};
  for (auto [w, h] : {std::pair{1280, 720}, {854, 480}}) {
    for (int deg : {0, 90, 180, 270}) {
      int ow = deg % 180 ? h : w, oh = deg % 180 ? w : h;
      i420::Scratch s;
      Plane out(i420::packedSize(ow, oh));
      expect(i420::convert(f.planes(), deg, ow, oh, out.data(), s), "변환 실패 " + label(1920, 1080, deg, ow, oh));
      for (int p = 0; p < 3; p++) {
        int div = p ? 2 : 1, pw = w / div, ph = h / div;
        // 결과를 거꾸로 돌려 원본 방향에서 비교.
        Plane back = oldRotate(part(out, ow, oh, p), ow / div, oh / div, (360 - deg) % 360);
        double worst = 0;
        for (int y = 0; y < ph; y += 7)
          for (int x = 0; x < pw; x += 5)
            worst = std::max(worst, std::fabs(back[(size_t)y * pw + x] -
                                              exactArea(*src[p], 1920 / div, 1080 / div, pw, ph, x, y)));
        for (int x = 0; x < pw; x++)
          worst = std::max(worst, std::fabs(back[(size_t)(ph - 1) * pw + x] -
                                            exactArea(*src[p], 1920 / div, 1080 / div, pw, ph, x, ph - 1)));
        expect(worst <= 1.5, "면적 평균 오차 " + std::to_string(worst) + " 면" + std::to_string(p) + " " +
                                 label(1920, 1080, deg, ow, oh));
      }
    }
  }
}

// 단색은 축소해도 밝기·색이 한 단계도 변하지 않아야 한다. U와 V가 바뀌지도 않아야 한다.
static void testFlatColorUnchanged() {
  for (int value : {0, 1, 16, 127, 235, 255}) {
    Frame f(1920, 1080);
    std::fill(f.y.begin(), f.y.end(), (uint8_t)value);
    std::fill(f.u.begin(), f.u.end(), (uint8_t)(255 - value));
    std::fill(f.v.begin(), f.v.end(), (uint8_t)(value / 2));
    for (auto [w, h] : {std::pair{1280, 720}, {854, 480}}) {
      i420::Scratch s;
      Plane out(i420::packedSize(w, h));
      i420::convert(f.planes(), 0, w, h, out.data(), s);
      auto all = [](const Plane& p, int v) { for (uint8_t b : p) if (b != v) return false; return true; };
      expect(all(part(out, w, h, 0), value), "단색 밝기 " + std::to_string(value));
      expect(all(part(out, w, h, 1), 255 - value), "단색 U " + std::to_string(value));
      expect(all(part(out, w, h, 2), value / 2), "단색 V " + std::to_string(value));
    }
  }
}

// 줄 끝에 쓰레기 값이 있는(stride > 폭) 입력도 빈틈없는 입력과 결과가 같아야 한다.
static void testStride() {
  Frame f = noise(1920, 1080);
  auto pad = [](const Plane& p, int w, int h, int stride) {
    Plane d((size_t)stride * h, 0xEE);
    for (int y = 0; y < h; y++) std::copy_n(p.begin() + (size_t)y * w, w, d.begin() + (size_t)y * stride);
    return d;
  };
  Plane y = pad(f.y, 1920, 1080, 2048), u = pad(f.u, 960, 540, 1024), v = pad(f.v, 960, 540, 992);
  i420::Planes padded{y.data(), u.data(), v.data(), 2048, 1024, 992, 1920, 1080};
  for (int deg : {0, 90, 180, 270})
    for (auto [w, h] : {std::pair{1920, 1080}, {1280, 720}, {854, 480}}) {
      int ow = deg % 180 ? h : w, oh = deg % 180 ? w : h;
      i420::Scratch s;
      Plane a(i420::packedSize(ow, oh)), b(a.size());
      i420::convert(f.planes(), deg, ow, oh, a.data(), s);
      i420::convert(padded, deg, ow, oh, b.data(), s);
      expect(a == b, "stride " + label(1920, 1080, deg, ow, oh));
    }
}

// 홀수 원본, 작은 크기, 잘못된 요청. 버퍼 밖을 쓰지 않는지도 본다.
static void testOddAndBounds() {
  for (auto [w, h] : {std::pair{1921, 1081}, {1279, 719}, {33, 19}}) {
    Frame f = noise(w, h);
    for (int deg : {0, 90, 180, 270})
      for (int shrink : {1, 2}) {
        int cw = (w / shrink) & ~1, ch = (h / shrink) & ~1;
        int ow = deg % 180 ? ch : cw, oh = deg % 180 ? cw : ch;
        size_t need = i420::packedSize(ow, oh);
        Plane out(need + 64, 0xA5);
        i420::Scratch s;
        expect(i420::convert(f.planes(), deg, ow, oh, out.data(), s), "홀수 원본 " + label(w, h, deg, ow, oh));
        bool guard = true;
        for (size_t i = need; i < out.size(); i++) guard &= out[i] == 0xA5;
        expect(guard, "버퍼 밖 쓰기 " + label(w, h, deg, ow, oh));
      }
  }
  Frame f = noise(64, 36);
  Plane out(i420::packedSize(128, 72));
  i420::Scratch s;
  expect(!i420::convert(f.planes(), 0, 33, 18, out.data(), s), "홀수 출력은 거절");
  expect(!i420::convert(f.planes(), 0, 128, 72, out.data(), s), "확대는 거절");
  expect(!i420::convert(f.planes(), 45, 32, 18, out.data(), s), "45도는 거절");
  expect(!i420::convert(f.planes(), 0, 0, 0, out.data(), s), "크기 0은 거절");
}

// 단계가 바뀌어도(720→480→1080→720) 임시 공간 재사용 때문에 결과가 달라지면 안 된다.
static void testScratchReuse() {
  Frame f = noise(1920, 1080);
  i420::Scratch shared;
  for (auto [w, h] : {std::pair{1280, 720}, {854, 480}, {1920, 1080}, {1280, 720}}) {
    i420::Scratch fresh;
    Plane a(i420::packedSize(h, w)), b(a.size());
    i420::convert(f.planes(), 90, h, w, a.data(), shared);
    i420::convert(f.planes(), 90, h, w, b.data(), fresh);
    expect(a == b, "단계 전환 " + label(1920, 1080, 90, h, w));
  }
}

// 기울기 [slope]인 흑백 경계. 원본 자체는 한 점을 8×8로 나눠 평균해 부드럽다.
static Frame diagonal(int w, int h, double slope, double shift) {
  Frame f(w, h);
  for (int y = 0; y < h; y++)
    for (int x = 0; x < w; x++) {
      int in = 0;
      for (int j = 0; j < 8; j++)
        for (int i = 0; i < 8; i++) in += (x + (i + .5) / 8) - shift > (y + (j + .5) / 8) * slope;
      f.y[(size_t)y * w + x] = (uint8_t)(16 + 219 * in / 64);
    }
  std::fill(f.u.begin(), f.u.end(), 128);
  std::fill(f.v.begin(), f.v.end(), 128);
  return f;
}

// 줄마다 경계 위치(흰색 양으로 계산)를 구해, 곧은 선에서 벗어난 정도(px)를 잰다.
static double edgeWobble(const Plane& p, int w, int h, double slope, double shift) {
  double sum = 0, sq = 0;
  std::vector<double> e(h);
  for (int y = 0; y < h; y++) {
    double white = 0;
    for (int x = 0; x < w; x++) white += (p[(size_t)y * w + x] - 16) / 219.0;
    e[y] = (w - white) - ((y + .5) * slope + shift);
    sum += e[y];
  }
  for (double v : e) sq += (v - sum / h) * (v - sum / h);
  return std::sqrt(sq / h);
}

static void testDiagonalSmoother() {
  for (auto [w, h] : {std::pair{1280, 720}, {854, 480}})
    for (double slope : {0.21, 0.577, 1.3}) {
      double k = (double)w / 1920, ky = (double)h / 1080;
      Frame f = diagonal(1920, 1080, slope, 200);
      i420::Scratch s;
      Plane out(i420::packedSize(w, h));
      i420::convert(f.planes(), 0, w, h, out.data(), s);
      double before = edgeWobble(oldNearest(f.y, 1920, 1080, w, h), w, h, slope * k / ky, 200 * k);
      double after = edgeWobble(part(out, w, h, 0), w, h, slope * k / ky, 200 * k);
      std::printf("사선 %.3f · %dx%d · 경계 흔들림 예전 %.3fpx -> 지금 %.3fpx\n", slope, w, h, before, after);
      // 1.5배 축소는 면적 평균이라도 조금 남는다. 실수로 계산한 이론값만큼 줄었는지 본다.
      Plane ideal((size_t)w * h);
      for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++)
          ideal[(size_t)y * w + x] = (uint8_t)std::lround(exactArea(f.y, 1920, 1080, w, h, x, y));
      double best = edgeWobble(ideal, w, h, slope * k / ky, 200 * k);
      expect(after < best + 0.005 && after < before / 3, "사선 톱니가 이론값만큼 줄지 않음");
    }
}

static void writePgm(const std::string& path, const Plane& p, int w, int h) {
  FILE* f = std::fopen(path.c_str(), "wb");
  if (!f) return;
  std::fprintf(f, "P5\n%d %d\n255\n", w, h);
  std::fwrite(p.data(), 1, (size_t)w * h, f);
  std::fclose(f);
}

static void writeImages(const std::string& dir) {
  // 여러 각도의 가는 선과 경계가 함께 있는 그림.
  Frame f(1920, 1080);
  for (int y = 0; y < 1080; y++)
    for (int x = 0; x < 1920; x++) {
      int in = 0;
      for (int j = 0; j < 4; j++)
        for (int i = 0; i < 4; i++) {
          double dx = x + (i + .5) / 4 - 960, dy = y + (j + .5) / 4 - 540;
          double a = std::atan2(dy, dx) * 180 / 3.14159265358979, r = std::hypot(dx, dy);
          double m = std::fmod(a + 360, 7.5);
          in += r > 60 && std::min(m, 7.5 - m) * 3.14159265 / 180 * r < 1.5;
        }
      f.y[(size_t)y * 1920 + x] = (uint8_t)(235 - 219 * in / 16);
    }
  std::fill(f.u.begin(), f.u.end(), 128);
  std::fill(f.v.begin(), f.v.end(), 128);
  for (auto [w, h] : {std::pair{1280, 720}, {854, 480}}) {
    i420::Scratch s;
    Plane out(i420::packedSize(w, h));
    i420::convert(f.planes(), 0, w, h, out.data(), s);
    std::string size = std::to_string(h);
    writePgm(dir + "/before_" + size + ".pgm", oldNearest(f.y, 1920, 1080, w, h), w, h);
    writePgm(dir + "/after_" + size + ".pgm", out, w, h);
  }
}

static void bench() {
  Frame f = noise(1920, 1080);
  for (auto [w, h] : {std::pair{1920, 1080}, {1280, 720}, {854, 480}})
    for (int deg : {0, 90, 180}) {
      int ow = deg % 180 ? h : w, oh = deg % 180 ? w : h;
      i420::Scratch s;
      Plane out(i420::packedSize(ow, oh));
      auto t = std::chrono::steady_clock::now();
      const int n = 200;
      for (int i = 0; i < n; i++) i420::convert(f.planes(), deg, ow, oh, out.data(), s);
      double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - t).count() / n;
      std::printf("이 PC · %s · 한 장 %.2fms\n", label(1920, 1080, deg, ow, oh).c_str(), ms);
    }
}

int main(int argc, char** argv) {
  if (argc > 1 && std::string(argv[1]) == "--bench") return bench(), 0;
  if (argc > 2 && std::string(argv[1]) == "--images") return writeImages(argv[2]), 0;
  testRotateMatchesOld();
  testScaleIsAreaAverage();
  testFlatColorUnchanged();
  testStride();
  testOddAndBounds();
  testScratchReuse();
  testDiagonalSmoother();
  std::printf(fails ? "실패 %d건\n" : "송출 축소·회전 시험 통과\n", fails);
  return fails ? 1 : 0;
}
