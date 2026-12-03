#pragma once
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <math.h>

// DJI DUML(SOF 0x55). 로닌 앱 BLE 가 R SDK(0xAA) 가 아닐 때 씁니다.
// CRC8: poly 0x31 init 0xEE reflected. CRC16: poly 0x1021 init 0x496C reflected.

inline uint8_t dumlCrc8(const uint8_t* data, size_t len) {
  uint8_t crc = 0x77;  // reflected init of 0xEE
  for (size_t i = 0; i < len; i++) {
    crc ^= data[i];
    for (int b = 0; b < 8; b++) {
      if (crc & 1) crc = (uint8_t)((crc >> 1) ^ 0x8C);  // reflected 0x31
      else crc >>= 1;
    }
  }
  return crc;
}

inline uint16_t dumlCrc16(const uint8_t* data, size_t len) {
  uint16_t crc = 0x3692;  // reflected init of 0x496C
  for (size_t i = 0; i < len; i++) {
    crc ^= data[i];
    for (int b = 0; b < 8; b++) {
      if (crc & 1) crc = (uint16_t)((crc >> 1) ^ 0x8408);  // reflected 0x1021
      else crc >>= 1;
    }
  }
  return crc;
}

inline size_t dumlBuild(uint8_t* out, size_t cap, uint16_t target, uint16_t seq, uint8_t flags,
                        uint8_t cmdSet, uint8_t cmdId, const uint8_t* payload, size_t payloadLen) {
  size_t total = 13 + payloadLen;
  if (out == nullptr || total > cap || total > 1024) return 0;
  out[0] = 0x55;
  out[1] = (uint8_t)(total & 0xFF);
  out[2] = (uint8_t)(((total >> 8) & 0x03) | (1 << 2));  // version 1
  out[3] = dumlCrc8(out, 3);
  out[4] = (uint8_t)(target & 0xFF);
  out[5] = (uint8_t)(target >> 8);
  out[6] = (uint8_t)(seq >> 8);  // BE
  out[7] = (uint8_t)(seq & 0xFF);
  out[8] = flags;
  out[9] = cmdSet;
  out[10] = cmdId;
  for (size_t i = 0; i < payloadLen; i++) out[11 + i] = payload[i];
  uint16_t c16 = dumlCrc16(out, total - 2);
  out[total - 2] = (uint8_t)(c16 & 0xFF);
  out[total - 1] = (uint8_t)(c16 >> 8);
  return total;
}

// App(0x02) → Gimbal(0x04) = 0x0402
// DUML 짐벌 페이로드는 pitch · roll · yaw 순서(Osmo BLE PROTOCOL·Wireshark 해부 기준).
// 앱 API: pan=좌우 → yaw 칸, tilt=상하 → pitch 칸, yaw(요)=기울기 → roll 칸.
// 0x14 flags: bit0=pitch, bit1=roll, bit2=yaw (켤 축). 0x0C flags: bit0=enable.
inline size_t dumlAbsAngle(uint8_t* out, size_t cap, uint16_t seq,
                           float panDeg, float pitchDeg, float durationSec, float rollDeg = 0,
                           uint8_t flags = 0x40) {
  uint8_t payload[8];
  int16_t pitch = (int16_t)lroundf(pitchDeg * 10.0f);  // 틸트
  int16_t roll = (int16_t)lroundf(rollDeg * 10.0f);    // 요(롤 모터)
  int16_t yaw = (int16_t)lroundf(panDeg * 10.0f);      // 팬(좌우)
  if (roll < -300) roll = -300;
  if (roll > 300) roll = 300;
  payload[0] = (uint8_t)(pitch & 0xFF);
  payload[1] = (uint8_t)(pitch >> 8);
  payload[2] = (uint8_t)(roll & 0xFF);
  payload[3] = (uint8_t)(roll >> 8);
  payload[4] = (uint8_t)(yaw & 0xFF);
  payload[5] = (uint8_t)(yaw >> 8);
  uint8_t axis = 0;
  if (pitch != 0) axis |= 0x01;
  if (roll != 0) axis |= 0x02;
  if (yaw != 0) axis |= 0x04;
  if (axis == 0) axis = 0x07;  // 제자리: 세 축
  payload[6] = axis;
  if (durationSec < 0.1f) durationSec = 0.1f;
  if (durationSec > 25.0f) durationSec = 25.0f;
  payload[7] = (uint8_t)lroundf(durationSec * 10.0f);
  return dumlBuild(out, cap, 0x0402, seq, flags, 0x04, 0x14, payload, sizeof(payload));
}

inline size_t dumlSpeed(uint8_t* out, size_t cap, uint16_t seq,
                        float panDps, float pitchDps, float rollDps = 0,
                        uint8_t flags = 0x40) {
  uint8_t payload[7];
  int16_t pitch = (int16_t)lroundf(pitchDps * 10.0f);
  int16_t roll = (int16_t)lroundf(rollDps * 10.0f);
  int16_t yaw = (int16_t)lroundf(panDps * 10.0f);  // 팬 → yaw 속도
  payload[0] = (uint8_t)(pitch & 0xFF);
  payload[1] = (uint8_t)(pitch >> 8);
  payload[2] = (uint8_t)(roll & 0xFF);
  payload[3] = (uint8_t)(roll >> 8);
  payload[4] = (uint8_t)(yaw & 0xFF);
  payload[5] = (uint8_t)(yaw >> 8);
  // bit0=enable. 0 이면 속도 프레임이 무시됨.
  payload[6] = 0x01;
  return dumlBuild(out, cap, 0x0402, seq, flags, 0x04, 0x0C, payload, sizeof(payload));
}

