#pragma once
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#include "dji_duml.h"

// 짐벌 알림(BLE)은 한 프레임이 여러 조각으로 나뉘어 옵니다. 조각을 이어 붙여 온전한 프레임만 한 번씩 꺼냅니다.
// Arduino 를 쓰지 않으므로 컴퓨터에서 그대로 시험할 수 있습니다(test/test_duml_stream.cpp).

/// 실제 캡처에서 가장 긴 프레임은 278바이트였습니다.
static constexpr size_t kDumlStreamCap = 320;

class DumlStream {
 public:
  void reset() { len_ = 0; }

  /// 온전한 프레임마다 onFrame(cmdSet, cmdId, payload, payloadLen) 을 한 번 부릅니다.
  template <typename OnFrame>
  void feed(const uint8_t* data, size_t len, OnFrame onFrame) {
    while (data != nullptr && len > 0) {
      size_t n = kDumlStreamCap - len_;
      if (n > len) n = len;
      memcpy(buf_ + len_, data, n);
      len_ += n;
      data += n;
      len -= n;
      drain(onFrame);
    }
  }

 private:
  /// 끝나면 버퍼에는 「아직 덜 온 프레임」만 남고, 그 길이는 항상 칸보다 짧습니다.
  template <typename OnFrame>
  void drain(OnFrame onFrame) {
    size_t at = 0;
    while (at < len_) {
      if (buf_[at] != 0x55) {
        at++;
        continue;
      }
      const size_t have = len_ - at;
      if (have < 4) break;
      const uint8_t* f = buf_ + at;
      const size_t total = (size_t)f[1] | (((size_t)(f[2] & 0x03)) << 8);
      if (total < 13 || total > kDumlStreamCap || dumlCrc8(f, 3) != f[3]) {
        at++;
        continue;
      }
      if (have < total) break;
      const uint16_t want = (uint16_t)(f[total - 2] | ((uint16_t)f[total - 1] << 8));
      if (dumlCrc16(f, total - 2) != want) {
        // 조각이 빠진 프레임입니다. 뒤에 붙은 다음 프레임을 살리려고 한 바이트만 넘깁니다.
        at++;
        continue;
      }
      onFrame(f[9], f[10], f + 11, total - 13);
      at += total;
    }
    len_ -= at;
    if (at > 0 && len_ > 0) memmove(buf_, buf_ + at, len_);
  }

  uint8_t buf_[kDumlStreamCap];
  size_t len_ = 0;
};

/// 짐벌이 잰 각도(0.1°).
struct DumlAngles {
  int16_t pitch = 0;
  int16_t roll = 0;
  int16_t yaw = 0;
};

/// 04/66 답에서 각도를 꺼냅니다. 세 축이 모두 있을 때만 true 입니다. 쉬는 동안에는 각도가 빠진 답이 옵니다.
inline bool dumlReadAngles(const uint8_t* p, size_t len, DumlAngles* out) {
  uint8_t seen = 0;
  DumlAngles a;
  for (size_t off = 1; off + 2 <= len;) {
    const uint8_t tag = p[off];
    const uint8_t tlen = p[off + 1];
    off += 2;
    if (off + tlen > len) break;
    if (tlen == 2) {
      const int16_t v = (int16_t)(p[off] | ((uint16_t)p[off + 1] << 8));
      if (tag == 0x22) { a.pitch = v; seen |= 1; }
      else if (tag == 0x23) { a.roll = v; seen |= 2; }
      else if (tag == 0x24) { a.yaw = v; seen |= 4; }
    }
    off += tlen;
  }
  if (seen != 7) return false;
  *out = a;
  return true;
}

/// 앱에 알리는 「짐벌이 잰 각도」입니다. seq 는 켠 뒤로 새 각도를 받은 횟수입니다.
struct GimbalAngleReport {
  DumlAngles angles;
  uint32_t seq = 0;
  uint32_t atMs = 0;
  bool live = false;

  void received(const DumlAngles& a, uint32_t nowMs) {
    angles = a;
    atMs = nowMs;
    seq++;
    live = true;
  }
  /// 연결이 끊기면 다음 새 각도가 올 때까지 옛 값을 유효하다고 하지 않습니다. 횟수는 이어서 셉니다.
  void linkLost() { live = false; }
  int32_t ageMs(uint32_t nowMs) const { return live ? (int32_t)(nowMs - atMs) : -1; }
};
