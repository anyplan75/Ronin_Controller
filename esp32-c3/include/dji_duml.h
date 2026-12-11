#pragma once
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <math.h>

// DJI DUML(SOF 0x55). 로닌 BLE FFF5 쓰기용.
// CRC8: poly 0x31 init 0xEE reflected(=seed 0x77). CRC16: poly 0x1021 init 0x496C reflected(=seed 0x3692).
//
// 실프레임 근거 (FFF5 HCI / 실기):
// - jdesbonnet/dji_rs3_control RS3 BLE 스펙(조이스틱·0x0C·0x14·recenter·wake 실기 검증)
// - Axial/Ronin 앱 PacketLogger 조이스틱 9B(tilt·roll·pan + 00 00 02) — RS3와 페이로드 동일,
//   다만 RS3 검증 클라이언트는 sender=0x02·cmd_type=0x40 사용.

inline uint8_t dumlCrc8(const uint8_t* data, size_t len) {
  uint8_t crc = 0x77;
  for (size_t i = 0; i < len; i++) {
    crc ^= data[i];
    for (int b = 0; b < 8; b++) {
      if (crc & 1) crc = (uint8_t)((crc >> 1) ^ 0x8C);
      else crc >>= 1;
    }
  }
  return crc;
}

inline uint16_t dumlCrc16(const uint8_t* data, size_t len) {
  uint16_t crc = 0x3692;
  for (size_t i = 0; i < len; i++) {
    crc ^= data[i];
    for (int b = 0; b < 8; b++) {
      if (crc & 1) crc = (uint16_t)((crc >> 1) ^ 0x8408);
      else crc >>= 1;
    }
  }
  return crc;
}

/// sender/receiver 분리. sequence 는 DUML 규격대로 **little-endian**.
inline size_t dumlBuildSR(uint8_t* out, size_t cap, uint8_t sender, uint8_t receiver, uint16_t seq,
                          uint8_t flags, uint8_t cmdSet, uint8_t cmdId,
                          const uint8_t* payload, size_t payloadLen) {
  size_t total = 13 + payloadLen;
  if (out == nullptr || total > cap || total > 1024) return 0;
  out[0] = 0x55;
  out[1] = (uint8_t)(total & 0xFF);
  out[2] = (uint8_t)(((total >> 8) & 0x03) | (1 << 2));  // version 1
  out[3] = dumlCrc8(out, 3);
  out[4] = sender;
  out[5] = receiver;
  out[6] = (uint8_t)(seq & 0xFF);       // LE
  out[7] = (uint8_t)((seq >> 8) & 0xFF);
  out[8] = flags;
  out[9] = cmdSet;
  out[10] = cmdId;
  for (size_t i = 0; i < payloadLen; i++) out[11 + i] = payload[i];
  uint16_t c16 = dumlCrc16(out, total - 2);
  out[total - 2] = (uint8_t)(c16 & 0xFF);
  out[total - 1] = (uint8_t)(c16 >> 8);
  return total;
}

/// 구호환: target = receiver<<8 | sender (예: 0x0402 → sender 0x02, receiver 0x04)
inline size_t dumlBuild(uint8_t* out, size_t cap, uint16_t target, uint16_t seq, uint8_t flags,
                        uint8_t cmdSet, uint8_t cmdId, const uint8_t* payload, size_t payloadLen) {
  return dumlBuildSR(out, cap, (uint8_t)(target & 0xFF), (uint8_t)(target >> 8), seq, flags,
                     cmdSet, cmdId, payload, payloadLen);
}

static constexpr uint8_t kDumlSenderApp = 0x02;
static constexpr uint8_t kDumlRecvGimbal = 0x04;
static constexpr uint8_t kDumlRecvZoom = 0xDF;  // Assist HCI: 줌 04/2f 수신측
static constexpr uint8_t kDumlRecvAssistHost = 0xE5;  // Assist HCI: 04/12 호스트 비트
static constexpr uint8_t kDumlRecvAssistBf = 0xBF;    // Assist HCI: 00/01 핑
static constexpr uint16_t kDumlGimbalFromApp = 0x0402;  // sender 0x02 | receiver 0x04

