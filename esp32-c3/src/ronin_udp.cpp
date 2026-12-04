#include "ronin_udp.h"

#include <Arduino.h>
#include <WiFi.h>
#include <WiFiUdp.h>

#include "ronin_ble.h"

// 바이너리 (LE):
// RATE 10B: 'R''C' ver=1 cmd=1 pan_i16 pitch_i16 roll_i16  (°/s×10)
// ZOOM  6B: 'R''C' ver=1 cmd=2 speed_i16
// STOP  4B: 'R''C' ver=1 cmd=3

static constexpr uint8_t kVer = 1;
static constexpr uint8_t kCmdRate = 1;
static constexpr uint8_t kCmdZoom = 2;
static constexpr uint8_t kCmdStop = 3;

static WiFiUDP udp;
static bool started = false;

uint16_t roninUdpPort() { return kRoninUdpPort; }

void roninUdpBegin() {
  if (started) return;
  if (udp.begin(kRoninUdpPort)) {
    started = true;
    Serial.print("로닌 UDP ");
    Serial.print(kRoninUdpPort);
    Serial.println(" rate/zoom/stop");
  } else {
    Serial.println("로닌 UDP 포트를 열지 못했습니다.");
  }
}

static int16_t rdI16(const uint8_t* p) {
  return (int16_t)((uint16_t)p[0] | ((uint16_t)p[1] << 8));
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
    roninBleLoop();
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

void roninUdpLoop() {
  if (!started) return;
  // 쌓인 패킷을 모두 읽어 마지막이 남도록 순서 적용(최신 덮어쓰기).
  for (;;) {
    int n = udp.parsePacket();
    if (n <= 0) break;
    uint8_t buf[32];
    int got = udp.read(buf, sizeof(buf));
    if (got > 0) handlePacket(buf, got);
  }
}