/// 0x0D Suspend/Resume. magic 0x2AB5=Resume, 0x7EF2=Suspend.
inline size_t dumlSuspendResume(uint8_t* out, size_t cap, uint16_t seq, bool resume) {
  uint16_t magic = resume ? 0x2AB5u : 0x7EF2u;
  uint8_t payload[2] = {(uint8_t)(magic & 0xFF), (uint8_t)(magic >> 8)};
  return dumlBuild(out, cap, 0x0402, seq, 0x40, 0x04, 0x0D, payload, sizeof(payload));
}

/// 0x01 Gimbal Control — PWM 스타일. center=1024, 범위 363..1685.
/// 칸 순서 pitch · roll · yaw. 앱 pan→yaw, tilt→pitch, yaw→roll.
inline size_t dumlPwmStick(uint8_t* out, size_t cap, uint16_t seq,
                           float panDps, float pitchDps, float rollDps = 0,
                           uint8_t flags = 0x40) {
  auto toPwm = [](float dps) -> uint16_t {
    float t = dps / 60.0f;
    if (t > 1.0f) t = 1.0f;
    if (t < -1.0f) t = -1.0f;
    int v = (int)lroundf(1024.0f + t * 600.0f);
    if (v < 363) v = 363;
    if (v > 1685) v = 1685;
    return (uint16_t)v;
  };
  uint16_t pitch = toPwm(pitchDps);
  uint16_t roll = toPwm(rollDps);
  uint16_t yaw = toPwm(panDps);
  uint8_t payload[8] = {};
  payload[0] = (uint8_t)(pitch & 0xFF);
  payload[1] = (uint8_t)(pitch >> 8);
  payload[2] = (uint8_t)(roll & 0xFF);
  payload[3] = (uint8_t)(roll >> 8);
  payload[4] = (uint8_t)(yaw & 0xFF);
  payload[5] = (uint8_t)(yaw >> 8);
  return dumlBuild(out, cap, 0x0402, seq, flags, 0x04, 0x01, payload, 6);
}

/// Force Mobile/Assist 계열 핸드헬드 스틱.
/// 0x57=상태 푸시 포맷, 0x58=Stick Control Set. 페이로드 8B:
/// X int16(-660..660 좌우/팬), Y int16(-660..660 하상/틸트), flags(bit0=enable), buttons.
inline size_t dumlHandheldStick(uint8_t* out, size_t cap, uint16_t seq,
                                float panDps, float pitchDps, float /*rollDps*/ = 0,
                                uint8_t cmdId = 0x58, uint8_t flags = 0x40) {
  auto toAxis = [](float dps) -> int16_t {
    float t = dps / 45.0f;  // ±45°/s ≈ full (±660)
    if (t > 1.0f) t = 1.0f;
    if (t < -1.0f) t = -1.0f;
    return (int16_t)lroundf(t * 660.0f);
  };
  int16_t x = toAxis(panDps);    // 좌우 = 팬
  int16_t y = toAxis(pitchDps);  // 상하 = 틸트
  uint8_t payload[8] = {};
  payload[0] = (uint8_t)(x & 0xFF);
  payload[1] = (uint8_t)(x >> 8);
  payload[2] = (uint8_t)(y & 0xFF);
  payload[3] = (uint8_t)(y >> 8);
  payload[4] = 0x01;  // enable
  payload[5] = 0x00;
  payload[6] = 0x00;
  payload[7] = 0x00;
  return dumlBuild(out, cap, 0x0402, seq, flags, 0x04, cmdId, payload, sizeof(payload));
}

// RS2 줌: R SDK dial(0x0E/0x0A) 을 DUML 프레임에 실어 FFF5 로 보냅니다. AA 단독은 BLE 에서 무시됨.
// target: 0x0402=짐벌, 0x0102=카메라. flags 기본 0x40(실행), 필요 시 0x00(응답 요청).
inline size_t dumlDial(uint8_t* out, size_t cap, uint16_t seq, int16_t speed,
                       uint16_t target = 0x0402, uint8_t flags = 0x40) {
  if (speed < -2048) speed = -2048;
  if (speed > 2048) speed = 2048;
  uint8_t payload[3];
  payload[0] = 0x02;
  payload[1] = (uint8_t)(speed & 0xFF);
  payload[2] = (uint8_t)(speed >> 8);
  return dumlBuild(out, cap, target, seq, flags, 0x0E, 0x0A, payload, sizeof(payload));
}

inline size_t dumlSetMode(uint8_t* out, size_t cap, uint16_t seq, uint8_t mode) {
  uint8_t payload[2] = {mode, 0};  // 0=lock 1=follow 2=fpv
  return dumlBuild(out, cap, 0x0402, seq, 0x40, 0x04, 0x4C, payload, sizeof(payload));
}
