// DUML 프레임 단위시험. esp32-c3/include/dji_duml.h 와 앱 DumlFrame.swift 가 같은지 봅니다.
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <cmath>
#include "../esp32-c3/include/dji_duml.h"

static int fails = 0;

static void expect(bool ok, const char* msg) {
  if (!ok) {
    std::printf("실패: %s\n", msg);
    fails++;
  }
}

static bool frame_valid(const uint8_t* f, size_t n) {
  if (n < 13 || f[0] != 0x55) return false;
  size_t total = (size_t)(f[1] | ((f[2] & 0x03) << 8));
  if (total != n) return false;
  if (dumlCrc8(f, 3) != f[3]) return false;
  uint16_t got = (uint16_t)(f[n - 2] | (f[n - 1] << 8));
  return dumlCrc16(f, n - 2) == got;
}

int main() {
  // CRC8: 헤더 55 0d 04
  uint8_t hdr[3] = {0x55, 0x0d, 0x04};
  expect(dumlCrc8(hdr, 3) == 0x33, "CRC8(55 0d 04)==0x33");

  uint8_t buf[64];

  // deadman = stick 0,0,0 → center 1024×3
  size_t n = dumlRoninStick(buf, sizeof(buf), 0x0100, 0, 0, 0);
  expect(n == 22, "stick 프레임 길이 22");
  expect(frame_valid(buf, n), "stick CRC 유효");
  expect(buf[9] == 0x04 && buf[10] == 0x01, "CmdSet 0x04 / cmdId 0x01");
  expect(buf[4] == 0x02 && buf[5] == 0x04, "sender 0x02 receiver 0x04");
  uint16_t tilt = (uint16_t)(buf[11] | (buf[12] << 8));
  uint16_t roll = (uint16_t)(buf[13] | (buf[14] << 8));
  uint16_t pan = (uint16_t)(buf[15] | (buf[16] << 8));
  expect(tilt == 1024 && roll == 1024 && pan == 1024, "deadman center 1024×3");
  expect(buf[17] == 0x00 && buf[18] == 0x00 && buf[19] == 0x02, "stick 꼬리 00 00 02");

  // ±27°/s → Δ±400
  n = dumlRoninStick(buf, sizeof(buf), 0x0101, 27.0f, 0, 0);
  expect(frame_valid(buf, n), "pan+27 stick CRC");
  pan = (uint16_t)(buf[15] | (buf[16] << 8));
  expect(pan == 1424, "pan +27 → 1424");

  n = dumlRoninStick(buf, sizeof(buf), 0x0102, -27.0f, 0, 0);
  pan = (uint16_t)(buf[15] | (buf[16] << 8));
  expect(pan == 624, "pan -27 → 624");

  // recenter FE 01
  n = dumlRecenter(buf, sizeof(buf), 0x0200);
  expect(n == 15, "recenter 길이 15");
  expect(frame_valid(buf, n), "recenter CRC");
  expect(buf[9] == 0x04 && buf[10] == 0x4C, "recenter cmd 0x04/0x4C");
  expect(buf[11] == 0xFE && buf[12] == 0x01, "recenter payload FE 01");

  // mode follow=1
  n = dumlSetMode(buf, sizeof(buf), 0x0201, 1);
  expect(frame_valid(buf, n), "mode CRC");
  expect(buf[10] == 0x4C && buf[11] == 0x01 && buf[12] == 0x00, "mode follow payload");

  // mode lock=0
  n = dumlSetMode(buf, sizeof(buf), 0x0202, 0);
  expect(frame_valid(buf, n), "mode lock CRC");
  expect(buf[11] == 0x00 && buf[12] == 0x00, "mode lock payload");

  // mode fpv=2
  n = dumlSetMode(buf, sizeof(buf), 0x0203, 2);
  expect(frame_valid(buf, n), "mode fpv CRC");
  expect(buf[11] == 0x02 && buf[12] == 0x00, "mode fpv payload");

  // wake
  n = dumlAssistEmptyPing(buf, sizeof(buf), 0x01F0, 0x04);
  expect(n == 13, "status query 길이 13");
  expect(frame_valid(buf, n), "status query CRC");
  expect(buf[9] == 0x00 && buf[10] == 0x01, "status query cmd 0x00/0x01");

  n = dumlSleepWake(buf, sizeof(buf), 0x0300, true);
  expect(frame_valid(buf, n), "wake CRC");
  expect(buf[10] == 0x0F && buf[11] == 0x23 && buf[12] == 0x01 && buf[13] == 0x00, "wake payload");

  if (fails == 0) {
    std::printf("DUML 프레임 통과\n");
    return 0;
  }
  std::printf("DUML 프레임 실패 %d건\n", fails);
  return 1;
}
