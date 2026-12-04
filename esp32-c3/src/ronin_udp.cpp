#include "ronin_udp.h"

#include <Arduino.h>
#include <WiFi.h>
#include <WiFiUdp.h>

#include "ronin_ble.h"

// 바이너리 (LE):
// RATE 10B: 'R''C' ver=1 cmd=1 pan_i16 pitch_i16 roll_i16  (°/s×10)
// ZOOM  6B: 'R''C' ver=1 cmd=2 speed_i16
// STOP  4B: 'R''C' ver=1 cmd=3
// UDP 8282 또는 USB CDC Serial — 같은 프레임. USB는 수신 즉시 배출.

static constexpr uint8_t kVer = 1;
static constexpr uint8_t kCmdRate = 1;
static constexpr uint8_t kCmdZoom = 2;
static constexpr uint8_t kCmdStop = 3;

static WiFiUDP udp;
static bool started = false;
static uint8_t usbAcc[32];
static size_t usbAccLen = 0;

uint16_t roninUdpPort() { return kRoninUdpPort; }

void roninUdpBegin() {
  if (started) return;
  if (udp.begin(kRoninUdpPort)) {
    started = true;
    Serial.print("로닌 UDP ");
    Serial.print(kRoninUdpPort);
    Serial.println(" rate/zoom/stop (+USB 동일프레임)");
  } else {
    Serial.println("로닌 UDP 포트를 열지 못했습니다.");
  }
}

static int16_t rdI16(const uint8_t* p) {
  return (int16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
}

static size_t packetNeed(uint8_t cmd) {
  if (cmd == kCmdStop) return 4;
  if (cmd == kCmdZoom) return 6;
  if (cmd == kCmdRate) return 10;
  return 0;
}

static void handlePacket(const uint8_t* buf, int len) {
  if (len < 4) return;
  if (buf[0] != 'R' || buf[1] != 'C' || buf[2] != kVer) return;
  const uint8_t cmd = buf[3];
  if (cmd == kCmdStop) {
    char reason[96];
    roninBleStop(reason, sizeof(reason));
    return;
  }
  if (cmd == kCmdRate) {
    if (len < 10) return;
    if (!roninBleLinked()) return;
    float pan = rdI16(buf + 4) / 10.0f;
    float pitch = rdI16(buf + 6) / 10.0f;
    float roll = rdI16(buf + 8) / 10.0f;
    roninBleOfferRate(pan, pitch, roll);
    roninBleLoop();  // 즉시 배출(UDP/USB 공통)
    return;
  }
  if (cmd == kCmdZoom) {
    if (len < 6) return;
    if (!roninBleLinked()) return;
    int16_t speed = rdI16(buf + 4);
    roninBleOfferZoom(speed);
    roninBleLoop();
    return;
  }
}

/// USB CDC: 바이트 스트림에서 RC 프레임 동기·즉시 처리.
static void drainUsbSerial() {
  while (Serial.available() > 0) {
    int b = Serial.read();
    if (b < 0) break;
    uint8_t c = (uint8_t)b;
    if (usbAccLen == 0) {
      if (c != 'R') continue;
      usbAcc[usbAccLen++] = c;
      continue;
    }
    if (usbAccLen == 1) {
      if (c != 'C') {
        usbAccLen = (c == 'R') ? 1 : 0;
        if (usbAccLen) usbAcc[0] = 'R';
        continue;
      }
      usbAcc[usbAccLen++] = c;
      continue;
    }
    if (usbAccLen < sizeof(usbAcc)) usbAcc[usbAccLen++] = c;
    else {
      usbAccLen = 0;
      continue;
    }
    if (usbAccLen >= 4) {
      size_t need = packetNeed(usbAcc[3]);
      if (need == 0) {
        // 잘못된 cmd — 'R' 재동기
        usbAccLen = 0;
        continue;
      }
      if (usbAccLen >= need) {
        handlePacket(usbAcc, (int)need);
        usbAccLen = 0;
      }
    }
  }
}

void roninUdpLoop() {
  // USB 먼저(유선·즉시배출). 쌓이면 마지막이 남도록 순서 적용.
  drainUsbSerial();
  if (!started) return;
  for (;;) {
    int n = udp.parsePacket();
    if (n <= 0) break;
    uint8_t buf[32];
    int got = udp.read(buf, sizeof(buf));
    if (got > 0) handlePacket(buf, got);
  }
}