/// 절대각 0x14. RS3 검증: pan·roll·tilt + ctrl(절대 bit0, 축무효 bit1/2/3) + duration 0.1s.
/// 팬만: ctrl=0x0d (절대+roll무효+tilt무효). 세 축: 0x01.
inline size_t dumlAbsAngle(uint8_t* out, size_t cap, uint16_t seq,
                           float panDeg, float pitchDeg, float durationSec, float rollDeg = 0,
                           uint8_t flags = 0x40) {
  uint8_t payload[8];
  int16_t pan = (int16_t)lroundf(panDeg * 10.0f);
  int16_t roll = (int16_t)lroundf(rollDeg * 10.0f);
  int16_t pitch = (int16_t)lroundf(pitchDeg * 10.0f);
  if (roll < -300) roll = -300;
  if (roll > 300) roll = 300;
  payload[0] = (uint8_t)(pan & 0xFF);
  payload[1] = (uint8_t)(pan >> 8);
  payload[2] = (uint8_t)(roll & 0xFF);
  payload[3] = (uint8_t)(roll >> 8);
  payload[4] = (uint8_t)(pitch & 0xFF);
  payload[5] = (uint8_t)(pitch >> 8);
  uint8_t ctrl = 0x01;
  const bool panZ = (pan == 0);
  const bool rollZ = (roll == 0);
  const bool pitchZ = (pitch == 0);
  if (panZ) ctrl |= 0x02;
  if (rollZ) ctrl |= 0x04;
  if (pitchZ) ctrl |= 0x08;
  // 세 축 모두 0(=제자리 목표)이거나 전부 유효해야 할 때는 절대만.
  if ((ctrl & 0x0E) == 0x0E) ctrl = 0x01;
  payload[6] = ctrl;
  if (durationSec < 0.1f) durationSec = 0.1f;
  if (durationSec > 25.0f) durationSec = 25.0f;
  payload[7] = (uint8_t)lroundf(durationSec * 10.0f);
  return dumlBuildSR(out, cap, kDumlSenderApp, kDumlRecvGimbal, seq, flags, 0x04, 0x14, payload,
                     sizeof(payload));
}

/// 속도 0x0C. RS3 참고용. RS2 Assist HCI(2026-12-04) rate 경로에는 TX 없음(스틱만).
inline size_t dumlSpeed(uint8_t* out, size_t cap, uint16_t seq,
                        float panDps, float pitchDps, float rollDps = 0,
                        uint8_t flags = 0x40) {
  uint8_t payload[7];
  int16_t pan = (int16_t)lroundf(panDps * 10.0f);
  int16_t roll = (int16_t)lroundf(rollDps * 10.0f);
  int16_t pitch = (int16_t)lroundf(pitchDps * 10.0f);
  payload[0] = (uint8_t)(pan & 0xFF);
  payload[1] = (uint8_t)(pan >> 8);
  payload[2] = (uint8_t)(roll & 0xFF);
  payload[3] = (uint8_t)(roll >> 8);
  payload[4] = (uint8_t)(pitch & 0xFF);
  payload[5] = (uint8_t)(pitch >> 8);
  const bool moving = !(panDps == 0.0f && pitchDps == 0.0f && rollDps == 0.0f);
  payload[6] = moving ? 0x80 : 0x00;
  return dumlBuildSR(out, cap, kDumlSenderApp, kDumlRecvGimbal, seq, flags, 0x04, 0x0C, payload,
                     sizeof(payload));
}

/// 조이스틱 0x04/0x01. Assist HCI: sender 0x02, flags 0x40, 9B = tilt·roll·pan + 00 00 02.
/// center=1024. hold ≈200ms.
/// RS2 폰 Assist 실측(2026-12-05): 축=tilt|roll(요)|pan, 편차 pan/tilt/roll ≈±399/±331/±385.
/// Force급 ≈±27°/s → Δ≈±400. (구 ±45°/s→660 스케일은 Assist 피크보다 약함)
inline size_t dumlRoninStick(uint8_t* out, size_t cap, uint16_t seq,
                             float panDps, float pitchDps, float rollDps = 0) {
  auto toAxis = [](float dps) -> uint16_t {
    // Assist Force 피크 맞춤: ±27°/s → Δ±400 (center 1024).
    float t = dps / 27.0f;
    if (t > 1.0f) t = 1.0f;
    if (t < -1.0f) t = -1.0f;
    int v = (int)lroundf(1024.0f + t * 400.0f);
    // Assist 풀스틱 여유(구 ±660)도 허용.
    if (v < 364) v = 364;
    if (v > 1684) v = 1684;
    return (uint16_t)v;
  };
  // 앱 pan/pitch/roll(°/s) → Assist 칸: tilt=pitch, roll=요, pan=팬.
  uint16_t tilt = toAxis(pitchDps);
  uint16_t roll = toAxis(rollDps);
  uint16_t pan = toAxis(panDps);
  uint8_t payload[9] = {};
  payload[0] = (uint8_t)(tilt & 0xFF);
  payload[1] = (uint8_t)(tilt >> 8);
  payload[2] = (uint8_t)(roll & 0xFF);
  payload[3] = (uint8_t)(roll >> 8);
  payload[4] = (uint8_t)(pan & 0xFF);
  payload[5] = (uint8_t)(pan >> 8);
  payload[6] = 0x00;
  payload[7] = 0x00;
  payload[8] = 0x02;
  return dumlBuildSR(out, cap, kDumlSenderApp, kDumlRecvGimbal, seq, 0x40, 0x04, 0x01, payload,
                     sizeof(payload));
}

/// 깨우기 0x04/0x0F. wake=23 01 00, sleep=23 01 01.
inline size_t dumlSleepWake(uint8_t* out, size_t cap, uint16_t seq, bool wake) {
  uint8_t payload[3] = {0x23, 0x01, wake ? (uint8_t)0x00 : (uint8_t)0x01};
  return dumlBuildSR(out, cap, kDumlSenderApp, kDumlRecvGimbal, seq, 0x40, 0x04, 0x0F, payload,
                     sizeof(payload));
}

/// 제어 권한/keepalive 0x04/0x10 payload 12 — RS3 스펙 [SPECULATIVE] 이나 앱 경로에 존재.
inline size_t dumlControlKeepalive(uint8_t* out, size_t cap, uint16_t seq) {
  uint8_t payload[1] = {0x12};
  return dumlBuildSR(out, cap, kDumlSenderApp, kDumlRecvGimbal, seq, 0x40, 0x04, 0x10, payload,
                     sizeof(payload));
}

/// 제자리 0x04/0x4C payload FE 01.
inline size_t dumlRecenter(uint8_t* out, size_t cap, uint16_t seq) {
  uint8_t payload[2] = {0xFE, 0x01};
  return dumlBuildSR(out, cap, kDumlSenderApp, kDumlRecvGimbal, seq, 0x40, 0x04, 0x4C, payload,
                     sizeof(payload));
}

/// 0x0D Suspend/Resume. magic 0x2AB5=Resume, 0x7EF2=Suspend.
inline size_t dumlSuspendResume(uint8_t* out, size_t cap, uint16_t seq, bool resume) {
  uint16_t magic = resume ? 0x2AB5u : 0x7EF2u;
  uint8_t payload[2] = {(uint8_t)(magic & 0xFF), (uint8_t)(magic >> 8)};
  return dumlBuildSR(out, cap, kDumlSenderApp, kDumlRecvGimbal, seq, 0x40, 0x04, 0x0D, payload,
                     sizeof(payload));
}

inline size_t dumlDial(uint8_t* out, size_t cap, uint16_t seq, int16_t speed,
                       uint16_t target = kDumlGimbalFromApp, uint8_t flags = 0x40) {
  if (speed < -2048) speed = -2048;
  if (speed > 2048) speed = 2048;
  uint8_t payload[3];
  payload[0] = 0x02;
  payload[1] = (uint8_t)(speed & 0xFF);
  payload[2] = (uint8_t)(speed >> 8);
  return dumlBuild(out, cap, target, seq, flags, 0x0E, 0x0A, payload, sizeof(payload));
}

/// RS2 Assist 줌 0x04/0x2F → recv 0xDF, flags 0x00, payload 01 00 02 + pos LE.
/// 실HCI 2026-12-04·2026-12-05(줌100↔0): 절대 pos ~20..4103. dial 0x0E/0x0A 아님.
/// 예: 55 12 04 c7 02 df … 00 04 2f 01 00 02 14 00 (pos=20)
inline size_t dumlAssistZoomPos(uint8_t* out, size_t cap, uint16_t seq, uint16_t pos) {
  if (pos < 20) pos = 20;
  if (pos > 4103) pos = 4103;
  uint8_t payload[5] = {0x01, 0x00, 0x02, (uint8_t)(pos & 0xFF), (uint8_t)(pos >> 8)};
  return dumlBuildSR(out, cap, kDumlSenderApp, kDumlRecvZoom, seq, 0x00, 0x04, 0x2F, payload,
                     sizeof(payload));
}

/// Assist 호스트 비트 0x04/0x12 → recv 0xE5, flags 0x00.
/// 실HCI: 스틱보다 앞·사이에 연속 TX(고정 페이로드 다수). 우리 prepare/유휴에 재현.
inline size_t dumlAssistHostBeat(uint8_t* out, size_t cap, uint16_t seq) {
  static const uint8_t kPayload[] = {0x66, 0x24, 0xC0, 0x1D, 0x00, 0x00, 0x1C, 0x10, 0x51, 0x01,
                                     0x00, 0x00, 0x00, 0x0C, 0x00, 0x00, 0x50, 0x00, 0xF1, 0x03};
  return dumlBuildSR(out, cap, kDumlSenderApp, kDumlRecvAssistHost, seq, 0x00, 0x04, 0x12, kPayload,
                     sizeof(kPayload));
}

/// Assist 빈 핑 0x00/0x01 → recv DF 또는 BF (페이로드 없음).
inline size_t dumlAssistEmptyPing(uint8_t* out, size_t cap, uint16_t seq, uint8_t recv) {
  return dumlBuildSR(out, cap, kDumlSenderApp, recv, seq, 0x00, 0x00, 0x01, nullptr, 0);
}

inline size_t dumlSetMode(uint8_t* out, size_t cap, uint16_t seq, uint8_t mode) {
  uint8_t payload[2] = {mode, 0};  // 0=lock 1=follow 2=fpv
  return dumlBuildSR(out, cap, kDumlSenderApp, kDumlRecvGimbal, seq, 0x40, 0x04, 0x4C, payload,
                     sizeof(payload));
}
