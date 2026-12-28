#include "ronin_ble.h"
#include "board_net.h"
#include "board_slot.h"
#include "dji_duml.h"
#include "dji_r_frame.h"
#include "duml_stream.h"

#include <Preferences.h>
#include <ctype.h>
#include <string.h>
#include <math.h>

static constexpr size_t kMaxFound = 8;
static RoninFound found[kMaxFound];
static size_t foundCount = 0;

static NimBLEClient* client = nullptr;
static NimBLERemoteCharacteristic* writeChar = nullptr;
static NimBLERemoteCharacteristic* notifyChar = nullptr;
static bool linked = false;
static bool busy = false;
static bool authed = false;
static bool followModeSet = false;   // follow(1) 을 넣은 적 있는지
static uint32_t lastFollowMs = 0;    // follow 마지막 송신(호스트비트와 분리)
static uint32_t lastCtrlKeepMs = 0;  // 04/10 제어 keepalive
// followAge 는 lastFollowMs 기준. Assist 호스트비트가 lastBleSendMs 를 갱신해도 막히지 않음.
static constexpr uint32_t kFollowKeepaliveMs = 5000;
// Assist 실HCI(btsnoop 2026-12-04): 04/12 중앙값 ≈1000ms.
static constexpr uint32_t kAssistHostIdleMs = 1000;
static constexpr uint32_t kAssistHostHoldMs = 1000;
static constexpr uint32_t kControlKeepaliveMs = 10000;
// Assist 스틱 hold 중앙값 ≈200ms.
// 줌 04/2f 실HCI(2026-12-05 100↔0) 간격 중앙 ≈5ms·스텝 중앙 ≈125.
// 우리는 50ms로 스로틀(예전 20ms 과밀→WiFi+BLE 기아).
#if defined(BOARD_SLOT_RMSID)
static constexpr uint32_t kStickHoldGapMs = 120;  // Force 손맛: 재전송 더 촘촘(패드 UDP~50ms 백업)
#else
static constexpr uint32_t kStickHoldGapMs = 200;
#endif
static constexpr uint32_t kZoomHoldGapMs = 50;
// 패드가 「첫 누름만」내면 FW rateHold 가 Assist처럼 재전송.
// 280ms 워치독은 hold 를 스스로 죽여 TF96 끊김 회귀 → 이탈 안전만(수 초).
// RMSID(SC): 3s 재전송+telem 지연이면 우팬 과회전·선꼬임 → 짧게.
#if defined(BOARD_SLOT_RMSID)
static constexpr uint32_t kHoldWatchdogMs = 700;
static constexpr uint32_t kTelemBlindStopMs = 350;  // hold 중 telem 갱신 끊기면 즉시 정지
// 유휴 직후 lastTelemMs 가 이미 오래되면 첫 rate 를 바로 죽여 Force 손맛이 끊김 →
// hold 시작 이후 telem 을 한 번이라도 본 뒤에만 blind stop.
static bool rateHoldSawTelem = false;
// telem 지연 시에도 |Δ|≥110 넘지 않게 추정 적분(decideg).
static float estYawDecideg = 0;
static uint32_t lastEstMs = 0;
static bool estYawValid = false;
#else
// OLED: 패드/UDP가 40ms로 갱신. 백업 hold는 수 초(이탈 안전). 0.5s는
// WS 한 번·지터만으로 hold 자살 → 「잠깐 팬 후 정지」.
static constexpr uint32_t kHoldWatchdogMs = 2500;
#endif
static bool dumlPathOk = false;      // DUML 응답을 본 적 있으면 짧은 대기
static char linkedName[40] = {};
static char linkedId[24] = {};
// SC 과거 성공은 random(1). NVS 없으면 random 을 먼저 시도합니다.
static uint8_t linkedAddrType = BLE_ADDR_RANDOM;
static char writeUuid[8] = {};
static uint16_t seq = 1;
static uint16_t dumlSeq = 0x0100;
static Preferences store;
static RoninTarget targetFilter = RoninTarget::Any;
static RoninScanDiag lastScanDiag = {};
static void loadAbsHomeFromNvs();
static void clearAbsHomePrefs();
static void loadRuntimeCfgFromNvs();
static void persistRuntimeCfg();
static void applySoftWindowFromHome();

// 런타임 한계·속도(앱 즉시적용·NVS). 천장=기존 하드캡(올리지 못함).
#if defined(BOARD_SLOT_RMSID)
static constexpr int16_t kMaxSoftPan = 800;
static constexpr int16_t kMaxHardPan = 900;
static constexpr int16_t kMaxSoftTilt = 450;
static constexpr int16_t kMaxHardTilt = 500;
static constexpr int16_t kMaxSoftRoll = 600;
static constexpr int16_t kMaxHardRoll = 700;
// 앱 3단(빠름 pan70)과 맞춤. 세팅 슬라이더가 천장에 막혀 되돌아가지 않게.
static constexpr float kMaxRatePan = 120.0f;
static constexpr float kMaxRatePitch = 100.0f;
static constexpr float kMaxRateRoll = 100.0f;
static constexpr uint16_t kDefaultHoldGapMs = 100;
#else
// OLED RS2: 무대 UI soft±80 · 하드캡 좌우 각 <120(prefs). 예전 ±30/±35는
// 홈 드리프트·연속 패드에서 hard 킬로 「잠깐 되다 멈춤」이 났음.
static constexpr int16_t kMaxSoftPan = 800;
static constexpr int16_t kMaxHardPan = 1100;
static constexpr int16_t kMaxSoftTilt = 350;
static constexpr int16_t kMaxHardTilt = 500;
static constexpr int16_t kMaxSoftRoll = 450;
static constexpr int16_t kMaxHardRoll = 600;
// RS rate 천장=앱 3단(빠름 pan70/tilt58). 예전 22는 세팅 저장이 바로 되돌아감.
static constexpr float kMaxRatePan = 120.0f;
static constexpr float kMaxRatePitch = 100.0f;
static constexpr float kMaxRateRoll = 100.0f;
static constexpr uint16_t kDefaultHoldGapMs = 120;
#endif
static constexpr uint16_t kMinHoldGapMs = 50;
static constexpr uint16_t kMaxHoldGapMs = 500;

static int16_t cfgSoftPan = kMaxSoftPan;
static int16_t cfgHardPan = kMaxHardPan;
static int16_t cfgSoftTilt = kMaxSoftTilt;
static int16_t cfgHardTilt = kMaxHardTilt;
static int16_t cfgSoftRoll = kMaxSoftRoll;
static int16_t cfgHardRoll = kMaxHardRoll;
static float cfgRatePan = kMaxRatePan;
static float cfgRatePitch = kMaxRatePitch;
static float cfgRateRoll = kMaxRateRoll;
static uint16_t cfgHoldGapMs = kDefaultHoldGapMs;

// 초단 시험(한 축·짧게·자동 stop)
static uint32_t shortTestUntilMs = 0;
static float shortTestPan = 0, shortTestPitch = 0, shortTestRoll = 0;

static int16_t clampDeci(int16_t v, int16_t lo, int16_t hi) {
  if (v < lo) return lo;
  if (v > hi) return hi;
  return v;
}
static float clampF(float v, float lo, float hi) {
  if (v < lo) return lo;
  if (v > hi) return hi;
  return v;
}
static void normalizeRuntimeCfg() {
  cfgSoftPan = clampDeci(cfgSoftPan, 50, kMaxSoftPan);
  cfgHardPan = clampDeci(cfgHardPan, cfgSoftPan, kMaxHardPan);
  cfgSoftTilt = clampDeci(cfgSoftTilt, 50, kMaxSoftTilt);
  cfgHardTilt = clampDeci(cfgHardTilt, cfgSoftTilt, kMaxHardTilt);
  cfgSoftRoll = clampDeci(cfgSoftRoll, 50, kMaxSoftRoll);
  cfgHardRoll = clampDeci(cfgHardRoll, cfgSoftRoll, kMaxHardRoll);
  cfgRatePan = clampF(cfgRatePan, 2.0f, kMaxRatePan);
  cfgRatePitch = clampF(cfgRatePitch, 2.0f, kMaxRatePitch);
  cfgRateRoll = clampF(cfgRateRoll, 2.0f, kMaxRateRoll);
  if (cfgHoldGapMs < kMinHoldGapMs) cfgHoldGapMs = kMinHoldGapMs;
  if (cfgHoldGapMs > kMaxHoldGapMs) cfgHoldGapMs = kMaxHoldGapMs;
}

// 최신 목표만 남김. writeWithoutResponse 한 번에 하나. 타입별 주기는 Assist HCI.
static constexpr uint32_t kMinSendGapMs = 20;  // 이종 프레임 최소 간격
static bool offerMovePending = false;
static bool offerRatePending = false;
static bool offerZoomPending = false;
static bool rateHoldActive = false;  // Assist처럼 ~200ms 스틱 재전송
static bool zoomHoldActive = false;  // Assist처럼 ~50ms 04/2f 재전송
static uint16_t assistZoomPos = 20;  // Assist 04/2f 절대줌(실HCI ~20..4100)
static constexpr int16_t kZoomStepCap = 130;  // Assist |dpos| 중앙≈125(2026-12-05)
static float offerPan = 0;
static float offerPitch = 0;
static float offerRoll = 0;
static float offerRatePan = 0;
static float offerRatePitch = 0;
static float offerRateRoll = 0;
static bool offerHome = false;
static int16_t offerZoomSpeed = 0;
static uint32_t lastBleSendMs = 0;
static uint32_t lastStickMs = 0;
static uint32_t lastZoomMs = 0;
static uint32_t lastRateOfferMs = 0;
static uint32_t lastZoomOfferMs = 0;
// 앱·hello 진단용 마지막 명령 각도(절대각).
static float cmdPan = 0;
static float cmdPitch = 0;
static float cmdRoll = 0;
// 연속 속도 가감속 출력(°/s). stop 시 0.
static float rampOutPan = 0;
static float rampOutPitch = 0;
static float rampOutRoll = 0;
static void clearOffersAndCmd();

// FFF4 알림을 모아 응답 코드를 봅니다. write 성공만으로 움직였다고 치지 않습니다.
static constexpr size_t kRxCap = 256;
static uint8_t rxBuf[kRxCap];
static volatile size_t rxLen = 0;
static volatile uint8_t lastAaCmdSet = 0;
static volatile uint8_t lastAaCmdId = 0;
static volatile uint8_t lastAaRet = 0xFF;
static volatile bool lastAaOk = false;
static volatile uint8_t lastDumlCmdSet = 0;
static volatile uint8_t lastDumlCmdId = 0;
static volatile bool lastDumlSeen = false;
// 0x05 Push Position 텔레메트리(decideg). 움직임 눈확인 보조.
static volatile int16_t telemPitch = 0;
static volatile int16_t telemRoll = 0;
static volatile int16_t telemYaw = 0;
static volatile bool telemOk = false;
static volatile uint32_t lastTelemMs = 0;
// status 로 알리는 각도. 알림은 BLE 작업이, status 는 loop 가 다루므로 묶어서 잠급니다.
static DumlStream notifyStream;
static volatile bool notifyStreamStale = false;
static GimbalAngleReport angleReport;
static portMUX_TYPE angleMux = portMUX_INITIALIZER_UNLOCKED;

static void clearRx() {
  rxLen = 0;
  lastAaOk = false;
  lastAaRet = 0xFF;
  lastAaCmdSet = 0;
  lastAaCmdId = 0;
  lastDumlSeen = false;
  lastDumlCmdSet = 0;
  lastDumlCmdId = 0;
  // telem 은 유지(연속 비교용). clearRx 로 지우지 않음.
}

/// 새 각도를 잘리지 않게 읽습니다. rxBuf 는 256바이트에서 끝이 잘려 각도를 놓칠 수 있습니다.
static void ingestAngles(const uint8_t* data, size_t len) {
  if (notifyStreamStale) {
    notifyStreamStale = false;
    notifyStream.reset();
  }
  notifyStream.feed(data, len, [](uint8_t cmdSet, uint8_t cmdId, const uint8_t* p, size_t plen) {
    DumlAngles a;
    if (cmdSet != 0x04) return;
    if (cmdId == 0x05 && plen >= 6) {
      // RS2·SC 캡처에는 없는 답입니다. 예전처럼 한계 계산에만 씁니다.
      a.pitch = (int16_t)(p[0] | ((uint16_t)p[1] << 8));
      a.roll = (int16_t)(p[2] | ((uint16_t)p[3] << 8));
      a.yaw = (int16_t)(p[4] | ((uint16_t)p[5] << 8));
    } else if (cmdId != 0x66 || !dumlReadAngles(p, plen, &a)) {
      return;
    }
    const uint32_t now = millis();
    portENTER_CRITICAL(&angleMux);
    telemPitch = a.pitch;
    telemRoll = a.roll;
    telemYaw = a.yaw;
    if (cmdId == 0x66) angleReport.received(a, now);
    portEXIT_CRITICAL(&angleMux);
    telemOk = true;
    lastTelemMs = now;
  });
}

static void ingestNotify(const uint8_t* data, size_t len) {
  if (data == nullptr || len == 0) return;
  ingestAngles(data, len);
  size_t at = rxLen;
  if (at >= kRxCap) {
    at = 0;
    rxLen = 0;
  }
  size_t n = len;
  if (at + n > kRxCap) n = kRxCap - at;
  memcpy(rxBuf + at, data, n);
  rxLen = at + n;

  // AA 프레임 스캔
  for (size_t i = 0; i + 16 <= rxLen; i++) {
    if (rxBuf[i] != 0xAA) continue;
    size_t total = (size_t)rxBuf[i + 1] | (((size_t)(rxBuf[i + 2] & 0x03)) << 8);
    if (total < 16 || total > 128 || i + total > rxLen) continue;
    uint8_t cmdSet = 0, cmdId = 0, cmdType = 0;
    const uint8_t* payload = nullptr;
    size_t payloadLen = 0;
    if (!djiParseHeader(rxBuf + i, total, &cmdSet, &cmdId, &cmdType, &payload, &payloadLen)) continue;
    lastAaCmdSet = cmdSet;
    lastAaCmdId = cmdId;
    if ((cmdType & 0x20) != 0 && payloadLen >= 1) {
      lastAaRet = payload[0];
      lastAaOk = true;
    }
  }
  // DUML 프레임 스캔 — CRC16 맞는 것만 (가짜 푸시·오파싱으로 0x14「된다」 방지).
  for (size_t i = 0; i + 13 <= rxLen; i++) {
    if (rxBuf[i] != 0x55) continue;
    size_t total = (size_t)rxBuf[i + 1] | (((size_t)(rxBuf[i + 2] & 0x03)) << 8);
    if (total < 13 || total > 200 || i + total > rxLen) continue;
    uint16_t got = (uint16_t)rxBuf[i + total - 2] | ((uint16_t)rxBuf[i + total - 1] << 8);
    if (dumlCrc16(rxBuf + i, total - 2) != got) continue;
    lastDumlCmdSet = rxBuf[i + 9];
    lastDumlCmdId = rxBuf[i + 10];
    lastDumlSeen = true;
    // 각도 값은 ingestAngles 가 넣습니다. 여기서는 칸에 각도 답이 남아 있는 동안 lastTelemMs 만 새로 고칩니다.
    // SC 의 350ms 정지 감시가 이 시각에 맞춰져 있고 실제 각도는 1초에 한 번만 오므로, 없애면 조종이 끊깁니다.
    if (rxBuf[i + 9] == 0x04) {
      const uint8_t* p = rxBuf + i + 11;
      DumlAngles seen;
      if ((rxBuf[i + 10] == 0x05 && total >= 13 + 6) ||
          (rxBuf[i + 10] == 0x66 && dumlReadAngles(p, total - 13, &seen))) {
        lastTelemMs = millis();
      }
    }
  }
}

static void onNotify(NimBLERemoteCharacteristic* /*c*/, uint8_t* data, size_t len, bool /*isNotify*/) {
  ingestNotify(data, len);
}

void roninBleSetTarget(RoninTarget target) { targetFilter = target; }
RoninTarget roninBleTarget() { return targetFilter; }

static bool passesTarget(const char* lower) {
  if (targetFilter == RoninTarget::Rs2Only) return nameMatchesRs2(lower);
  if (targetFilter == RoninTarget::ScOnly) return nameMatchesSc(lower);
  return true;
}

static void lowerCopy(char* out, size_t cap, const char* in) {
  if (out == nullptr || cap == 0) return;
  size_t i = 0;
  for (; in != nullptr && in[i] != 0 && i + 1 < cap; i++) {
    out[i] = (char)tolower((unsigned char)in[i]);
  }
  out[i] = 0;
}

static bool textHas(const char* hay, const char* needle) {
  if (hay == nullptr || needle == nullptr || needle[0] == 0) return false;
  return strstr(hay, needle) != nullptr;
}

// RS·SC 공통: 이름에 ronin/rs/rsc 가 있거나, FFF0+DJI(0x08AA)이면서 액션캠 이름이 아닐 때.
// 공식 앱은 SC를 "Ronin-SC" 로 찾고 FFF0 을 씁니다. RS 2 실기 광고도 FFF0·DJI 제조사입니다.
static bool isActionCamName(const char* lower) {
  return textHas(lower, "osmo") || textHas(lower, "action") || textHas(lower, "pocket");
}

static bool hasDjiManufacturer(NimBLEAdvertisedDevice& device) {
  std::string raw = device.getManufacturerData();
  if (raw.size() < 2) return false;
  uint16_t company = (uint8_t)raw[0] | ((uint16_t)(uint8_t)raw[1] << 8);
  return company == 0x08AA;
}

static bool looksLikeRonin(NimBLEAdvertisedDevice& device) {
  std::string name = device.getName();
  char lower[64];
  lowerCopy(lower, sizeof(lower), name.c_str());
  if (isActionCamName(lower)) return false;
  // 우리 기판 핫스팟·광고 이름은 짐벌이 아닙니다(S3-Ulanzi 등을 SC 로 오인하지 않음).
  if (isOurBoardBleName(lower)) return false;
  if (textHas(lower, "ronin") || textHas(lower, "ronin-sc") || textHas(lower, "ronin_sc") ||
      textHas(lower, "ronin sc") || textHas(lower, "dji rs") || textHas(lower, "rs 2") ||
      textHas(lower, "rs2") || textHas(lower, "rsc") || textHas(lower, "rsc2") ||
      textHas(lower, "rsc 2") || textHas(lower, "rs 3") || textHas(lower, "rs3") ||
      textHas(lower, "rs 4") || textHas(lower, "rs4")) {
    return true;
  }
  const bool fff0 = device.isAdvertisingService(NimBLEUUID((uint16_t)0xFFF0));
  // 이름이 비어 있어도 FFF0+DJI 면 짐벌 후보(SC 약전계에서 이름 누락 대비).
  if (fff0 && (hasDjiManufacturer(device) || textHas(lower, "dji") || name.empty())) {
    if (name.empty() && !hasDjiManufacturer(device) && targetFilter != RoninTarget::ScOnly) return false;
    return true;
  }
  return false;
}

static void pauseProvision() {
  NimBLEAdvertising* advertising = NimBLEDevice::getAdvertising();
  if (advertising != nullptr) advertising->stop();
}

static void resumeProvision() {
  NimBLEAdvertising* advertising = NimBLEDevice::getAdvertising();
  if (advertising != nullptr) advertising->start();
}

static uint32_t nextAutoPairMs = 0;
static uint32_t linkDropCount = 0;
static uint32_t lastLinkDropMs = 0;
static bool reconnecting = false;
static bool motorWakePending = false;
static uint32_t lastMotorWakeMs = 0;
static uint32_t stickWriteFailStreak = 0;
#if defined(BOARD_SLOT_RMSID)
// 속도 캡은 cfgRate*(런타임·NVS). 천장=기존 하드캡.
static constexpr uint32_t kAutoPairFastMs = 2000;
static constexpr uint32_t kAutoPairIdleMs = 8000;
#else
// OLED RS2: 기본 soft/hard·캡은 cfg*(천장=기존 하드캡).
static constexpr uint32_t kAutoPairFastMs = 8000;
static constexpr uint32_t kAutoPairIdleMs = 45000;
// soft/hard 근접 시 freeze 대신 절대홈(시선고정점) 복귀. TF 앱이 rate를
// 계속 밀어내도 바로 재이탈하지 않게 쿨다운.
static bool limitHomePending = false;
static uint8_t limitHomeKind = 0;  // 1=soft 2=hard
static uint32_t lastLimitHomeMs = 0;
static uint32_t limitHomeCooldownUntil = 0;
static constexpr uint32_t kLimitHomeDebounceMs = 1500;
static constexpr uint32_t kLimitHomeCooldownMs = 1200;
#endif

static void clearLink(bool keepPrefs) {
  const bool wasLinked = linked;
  writeChar = nullptr;
  notifyChar = nullptr;
  linked = false;
  authed = false;
  followModeSet = false;
  lastFollowMs = 0;
  dumlPathOk = false;
  clearOffersAndCmd();
  writeUuid[0] = 0;
  clearRx();
  if (client != nullptr) {
    if (client->isConnected()) client->disconnect();
    NimBLEDevice::deleteClient(client);
    client = nullptr;
  }
  notifyStreamStale = true;
  portENTER_CRITICAL(&angleMux);
  angleReport.linkLost();
  portEXIT_CRITICAL(&angleMux);
  if (!keepPrefs) {
    linkedName[0] = 0;
    linkedId[0] = 0;
    linkedAddrType = BLE_ADDR_RANDOM;
    store.begin("ronin-c3", false);
    store.remove("gimbalName");
    store.remove("gimbalId");
    store.remove("gimbalAddrType");
    store.end();
    clearAbsHomePrefs();
    reconnecting = false;
  } else if (!linkedName[0]) {
    // 끊김·페어 실패 뒤에도 저장 이름으로 자동 재연결되게 이름을 유지/복구합니다.
    store.begin("ronin-c3", true);
    String savedName = store.getString("gimbalName", "");
    String savedId = store.getString("gimbalId", "");
    linkedAddrType = store.getUChar("gimbalAddrType", BLE_ADDR_RANDOM);
    store.end();
    if (!savedName.isEmpty()) strncpy(linkedName, savedName.c_str(), sizeof(linkedName) - 1);
    if (!savedId.isEmpty()) strncpy(linkedId, savedId.c_str(), sizeof(linkedId) - 1);
  }
  if (wasLinked && keepPrefs && linkedName[0]) {
    linkDropCount++;
    lastLinkDropMs = millis();
    reconnecting = true;
    motorWakePending = true;
    nextAutoPairMs = millis() + kAutoPairFastMs;
  }
  resumeProvision();
}

void roninBleBegin() {
  store.begin("ronin-c3", false);
  String savedName = store.getString("gimbalName", "");
  String savedId = store.getString("gimbalId", "");
  linkedAddrType = store.getUChar("gimbalAddrType", BLE_ADDR_RANDOM);
  store.end();
  if (!savedName.isEmpty()) {
    strncpy(linkedName, savedName.c_str(), sizeof(linkedName) - 1);
  }
  if (!savedId.isEmpty()) {
    strncpy(linkedId, savedId.c_str(), sizeof(linkedId) - 1);
  }
  loadAbsHomeFromNvs();
  loadRuntimeCfgFromNvs();
  // 준 표: MTU ≥185. 연결 시 협상(NimBLE 1.4 에 exchangeMTU API 없음).
  NimBLEDevice::setMTU(185);
}

static bool bleWrite(const uint8_t* frame, size_t len);  // 아래 정의

/// 끝단 삑·잠김 방지 하드캡 · SC Force / 재연결 주기는 위쪽 constexpr.
/// telem(decideg) soft limit. SC는 **절대 홈** 고정(페어·첫 prepare·시선고정).
static bool softLimOk = false;
static bool absHomeLocked = false;  // SC: 절대 홈 고정됨(NVS)
static int16_t softHomeYaw = 0, softHomePitch = 0, softHomeRoll = 0;
static int16_t softPanMin = -900, softPanMax = 900;      // ±90°
static int16_t softPitchMin = -450, softPitchMax = 450;  // ±45°
static int16_t softRollMin = -600, softRollMax = 600;    // ±60°
static constexpr int16_t kSoftMargin = 30;  // 3° 여유에서 soft stop
#if defined(BOARD_SLOT_RMSID)
// soft/hard 스팬은 cfg*(런타임). 절대 천장은 고정(한 바퀴 금지).
static constexpr int16_t kAbsPanCeiling = 1000; // |Δ|≥100° 절대 금지
static constexpr int16_t kRefuseLockFar = 900;  // |yaw|>90°면 자동 잠금 거부
static constexpr uint32_t kTelemStaleHoldKillMs = 350;  // hold 중 telem 350ms 정체 → 킬
#endif
static float clampAxisRate(float dps, float cap) {
  if (dps > cap) return cap;
  if (dps < -cap) return -cap;
  return dps;
}
/// 한계 쪽으로 밀어붙이면 그 축 rate=0 (끝단 삑·잠김 방지).
/// 텔레메트리가 오래되면(>1.5s) soft stop 안 함 → 죽은 telem 이 틸트·요를 0으로 고정하는 회귀 방지.
static float softStopAxis(float dps, int16_t telem, int16_t lo, int16_t hi) {
  if (!softLimOk || !telemOk) return dps;
  uint32_t age = millis() - lastTelemMs;
  if (lastTelemMs == 0 || age > 1500) return dps;
  if (dps > 0 && telem >= (hi - kSoftMargin)) return 0;
  if (dps < 0 && telem <= (lo + kSoftMargin)) return 0;
  return dps;
}
static void applySoftWindowFromHome() {
  softPanMin = (int16_t)(softHomeYaw - cfgSoftPan);
  softPanMax = (int16_t)(softHomeYaw + cfgSoftPan);
  softPitchMin = (int16_t)(softHomePitch - cfgSoftTilt);
  softPitchMax = (int16_t)(softHomePitch + cfgSoftTilt);
  softRollMin = (int16_t)(softHomeRoll - cfgSoftRoll);
  softRollMax = (int16_t)(softHomeRoll + cfgSoftRoll);
  softLimOk = true;
}
#if defined(BOARD_SLOT_OLED)
/// soft/hard 근접·킬 → 절대홈 복귀 예약(freeze 금지). debounce로 스팸 방지.
static void requestLimitHome(uint8_t kind) {
  const uint32_t now = millis();
  if (lastLimitHomeMs != 0 && (now - lastLimitHomeMs) < kLimitHomeDebounceMs) return;
  if (limitHomePending) return;
  limitHomePending = true;
  limitHomeKind = kind;
  rateHoldActive = false;
  zoomHoldActive = false;
  offerRatePending = false;
  offerZoomPending = false;
  offerMovePending = false;
  offerRatePan = offerRatePitch = offerRateRoll = 0;
  lastRateOfferMs = 0;
}
/// 쿨다운 중 바깥 방향 rate 차단(TF 앱이 홈 직후 재이탈 방지).
static void blockOutboundDuringCooldown(float* panDps, float* pitchDps, float* rollDps) {
  if (!limitHomeCooldownUntil || !softLimOk || !telemOk) return;
  if ((int32_t)(millis() - limitHomeCooldownUntil) >= 0) return;
  const int panDelta = (int)telemYaw - (int)softHomeYaw;
  const int pitDelta = (int)telemPitch - (int)softHomePitch;
  const int rolDelta = (int)telemRoll - (int)softHomeRoll;
  if (*panDps > 0 && panDelta > 0) *panDps = 0;
  if (*panDps < 0 && panDelta < 0) *panDps = 0;
  if (*pitchDps > 0 && pitDelta > 0) *pitchDps = 0;
  if (*pitchDps < 0 && pitDelta < 0) *pitchDps = 0;
  if (*rollDps > 0 && rolDelta > 0) *rollDps = 0;
  if (*rollDps < 0 && rolDelta < 0) *rollDps = 0;
}
#endif
static void persistAbsHome() {
#if defined(BOARD_SLOT_RMSID)
  store.begin("ronin-c3", false);
  store.putBool("absHomeOk", absHomeLocked);
  store.putShort("absHomeYaw", softHomeYaw);
  store.putShort("absHomePit", softHomePitch);
  store.putShort("absHomeRol", softHomeRoll);
  store.end();
#endif
}
static void loadAbsHomeFromNvs() {
#if defined(BOARD_SLOT_RMSID)
  store.begin("ronin-c3", true);
  absHomeLocked = store.getBool("absHomeOk", false);
  if (absHomeLocked) {
    softHomeYaw = store.getShort("absHomeYaw", 0);
    softHomePitch = store.getShort("absHomePit", 0);
    softHomeRoll = store.getShort("absHomeRol", 0);
    applySoftWindowFromHome();
  }
  store.end();
#endif
}
static void clearAbsHomePrefs() {
#if defined(BOARD_SLOT_RMSID)
  absHomeLocked = false;
  softLimOk = false;
  store.begin("ronin-c3", false);
  store.remove("absHomeOk");
  store.remove("absHomeYaw");
  store.remove("absHomePit");
  store.remove("absHomeRol");
  store.end();
#endif
}
static void persistRuntimeCfg() {
  store.begin("ronin-c3", false);
  store.putShort("cfgSoftPan", cfgSoftPan);
  store.putShort("cfgHardPan", cfgHardPan);
  store.putShort("cfgSoftPit", cfgSoftTilt);
  store.putShort("cfgHardPit", cfgHardTilt);
  store.putShort("cfgSoftRol", cfgSoftRoll);
  store.putShort("cfgHardRol", cfgHardRoll);
  store.putShort("cfgRatePan", (int16_t)lroundf(cfgRatePan * 10.0f));
  store.putShort("cfgRatePit", (int16_t)lroundf(cfgRatePitch * 10.0f));
  store.putShort("cfgRateRol", (int16_t)lroundf(cfgRateRoll * 10.0f));
  store.putUShort("cfgHoldGap", cfgHoldGapMs);
  store.putUChar("cfgVer", 1);
  store.end();
}
static void loadRuntimeCfgFromNvs() {
  store.begin("ronin-c3", true);
  if (store.getUChar("cfgVer", 0) >= 1) {
    cfgSoftPan = store.getShort("cfgSoftPan", cfgSoftPan);
    cfgHardPan = store.getShort("cfgHardPan", cfgHardPan);
    cfgSoftTilt = store.getShort("cfgSoftPit", cfgSoftTilt);
    cfgHardTilt = store.getShort("cfgHardPit", cfgHardTilt);
    cfgSoftRoll = store.getShort("cfgSoftRol", cfgSoftRoll);
    cfgHardRoll = store.getShort("cfgHardRol", cfgHardRoll);
    cfgRatePan = store.getShort("cfgRatePan", (int16_t)lroundf(cfgRatePan * 10.0f)) / 10.0f;
    cfgRatePitch = store.getShort("cfgRatePit", (int16_t)lroundf(cfgRatePitch * 10.0f)) / 10.0f;
    cfgRateRoll = store.getShort("cfgRateRol", (int16_t)lroundf(cfgRateRoll * 10.0f)) / 10.0f;
    cfgHoldGapMs = store.getUShort("cfgHoldGap", cfgHoldGapMs);
  }
  store.end();
  // 옛 천장(SC18·OLED14)으로 저장된 값은 새 천장으로 올립니다. 사용자가 더 낮춘 값은 유지.
#if defined(BOARD_SLOT_RMSID)
  if (cfgRatePan >= 17.5f && cfgRatePan <= 18.5f) cfgRatePan = kMaxRatePan;
  if (cfgRatePitch >= 13.5f && cfgRatePitch <= 14.5f) cfgRatePitch = kMaxRatePitch;
  if (cfgHoldGapMs >= 115 && cfgHoldGapMs <= 125) cfgHoldGapMs = kDefaultHoldGapMs;
#else
  if (cfgRatePan >= 13.5f && cfgRatePan <= 14.5f) cfgRatePan = kMaxRatePan;
  if (cfgRatePitch >= 9.5f && cfgRatePitch <= 10.5f) cfgRatePitch = kMaxRatePitch;
  if (cfgHoldGapMs >= 190 && cfgHoldGapMs <= 210) cfgHoldGapMs = kDefaultHoldGapMs;
#endif
  normalizeRuntimeCfg();
  if (softLimOk) applySoftWindowFromHome();
}
/// SC 절대 홈 잠금. force=시선고정(현재 yaw로 재고정). 비force는 미잠금일 때만.
/// 끝단(|yaw| 큼 / 기존 홈에서 멂)에서 자동 잠금·재잠금 금지 → soft 창 밀림·한 바퀴 방지.
static bool lockAbsoluteHomeFromTelem(bool force, char* why, size_t whyCap) {
  if (why && whyCap) why[0] = 0;
  if (!telemOk) {
    if (why && whyCap) snprintf(why, whyCap, "telem 없음");
    softLimOk = false;
    return false;
  }
#if defined(BOARD_SLOT_RMSID)
  softHomePitch = telemPitch;
  softHomeRoll = telemRoll;
  if (absHomeLocked && !force) {
    // 이미 고정: soft 창만 절대 홈 기준으로 재적용. 홈 좌표는 절대 안 옮김.
    applySoftWindowFromHome();
    if (why && whyCap) {
      snprintf(why, whyCap, "절대홈유지 yaw=%d(Δ=%d)", (int)softHomeYaw,
               (int)telemYaw - (int)softHomeYaw);
    }
    return true;
  }
  if (!force) {
    // 첫 잠금: 끝단 자세면 거부(홈 밀림 버그 재발 차단).
    if (abs((int)telemYaw) > (int)kRefuseLockFar) {
      softLimOk = false;
      if (why && whyCap) {
        snprintf(why, whyCap, "끝단 yaw=%d — 절대홈 자동잠금 거부(시선고정 필요)", (int)telemYaw);
      }
      return false;
    }
  }
  softHomeYaw = telemYaw;
  absHomeLocked = true;
  applySoftWindowFromHome();
  persistAbsHome();
  if (why && whyCap) {
    snprintf(why, whyCap, "절대홈고정 yaw=%d force=%u", (int)softHomeYaw, force ? 1u : 0u);
  }
  return true;
#else
  softHomeYaw = telemYaw;
  softHomePitch = telemPitch;
  softHomeRoll = telemRoll;
  applySoftWindowFromHome();  // soft 창=cfgSoft*(런타임)
  if (why && whyCap) snprintf(why, whyCap, "soft홈 yaw=%d span=%d", (int)softHomeYaw,
                              (int)cfgSoftPan);
  return true;
#endif
}
static void captureSoftLimitsFromTelem() {
  // 호환: prepare 경로 — SC는 비force 절대홈(끝단 재잠금 금지).
  char why[96];
  lockAbsoluteHomeFromTelem(false, why, sizeof(why));
  Serial.println(why);
}

/// follow(1)=잠금 해제. 이동 중엔 force 아니면 재전송하지 않습니다(끼어듦·튀김 방지).
static bool ensureFollow(bool force) {
  uint32_t now = millis();
  if (!force && followModeSet) return true;
  // 직전 write 직후면 스킵(kMinSendGap). lastFollowMs 는 갱신하지 않음 → 다음 루프에서 재시도.
  // ※ 500ms 조용함 요구는 Assist 호스트비트(250ms)에 영원히 막혀 keepalive 가 죽으므로 쓰지 않음.
  if (force && lastBleSendMs != 0 && (now - lastBleSendMs) < kMinSendGapMs && followModeSet) {
    return false;
  }
  uint8_t mode[40];
  size_t modeLen = dumlSetMode(mode, sizeof(mode), dumlSeq++, 1);
  if (modeLen == 0 || !bleWrite(mode, modeLen)) return false;
  followModeSet = true;
  lastFollowMs = now;
  lastBleSendMs = now;  // prepare 직후에도 bleAge 가 살아 있게
  return true;
}

static void clearOffersAndCmd() {
  offerMovePending = false;
  offerRatePending = false;
  offerZoomPending = false;
  rateHoldActive = false;
  zoomHoldActive = false;
#if defined(BOARD_SLOT_RMSID)
  rateHoldSawTelem = false;
  estYawValid = false;
  lastEstMs = 0;
#endif
  offerPan = 0;
  offerPitch = 0;
  offerRoll = 0;
  offerRatePan = 0;
  offerRatePitch = 0;
  offerRateRoll = 0;
  offerHome = false;
  offerZoomSpeed = 0;
  lastRateOfferMs = 0;
  lastZoomOfferMs = 0;
  cmdPan = 0;
  cmdPitch = 0;
  cmdRoll = 0;
  rampOutPan = rampOutPitch = rampOutRoll = 0;
}

bool roninBlePrepare(char* reason, size_t reasonCap) {
  if (reason == nullptr || reasonCap == 0) return false;
  reason[0] = 0;
  if (!roninBleLinked()) {
    snprintf(reason, reasonCap, "붙은 로닌이 없습니다. 먼저 페어하세요.");
    return false;
  }
  clearOffersAndCmd();
  followModeSet = false;
  lastFollowMs = 0;
  if (!ensureFollow(true)) {
    snprintf(reason, reasonCap, "follow(잠금 해제) 명령을 보내지 못했습니다.");
    return false;
  }
  // Suspend 상태면 모터가 안 돎 → Resume(0x0D/0x2AB5).
  {
    uint8_t resume[40];
    size_t n = dumlSuspendResume(resume, sizeof(resume), dumlSeq++, true);
    if (n > 0 && bleWrite(resume, n)) {
      lastBleSendMs = millis();
      delay(40);
    }
  }
  // Assist 실HCI: 04/12→E5 호스트비트 + 00/01→DF/BF 핑이 스틱보다 앞·사이에 연속.
  // RS3 wake(0x0F)/keepalive(0x10) 은 해당 캡처 TX 0건 → 보조로만 유지.
  {
    uint8_t buf[48];
    size_t n = dumlSleepWake(buf, sizeof(buf), dumlSeq++, true);
    if (n > 0 && bleWrite(buf, n)) {
      lastBleSendMs = millis();
      delay(40);
    }
    n = dumlControlKeepalive(buf, sizeof(buf), dumlSeq++);
    if (n > 0 && bleWrite(buf, n)) {
      lastBleSendMs = millis();
      delay(40);
    }
    for (int i = 0; i < 5; i++) {
      n = dumlAssistHostBeat(buf, sizeof(buf), dumlSeq++);
      if (n > 0 && bleWrite(buf, n)) lastBleSendMs = millis();
      delay(40);
      if ((i % 2) == 0) {
        n = dumlAssistEmptyPing(buf, sizeof(buf), dumlSeq++, kDumlRecvZoom);
        if (n > 0 && bleWrite(buf, n)) lastBleSendMs = millis();
        delay(20);
        n = dumlAssistEmptyPing(buf, sizeof(buf), dumlSeq++, kDumlRecvAssistBf);
        if (n > 0 && bleWrite(buf, n)) lastBleSendMs = millis();
        delay(20);
      }
    }
    for (int i = 0; i < 3; i++) {
      n = dumlRoninStick(buf, sizeof(buf), dumlSeq++, 0, 0, 0);
      if (n > 0 && bleWrite(buf, n)) lastBleSendMs = millis();
      delay(50);
    }
  }
  // SC: 절대홈 고정(이미 잠겼으면 유지·끝단에서 재잠금 금지). 제자리는 action:home 만.
  delay(80);
  char homeWhy[96];
  const bool homeOk = lockAbsoluteHomeFromTelem(false, homeWhy, sizeof(homeWhy));
  snprintf(reason, reasonCap,
           "%s 준비: follow·resume·Assist04/12·%s soft=%u lock=%u. follow=%u auth=%u",
           linkedName, homeWhy, softLimOk ? 1u : 0u, absHomeLocked ? 1u : 0u,
           followModeSet ? 1u : 0u, authed ? 1u : 0u);
  return homeOk || softLimOk || absHomeLocked;
}

#if defined(BOARD_SLOT_RMSID)
/// 명시적 시선고정: 현재 yaw를 절대 홈으로 강제 재고정.
bool roninBleLockHome(char* reason, size_t reasonCap) {
  if (reason == nullptr || reasonCap == 0) return false;
  reason[0] = 0;
  if (!roninBleLinked()) {
    snprintf(reason, reasonCap, "붙은 로닌이 없습니다. 먼저 페어하세요.");
    return false;
  }
  char why[96];
  if (!lockAbsoluteHomeFromTelem(true, why, sizeof(why))) {
    snprintf(reason, reasonCap, "시선고정 실패: %s", why);
    return false;
  }
  snprintf(reason, reasonCap, "%s 시선고정(절대홈): %s", linkedName, why);
  return true;
}
#else
bool roninBleLockHome(char* reason, size_t reasonCap) {
  if (reason == nullptr || reasonCap == 0) return false;
  return roninBlePrepare(reason, reasonCap);
}
#endif

bool roninBleWake(char* reason, size_t reasonCap) {
  return roninBlePrepare(reason, reasonCap);
}

bool roninBleStop(char* reason, size_t reasonCap) {
  if (reason == nullptr || reasonCap == 0) return false;
  reason[0] = 0;
  shortTestUntilMs = 0;
  shortTestPan = shortTestPitch = shortTestRoll = 0;
#if defined(BOARD_SLOT_OLED)
  // 수동 정지가 한계홈보다 우선.
  limitHomePending = false;
#endif
  if (!roninBleLinked()) {
    snprintf(reason, reasonCap, "붙은 로닌이 없습니다. 먼저 페어하세요.");
    return false;
  }
  clearOffersAndCmd();
  clearRx();
  bool ok = false;
  uint8_t frame[48];
  // Assist HCI: release 시 스틱 center(1024). SC는 연속 2~3회로 정지 반응 강화.
#if defined(BOARD_SLOT_RMSID)
  for (int i = 0; i < 3; i++) {
    size_t len = dumlRoninStick(frame, sizeof(frame), dumlSeq++, 0, 0, 0);
    if (len > 0 && bleWrite(frame, len)) {
      ok = true;
      lastBleSendMs = millis();
    }
    if (i < 2) delay(12);
  }
#else
  size_t len = dumlRoninStick(frame, sizeof(frame), dumlSeq++, 0, 0, 0);
  if (len > 0 && bleWrite(frame, len)) ok = true;
  lastBleSendMs = millis();
#endif
  snprintf(reason, reasonCap, ok ? "%s 정지(스틱center)·대기열 비움." : "%s 정지 write 실패.", linkedName);
  return ok;
}

void roninBleFillStatus(JsonDocument& doc) {
  portENTER_CRITICAL(&angleMux);
  GimbalAngleReport angle = angleReport;
  portEXIT_CRITICAL(&angleMux);
  if (!roninBleLinked()) angle.linkLost();
  doc["bleLinked"] = roninBleLinked() ? 1 : 0;
  if (linkedName[0]) doc["paired"] = linkedName;
  if (linkedId[0]) doc["pairedId"] = linkedId;
  doc["savedAddrType"] = linkedAddrType;
  doc["follow"] = followModeSet ? 1 : 0;
  doc["authed"] = authed ? 1 : 0;
  doc["offerMove"] = offerMovePending ? 1 : 0;
  doc["offerRate"] = offerRatePending ? 1 : 0;
  doc["offerZoom"] = offerZoomPending ? 1 : 0;
  doc["rateHold"] = rateHoldActive ? 1 : 0;
  doc["zoomHold"] = zoomHoldActive ? 1 : 0;
  doc["reconnecting"] = reconnecting ? 1 : 0;
  doc["motorWakePending"] = motorWakePending ? 1 : 0;
  doc["linkDropCount"] = (int)linkDropCount;
  doc["stickFailStreak"] = (int)stickWriteFailStreak;
#if defined(BOARD_SLOT_RMSID)
  doc["assistForce"] = 1;
#else
  doc["assistForce"] = 0;
#endif
  doc["rateCapPan"] = (int)lroundf(cfgRatePan);
  doc["rateCapPitch"] = (int)lroundf(cfgRatePitch);
  doc["rateCapRoll"] = (int)lroundf(cfgRateRoll);
  doc["softPanSpan"] = (int)cfgSoftPan;
  doc["hardPanAbort"] = (int)cfgHardPan;
  doc["softTiltSpan"] = (int)cfgSoftTilt;
  doc["hardTiltAbort"] = (int)cfgHardTilt;
  doc["softRollSpan"] = (int)cfgSoftRoll;
  doc["hardRollAbort"] = (int)cfgHardRoll;
  doc["holdGapMs"] = (int)cfgHoldGapMs;
  doc["zoomPos"] = (int)assistZoomPos;
  doc["zoomSpd"] = (int)offerZoomSpeed;
  doc["softLim"] = softLimOk ? 1 : 0;
#if defined(BOARD_SLOT_RMSID)
  doc["absHomeLocked"] = absHomeLocked ? 1 : 0;
  doc["absHomeYaw"] = (int)softHomeYaw;
  doc["panFromHome"] = angle.live ? ((int)angle.angles.yaw - (int)softHomeYaw) : 0;
#else
  doc["absHomeLocked"] = softLimOk ? 1 : 0;
  doc["absHomeYaw"] = (int)softHomeYaw;
  // OLED: soft 홈 대비 Δ(decideg). 예전 0 고정은 ±30 abort를 못 봄.
  doc["panFromHome"] = (softLimOk && angle.live) ? ((int)angle.angles.yaw - (int)softHomeYaw) : 0;
  doc["limitHome"] = limitHomePending ? 1 : 0;
  doc["limitHomeKind"] = (int)limitHomeKind;  // 1=soft 2=hard
  doc["limitHomeCool"] =
      (limitHomeCooldownUntil && (int32_t)(millis() - limitHomeCooldownUntil) < 0) ? 1 : 0;
#endif
  doc["softPanMin"] = softPanMin;
  doc["softPanMax"] = softPanMax;
  doc["softPitchMin"] = softPitchMin;
  doc["softPitchMax"] = softPitchMax;
  doc["softRollMin"] = softRollMin;
  doc["softRollMax"] = softRollMax;
  doc["cmdPan"] = (int)lroundf(cmdPan);
  doc["cmdPitch"] = (int)lroundf(cmdPitch);
  doc["cmdRoll"] = (int)lroundf(cmdRoll);
  doc["writeUuid"] = writeUuid[0] ? writeUuid : "";
  doc["writeNr"] = (writeChar != nullptr && writeChar->canWriteNoResponse()) ? 1 : 0;
  doc["lastDumlSet"] = (int)lastDumlCmdSet;
  doc["lastDumlId"] = (int)lastDumlCmdId;
  doc["lastDumlSeen"] = lastDumlSeen ? 1 : 0;
  uint32_t now = millis();
  // telemSeq: 켠 뒤로 새 각도를 받은 횟수. telemAgeMs: 그 각도를 받은 지 지난 시간(없으면 -1).
  doc["telemOk"] = angle.live ? 1 : 0;
  doc["telemSeq"] = angle.seq;
  doc["telemAgeMs"] = angle.ageMs(now);
  doc["telemPitch"] = (int)angle.angles.pitch;
  doc["telemRoll"] = (int)angle.angles.roll;
  doc["telemYaw"] = (int)angle.angles.yaw;
  doc["followAgeMs"] = (followModeSet && lastFollowMs) ? (int)(now - lastFollowMs) : -1;
  doc["bleAgeMs"] = lastBleSendMs ? (int)(now - lastBleSendMs) : -1;
  doc["adsRaw"] = lastScanDiag.adsRaw;
  doc["adsFff0"] = lastScanDiag.adsFff0;
  doc["adsLooksDrop"] = lastScanDiag.adsLooksDrop;
  doc["adsMatched"] = lastScanDiag.adsMatched;
}

/// 스트림용: 최신 절대각 한 프레임만 writeWithoutResponse. 긴 notify 대기 없음.
static bool streamAbsNow(float panDeg, float pitchDeg, float rollDeg, bool home) {
  if (!roninBleLinked()) return false;
  if (home) {
    panDeg = 0;
    pitchDeg = 0;
    rollDeg = 0;
  }
  // TF124: tip(#34 미포함)에서 SC 요가 반대 → RMSID 롤 부호 반전을 한 번 더 맞춤(앱/실기 동일 방향).
  // 이미 follow 면 재전송 없음(이동 중 끼어듦 방지). 미설정일 때만 1회.
  if (!followModeSet && !ensureFollow(true)) return false;
  uint8_t frame[48];
  size_t len = 0;
  if (home) {
    len = dumlRecenter(frame, sizeof(frame), dumlSeq++);
  } else {
    // TF124: 연속 패드 체감 — 0.8s는 최고단이 너무 느림. 논홈 0.22s(하드웨어 따라잡기).
    len = dumlAbsAngle(frame, sizeof(frame), dumlSeq++, panDeg, pitchDeg, 0.22f, rollDeg);
  }
  if (len == 0) return false;
  clearRx();
  bool ok = bleWrite(frame, len);
  lastBleSendMs = millis();
  if (ok) {
    dumlPathOk = true;  // 스트림은 write 성패만. 눈확인 전 「된다」 아님.
    cmdPan = panDeg;
    cmdPitch = pitchDeg;
    cmdRoll = rollDeg;
  }
  return ok;
}

static bool streamZoomNow(int16_t speed) {
  if (!roninBleLinked()) return false;
#if defined(BOARD_SLOT_RMSID)
  (void)speed;
  return false;
#else
  {
    char lower[40];
    lowerCopy(lower, sizeof(lower), linkedName);
    if (nameMatchesSc(lower) && !nameMatchesRs2(lower)) return false;
  }
  // Assist HCI: 절대 pos 스트림. 패드 speed → 틱당 가산(상한 kZoomStepCap).
  if (speed != 0) {
    int16_t step = speed;
    if (step > kZoomStepCap) step = kZoomStepCap;
    if (step < -kZoomStepCap) step = -kZoomStepCap;
    int32_t next = (int32_t)assistZoomPos + (int32_t)step;
    if (next < 20) next = 20;
    if (next > 4100) next = 4100;
    assistZoomPos = (uint16_t)next;
  }
  uint8_t frame[48];
  size_t len = dumlAssistZoomPos(frame, sizeof(frame), dumlSeq++, assistZoomPos);
  if (len == 0) return false;
  bool ok = bleWrite(frame, len);
  // 실패 시 갭을 먹지 않음 → 다음 루프 즉시 재시도(끊김 완화).
  if (ok) lastBleSendMs = millis();
  return ok;
#endif
}

/// 연속 속도 가감속(HCI 체감). 목표 °/s 로 한 틱에 최대 step 만 이동.
/// stop(0) 은 즉시 0 — 준 표 stop 우선.
#if defined(BOARD_SLOT_RMSID)
static constexpr float kRateAccelStep = 12.0f;  // 즉각감 유지·오버슈트 완화 (캡18≈2틱)
#else
static constexpr float kRateAccelStep = 5.0f;  // ≈20ms 틱 기준 가속
#endif
static float approachRate(float cur, float tgt, float step) {
  float d = tgt - cur;
  if (d > step) return cur + step;
  if (d < -step) return cur - step;
  return tgt;
}

/// 모터 절전·일시정지 의심 시 Assist식 깨우기(0x04/0x0F) 1회. SC Force 유지용.
static bool ensureMotorAwake() {
  if (!roninBleLinked()) return false;
  uint32_t now = millis();
  if (lastMotorWakeMs != 0 && (now - lastMotorWakeMs) < 1200) return true;
  uint8_t frame[48];
  size_t n = dumlSleepWake(frame, sizeof(frame), dumlSeq++, true);
  bool ok = (n > 0 && bleWrite(frame, n));
  if (ok) {
    lastBleSendMs = now;
    lastMotorWakeMs = now;
    motorWakePending = false;
    stickWriteFailStreak = 0;
  } else {
    motorWakePending = true;
  }
  return ok;
}

/// 패드용 속도(°/s). 절대각 누적·겹침 없이 누르는 동안만 회전.
/// Assist HCI: FFF5 스틱 0x04/0x01(요=roll). SC Force 캡·깨우기 포함.
static bool streamRateNow(float panDps, float pitchDps, float rollDps) {
  if (!roninBleLinked()) return false;
  panDps = clampAxisRate(panDps, cfgRatePan);
  pitchDps = clampAxisRate(pitchDps, cfgRatePitch);
  rollDps = clampAxisRate(rollDps, cfgRateRoll);
#if defined(BOARD_SLOT_RMSID)
  // 절대홈 가드: soft±80 · |Δ|≥90 hold 킬(telem 또는 추정) · telem 정체 킬.
  // 원인(한 바퀴): telem 이 hold 중 갱신되지 않아 soft/hard 가 정체 홈값만 보고 rate 계속 송신.
  bool scLimitKill = false;
  if (!absHomeLocked) {
    panDps = pitchDps = rollDps = 0;
    scLimitKill = true;
  } else {
    // 1) 추정 yaw 갱신(soft/hard 전에). telem 신선하면 동기, 아니면 직전 송신 rate 적분.
    const uint32_t nowEst = millis();
    const bool telemFresh =
        telemOk && lastTelemMs != 0 && (nowEst - lastTelemMs) <= 250;
    if (telemFresh) {
      estYawDecideg = (float)telemYaw;
      estYawValid = true;
      lastEstMs = nowEst;
    } else if (estYawValid && lastEstMs != 0) {
      const float dt = (nowEst - lastEstMs) / 1000.0f;
      if (dt > 0.0f && dt < 0.5f) {
        // 직전 램프 출력(또는 목표)으로 최악 경로 적분. °/s → decideg ×10.
        const float usePan = (rampOutPan != 0.0f) ? rampOutPan : panDps;
        estYawDecideg += usePan * 10.0f * dt;
      }
      lastEstMs = nowEst;
    } else if (telemOk) {
      estYawDecideg = (float)telemYaw;
      estYawValid = true;
      lastEstMs = nowEst;
    }
  }
#endif
  // soft stop: 저장된 한계 근처에서 해당 축만 정지.
  {
    const float panIn = panDps;
    const float pitchIn = pitchDps;
    const float rollIn = rollDps;
#if defined(BOARD_SLOT_OLED)
    blockOutboundDuringCooldown(&panDps, &pitchDps, &rollDps);
#endif
#if defined(BOARD_SLOT_RMSID)
    // telem 정체 시 softStopAxis 의 age>1.5s 우회를 피하고, 추정 yaw 로 soft 창 적용.
    if (absHomeLocked && softLimOk && estYawValid) {
      const uint32_t age = (lastTelemMs == 0) ? 99999u : (millis() - lastTelemMs);
      const int16_t panForSoft =
          (age > 200) ? (int16_t)lroundf(estYawDecideg) : telemYaw;
      if (panDps > 0 && panForSoft >= (softPanMax - kSoftMargin)) panDps = 0;
      if (panDps < 0 && panForSoft <= (softPanMin + kSoftMargin)) panDps = 0;
    } else {
      panDps = softStopAxis(panDps, telemYaw, softPanMin, softPanMax);
    }
#else
    panDps = softStopAxis(panDps, telemYaw, softPanMin, softPanMax);
#endif
    pitchDps = softStopAxis(pitchDps, telemPitch, softPitchMin, softPitchMax);
    rollDps = softStopAxis(rollDps, telemRoll, softRollMin, softRollMax);
#if defined(BOARD_SLOT_RMSID)
    if (panIn != 0.0f && panDps == 0.0f) scLimitKill = true;
#elif defined(BOARD_SLOT_OLED)
    // soft 끝단에서 바깥 rate가 막히면 freeze 대신 절대홈 복귀.
    if (softLimOk && telemOk && lastTelemMs != 0 && (millis() - lastTelemMs) <= 1500) {
      const int panAbs = abs((int)telemYaw - (int)softHomeYaw);
      const int pitAbs = abs((int)telemPitch - (int)softHomePitch);
      const int rolAbs = abs((int)telemRoll - (int)softHomeRoll);
      const bool softEdge =
          panAbs >= ((int)cfgSoftPan - (int)kSoftMargin) ||
          pitAbs >= ((int)cfgSoftTilt - (int)kSoftMargin) ||
          rolAbs >= ((int)cfgSoftRoll - (int)kSoftMargin);
      const bool softBlocked =
          (panIn != 0.0f && panDps == 0.0f) || (pitchIn != 0.0f && pitchDps == 0.0f) ||
          (rollIn != 0.0f && rollDps == 0.0f);
      if (softEdge && softBlocked && (rateHoldActive || panIn != 0.0f || pitchIn != 0.0f ||
                                      rollIn != 0.0f)) {
        requestLimitHome(1);
        panDps = pitchDps = rollDps = 0;
      }
      // hard: freeze 금지 → 절대홈 복귀.
      if (panAbs >= (int)cfgHardPan || pitAbs >= (int)cfgHardTilt ||
          rolAbs >= (int)cfgHardRoll) {
        requestLimitHome(2);
        panDps = pitchDps = rollDps = 0;
      }
    }
#endif
  }
  // 가감속: stop 은 즉시, 그 외는 목표로 램프.
  const bool stopAll = (panDps == 0.0f && pitchDps == 0.0f && rollDps == 0.0f);
  if (stopAll) {
    rampOutPan = rampOutPitch = rampOutRoll = 0;
  } else {
    rampOutPan = approachRate(rampOutPan, panDps, kRateAccelStep);
    rampOutPitch = approachRate(rampOutPitch, pitchDps, kRateAccelStep);
    rampOutRoll = approachRate(rampOutRoll, rollDps, kRateAccelStep);
    panDps = rampOutPan;
    pitchDps = rampOutPitch;
    rollDps = rampOutRoll;
  }
#if defined(BOARD_SLOT_RMSID)
  if (absHomeLocked && !scLimitKill) {
    const uint32_t nowEst = millis();
    // 이번 틱 송신 rate 로 한 번 더 밀어(램프 반영) hard 판단.
    if (!stopAll && estYawValid) {
      // 이미 위에서 dt 적분함. 여기선 판단만.
    }
    int panAbs = 0;
    if (telemOk && lastTelemMs != 0 && (nowEst - lastTelemMs) <= 1500) {
      panAbs = abs((int)telemYaw - (int)softHomeYaw);
    }
    if (estYawValid) {
      const int panAbsEst = abs((int)lroundf(estYawDecideg) - (int)softHomeYaw);
      if (panAbsEst > panAbs) panAbs = panAbsEst;
    }
    if (panAbs >= (int)cfgHardPan || panAbs >= (int)kAbsPanCeiling) {
      panDps = pitchDps = rollDps = 0;
      scLimitKill = true;
    }
    if (!stopAll && rateHoldActive && lastTelemMs != 0 &&
        (nowEst - lastTelemMs) >= kTelemStaleHoldKillMs && rateHoldSawTelem) {
      panDps = pitchDps = rollDps = 0;
      scLimitKill = true;
    }
  }
  if (scLimitKill) {
    rateHoldActive = false;
    rateHoldSawTelem = false;
    estYawValid = false;
    lastEstMs = 0;
    offerRatePending = false;
    offerRatePan = offerRatePitch = offerRateRoll = 0;
    lastRateOfferMs = 0;
    rampOutPan = rampOutPitch = rampOutRoll = 0;
    panDps = pitchDps = rollDps = 0;
  }
  // TF124: SC rate 롤 부호도 tip 반대 → 반전 제거(한 번 더 맞춤).
  if (!stopAll && !scLimitKill && (motorWakePending || stickWriteFailStreak >= 2)) {
    ensureMotorAwake();
  }
#endif
  if (!followModeSet && !ensureFollow(true)) return false;
  uint8_t frame[48];
  size_t n = dumlRoninStick(frame, sizeof(frame), dumlSeq++, panDps, pitchDps, rollDps);
  bool ok = (n > 0 && bleWrite(frame, n));
  if (ok) {
    lastBleSendMs = millis();
    dumlPathOk = true;
    stickWriteFailStreak = 0;
    cmdPan = panDps;
    cmdPitch = pitchDps;
    cmdRoll = rollDps;
  } else {
    stickWriteFailStreak++;
#if defined(BOARD_SLOT_RMSID)
    if (stickWriteFailStreak >= 2) motorWakePending = true;
#endif
  }
  return ok;
}

static void drainLatestOffers() {
  if (busy) return;
  if (!roninBleLinked()) return;
#if defined(BOARD_SLOT_OLED)
  // soft/hard → 절대홈(시선고정점) 복귀. recenter(0)이 아니라 softHome 절대각.
  if (limitHomePending) {
    uint32_t now = millis();
    if (lastBleSendMs != 0 && (now - lastBleSendMs) < kMinSendGapMs) return;
    limitHomePending = false;
    lastLimitHomeMs = now;
    limitHomeCooldownUntil = now + kLimitHomeCooldownMs;
    rateHoldActive = false;
    zoomHoldActive = false;
    offerRatePending = false;
    offerZoomPending = false;
    offerMovePending = false;
    offerRatePan = offerRatePitch = offerRateRoll = 0;
    rampOutPan = rampOutPitch = rampOutRoll = 0;
    streamRateNow(0, 0, 0);
    const float py = softHomeYaw / 10.0f;
    const float pp = softHomePitch / 10.0f;
    const float pr = softHomeRoll / 10.0f;
    const bool ok = streamAbsNow(py, pp, pr, false);
    Serial.printf("OLED limitHome kind=%u abs(%.1f,%.1f,%.1f) %s\n", (unsigned)limitHomeKind, py,
                  pp, pr, ok ? "wr" : "fail");
    lastStickMs = millis();
    return;
  }
#endif
  if (!offerMovePending && !offerRatePending && !offerZoomPending &&
      !rateHoldActive && !zoomHoldActive) {
    return;
  }
  uint32_t now = millis();
  if (lastBleSendMs != 0 && (now - lastBleSendMs) < kMinSendGapMs) return;

  // 1) stop 최우선(줌 hold 보다 앞). rate 0 offer.
  if (offerRatePending &&
      offerRatePan == 0.0f && offerRatePitch == 0.0f && offerRateRoll == 0.0f) {
    offerRatePending = false;
    rateHoldActive = false;
    if (streamRateNow(0, 0, 0)) lastStickMs = millis();
    return;
  }
  // 2) 새 rate offer(연속 속도) — 줌보다 앞(최신값 덮어쓰기·즉각감).
  if (offerRatePending) {
    float pan = offerRatePan;
    float pitch = offerRatePitch;
    float roll = offerRateRoll;
    offerRatePending = false;
    if (streamRateNow(pan, pitch, roll)) lastStickMs = millis();
    return;
  }
  // 3) Assist: 줌 프레임 ~50ms.
  if (offerZoomPending || zoomHoldActive) {
    const bool fresh = offerZoomPending;
    if (!fresh && lastZoomMs != 0 && (now - lastZoomMs) < kZoomHoldGapMs) {
      // 줌 hold 대기 → rate hold 로
    } else {
      int16_t speed = offerZoomSpeed;
      offerZoomPending = false;
      if (speed == 0) zoomHoldActive = false;
      if (streamZoomNow(speed)) lastZoomMs = millis();
      return;
    }
  }
  // 4) Assist: 스틱 hold ~200ms(앱 20ms 갱신 백업).
  if (rateHoldActive) {
    if (lastStickMs != 0 && (now - lastStickMs) < cfgHoldGapMs) return;
    if (streamRateNow(offerRatePan, offerRatePitch, offerRateRoll)) lastStickMs = millis();
    return;
  }
  if (offerMovePending) {
    float pan = offerPan;
    float pitch = offerPitch;
    float roll = offerRoll;
    bool home = offerHome;
    offerMovePending = false;
    streamAbsNow(pan, pitch, roll, home);
  }
}

void roninBleOfferMove(float panDeg, float pitchDeg, float rollDeg, bool home) {
  offerPan = panDeg;
  offerPitch = pitchDeg;
  offerRoll = rollDeg;
  offerHome = home;
  offerMovePending = true;
  offerRatePending = false;
  if (!home) {
    cmdPan = panDeg;
    cmdPitch = pitchDeg;
    cmdRoll = rollDeg;
  } else {
    cmdPan = 0;
    cmdPitch = 0;
    cmdRoll = 0;
  }
}

void roninBleOfferRate(float panDps, float pitchDps, float rollDps) {
  offerRatePan = panDps;
  offerRatePitch = pitchDps;
  offerRateRoll = rollDps;
  offerRatePending = true;
  offerMovePending = false;
  // 0/0/0 은 속도 유지 해제(정지 경로와 맞춤). 그 외는 hold.
  const bool nextHold = !(panDps == 0.0f && pitchDps == 0.0f && rollDps == 0.0f);
#if defined(BOARD_SLOT_RMSID)
  if (nextHold && !rateHoldActive) {
    rateHoldSawTelem = false;
    // hold 시작: 추정 yaw 를 현재 telem(또는 절대홈)으로 맞춤.
    if (telemOk) {
      estYawDecideg = (float)telemYaw;
      estYawValid = true;
    } else if (absHomeLocked) {
      estYawDecideg = (float)softHomeYaw;
      estYawValid = true;
    } else {
      estYawValid = false;
    }
    lastEstMs = millis();
  }
  if (!nextHold) {
    rateHoldSawTelem = false;
    estYawValid = false;
    lastEstMs = 0;
  }
#endif
  rateHoldActive = nextHold;
  cmdPan = panDps;
  cmdPitch = pitchDps;
  cmdRoll = rollDps;
  lastRateOfferMs = millis();
  if (!rateHoldActive) lastRateOfferMs = 0;
}

void roninBleOfferZoom(int16_t speed) {
  offerZoomSpeed = speed;
  offerZoomPending = true;
  // 0=홀드 해제. 그 외=Assist(~50ms) 스트림.
  zoomHoldActive = (speed != 0);
  lastZoomOfferMs = millis();
  if (!zoomHoldActive) lastZoomOfferMs = 0;
}

void roninBleLoop() {
  if (client != nullptr && linked && !client->isConnected()) {
    Serial.println("로닌 블루투스가 끊겼습니다. 빠른 재연결·깨우기 대기.");
    clearLink(true);
  }
  // 초단 시험: 만료 시 강제 stop(잔여 hold·긴 rate 금지).
  if (shortTestUntilMs != 0) {
    uint32_t now = millis();
    if ((int32_t)(now - shortTestUntilMs) >= 0) {
      shortTestUntilMs = 0;
      shortTestPan = shortTestPitch = shortTestRoll = 0;
      char stopWhy[64];
      roninBleStop(stopWhy, sizeof(stopWhy));
    } else {
      roninBleOfferRate(shortTestPan, shortTestPitch, shortTestRoll);
    }
  }
  // 붙어 있으면 추가 스캔 없음. Assist 주기(스틱200·줌50)로 비움 — 최우선.
  drainLatestOffers();
  // 앱 stop 이 WS 로 늦을 때: offer 갱신 없으면 Assist처럼 곧 중립.
  {
    uint32_t now = millis();
#if defined(BOARD_SLOT_RMSID)
    // hold 중 telem 이 「갱신되다가」 멈추면 soft-stop 실패·과회전 → 중립.
    // 유휴 직후 stale telem 만으로 첫 스틱을 죽이지 않음(Force 연속 손맛).
    if (rateHoldActive && lastTelemMs != 0) {
      if (!rateHoldSawTelem) {
        // offer 이후(또는 hold 시작 근처) telem 이 오면 감시 시작.
        if (lastTelemMs + 50 >= lastRateOfferMs ||
            (now - lastTelemMs) < kTelemBlindStopMs) {
          rateHoldSawTelem = true;
        }
      } else if ((now - lastTelemMs) >= kTelemBlindStopMs) {
        rateHoldActive = false;
        rateHoldSawTelem = false;
        offerRatePending = false;
        offerRatePan = offerRatePitch = offerRateRoll = 0;
        streamRateNow(0, 0, 0);
        lastStickMs = millis();
        Serial.println("SC telem blind → rate 정지");
      }
    }
#endif
    if (rateHoldActive && lastRateOfferMs != 0 &&
        (now - lastRateOfferMs) >= kHoldWatchdogMs) {
      rateHoldActive = false;
#if defined(BOARD_SLOT_RMSID)
      rateHoldSawTelem = false;
#endif
      offerRatePending = false;
      offerRatePan = offerRatePitch = offerRateRoll = 0;
      streamRateNow(0, 0, 0);
      lastStickMs = millis();
    }
    if (zoomHoldActive && lastZoomOfferMs != 0 &&
        (now - lastZoomOfferMs) >= kHoldWatchdogMs) {
      zoomHoldActive = false;
      offerZoomPending = false;
      offerZoomSpeed = 0;
      streamZoomNow(0);
      lastZoomMs = millis();
    }
  }
  // Assist HCI: 04/12→E5 ≈1000ms. 스틱/줌 drain 우선.
  {
    uint32_t now = millis();
    static uint32_t lastAssistHostMs = 0;
    const bool ctrlHold = rateHoldActive || zoomHoldActive;
    const uint32_t hostGap = ctrlHold ? kAssistHostHoldMs : kAssistHostIdleMs;
    const bool followDue = followModeSet &&
        (lastFollowMs == 0 || (now - lastFollowMs) >= kFollowKeepaliveMs);
    // pending 이 있으면 다음 drain 에 양보.
    const bool offerBusy = offerRatePending || offerZoomPending || offerMovePending;
    if (!busy && roninBleLinked() && !offerBusy && !followDue &&
        (now - lastBleSendMs) >= kMinSendGapMs &&
        (lastAssistHostMs == 0 || (now - lastAssistHostMs) >= hostGap)) {
      uint8_t buf[48];
      size_t n = dumlAssistHostBeat(buf, sizeof(buf), dumlSeq++);
      if (n > 0 && bleWrite(buf, n)) {
        lastBleSendMs = now;
        lastAssistHostMs = now;
      }
    }
  }
  // follow keepalive: lastFollowMs 기준. 최소 BLE 갭만 지키면 호스트비트와 교대 가능.
  {
    uint32_t now = millis();
    if (!busy && roninBleLinked() && !offerMovePending && !offerZoomPending &&
        !rateHoldActive && !zoomHoldActive && !offerRatePending &&
        (lastFollowMs == 0 || (now - lastFollowMs) >= kFollowKeepaliveMs) &&
        (lastBleSendMs == 0 || (now - lastBleSendMs) >= kMinSendGapMs)) {
      ensureFollow(true);
    }
  }
  // 유휴 시 04/10 제어 keepalive(잠자기 완화). hold 중 금지.
  {
    uint32_t now = millis();
    if (!busy && roninBleLinked() && !rateHoldActive && !zoomHoldActive &&
        !offerRatePending && !offerMovePending && !offerZoomPending &&
        (now - lastBleSendMs) >= kMinSendGapMs &&
        (lastCtrlKeepMs == 0 || (now - lastCtrlKeepMs) >= kControlKeepaliveMs)) {
      uint8_t buf[48];
      size_t n = dumlControlKeepalive(buf, sizeof(buf), dumlSeq++);
      if (n > 0 && bleWrite(buf, n)) {
        lastBleSendMs = now;
        lastCtrlKeepMs = now;
      }
    }
  }
  // 끊김 후 저장 이름으로 다시 붙습니다. SC Force는 빠른 재시도.
  // 연결 중에는 절대 스캔·재페어하지 않습니다(BLE 라디오 부하 분리).
  if (!busy && !roninBleLinked() && linkedName[0] && millis() >= nextAutoPairMs) {
    reconnecting = true;
    nextAutoPairMs = millis() + kAutoPairIdleMs;
    char reason[160];
    if (roninBlePair(linkedName, linkedId, reason, sizeof(reason))) {
      Serial.println(reason);
      reconnecting = false;
      motorWakePending = true;
      ensureMotorAwake();
      nextAutoPairMs = millis() + kAutoPairFastMs;
    } else {
      Serial.println(reason);
      // 실패해도 SC는 곧 다시(준: 끊김 신속 대응).
      nextAutoPairMs = millis() + kAutoPairFastMs;
    }
    boardNetPump();
  }
}

void roninBleDrop() {
#if defined(BOARD_SLOT_RMSID)
  // SC Force: 끊어도 저장 이름 유지 → 2s 자동 재페어·깨우기.
  clearLink(true);
#else
  clearLink(false);
#endif
}

bool roninBleBusy() { return busy; }

bool roninBleLinked() { return linked && client != nullptr && client->isConnected() && writeChar != nullptr; }

const char* roninBleName() { return linkedName[0] ? linkedName : ""; }

const char* roninBleSavedId() { return linkedId[0] ? linkedId : ""; }

uint8_t roninBleSavedAddrType() { return linkedAddrType; }

RoninScanDiag roninBleLastScanDiag() { return lastScanDiag; }

static void absorbScanResults(NimBLEScanResults& results) {
  for (int i = 0; i < results.getCount(); i++) {
    NimBLEAdvertisedDevice device = results.getDevice(i);
    lastScanDiag.adsRaw++;
    if (device.isAdvertisingService(NimBLEUUID((uint16_t)0xFFF0))) lastScanDiag.adsFff0++;
    if (hasDjiManufacturer(device)) lastScanDiag.adsDjiMfg++;

    std::string name = device.getName();
    char lower[64];
    lowerCopy(lower, sizeof(lower), name.c_str());
    if (isOurBoardBleName(lower)) {
      lastScanDiag.adsOurBoard++;
      continue;
    }
    if (!looksLikeRonin(device)) {
      lastScanDiag.adsLooksDrop++;
      continue;
    }
    if (name.empty()) {
      name = std::string("DJI-FFF0-") + device.getAddress().toString();
    }
    lowerCopy(lower, sizeof(lower), name.c_str());
    if (textHas(lower, "dji-fff0-")) {
      if (targetFilter != RoninTarget::ScOnly && targetFilter != RoninTarget::Any) {
        lastScanDiag.adsTargetDrop++;
        continue;
      }
    } else if (!passesTarget(lower)) {
      lastScanDiag.adsTargetDrop++;
      continue;
    }
    if (foundCount >= kMaxFound) continue;
    RoninFound row = {};
    strncpy(row.name, name.c_str(), sizeof(row.name) - 1);
    strncpy(row.id, device.getAddress().toString().c_str(), sizeof(row.id) - 1);
    row.addrType = device.getAddressType();
    bool dup = false;
    for (size_t j = 0; j < foundCount; j++) {
      if (strcmp(found[j].id, row.id) == 0) {
        dup = true;
        break;
      }
    }
    if (dup) continue;
    found[foundCount++] = row;
    lastScanDiag.adsMatched++;
    Serial.print("로닌 후보 ");
    Serial.print(row.name);
    Serial.print(" ");
    Serial.println(row.id);
  }
}

size_t roninBleScan(RoninFound* out, size_t cap, bool manageBusy) {
  if (out == nullptr || cap == 0) return 0;
  if (manageBusy) busy = true;
  pauseProvision();
  if (NimBLEDevice::getScan()->isScanning()) {
    NimBLEDevice::getScan()->stop();
  }
  NimBLEScan* scan = NimBLEDevice::getScan();
  scan->setActiveScan(true);
  // 윈도우를 절반만 열어 와이파이·웹소켓이 BLE 스캔에 질식하지 않게 합니다.
  scan->setInterval(160);
  scan->setWindow(48);
  scan->setDuplicateFilter(false);
  foundCount = 0;
  lastScanDiag = {};
  // SC 약전계(-100 근처)는 짧으면 놓칩니다. SC 전용은 2초×8=16초.
  const int rounds = (targetFilter == RoninTarget::ScOnly) ? 8 : 5;
  // SC 는 윈도우를 조금 넓혀 약한 광고를 더 받습니다(와이파이와 타협).
  if (targetFilter == RoninTarget::ScOnly) {
    scan->setInterval(120);
    scan->setWindow(80);
  }
  for (int round = 0; round < rounds; round++) {
    NimBLEScanResults results = scan->start(2, false);
    absorbScanResults(results);
    scan->clearResults();
    boardNetPump();
    if (foundCount > 0 && targetFilter == RoninTarget::ScOnly) break;  // 하나라도 잡히면 바로 끝
  }
  if (!roninBleLinked()) resumeProvision();
  if (manageBusy) busy = false;
  size_t n = foundCount < cap ? foundCount : cap;
  for (size_t i = 0; i < n; i++) out[i] = found[i];
  Serial.printf("스캔진단 raw=%u fff0=%u dji=%u board=%u looksDrop=%u targetDrop=%u match=%u\n",
                lastScanDiag.adsRaw, lastScanDiag.adsFff0, lastScanDiag.adsDjiMfg,
                lastScanDiag.adsOurBoard, lastScanDiag.adsLooksDrop, lastScanDiag.adsTargetDrop,
                lastScanDiag.adsMatched);
  return n;
}

void roninBleFillList(JsonDocument& doc) {
  JsonArray list = doc["gimbals"].to<JsonArray>();
  for (size_t i = 0; i < foundCount; i++) {
    JsonObject row = list.add<JsonObject>();
    row["id"] = found[i].id;
    row["name"] = found[i].name;
    row["addrType"] = found[i].addrType;
  }
  if (roninBleLinked()) {
    doc["paired"] = linkedName;
    doc["pairedId"] = linkedId;
  } else if (linkedName[0]) {
    doc["saved"] = linkedName;
  }
  if (linkedId[0]) {
    doc["savedId"] = linkedId;
    doc["savedAddrType"] = linkedAddrType;
  }
  doc["adsRaw"] = lastScanDiag.adsRaw;
  doc["adsFff0"] = lastScanDiag.adsFff0;
  doc["adsDjiMfg"] = lastScanDiag.adsDjiMfg;
  doc["adsOurBoard"] = lastScanDiag.adsOurBoard;
  doc["adsLooksDrop"] = lastScanDiag.adsLooksDrop;
  doc["adsTargetDrop"] = lastScanDiag.adsTargetDrop;
  doc["adsMatched"] = lastScanDiag.adsMatched;
}

static bool bleWrite(const uint8_t* frame, size_t len) {
  if (writeChar == nullptr || frame == nullptr || len == 0) return false;
  // FFF5 는 write-without-response 가 정석. response=true 는 ~500ms 로 속도 hold 가 끊김.
  return writeChar->writeValue(const_cast<uint8_t*>(frame), len, false);
}

static bool waitAaReply(uint8_t wantSet, uint8_t wantId, uint32_t ms) {
  uint32_t start = millis();
  while (millis() - start < ms) {
    boardNetPump();
    if (lastAaOk && lastAaCmdSet == wantSet && lastAaCmdId == wantId) return true;
    delay(5);
  }
  return lastAaOk && lastAaCmdSet == wantSet && lastAaCmdId == wantId;
}

static bool waitAnyNotify(uint32_t ms) {
  uint32_t start = millis();
  size_t before = rxLen;
  while (millis() - start < ms) {
    boardNetPump();
    if (rxLen > before || lastAaOk || lastDumlSeen) return true;
    delay(5);
  }
  return rxLen > before || lastAaOk || lastDumlSeen;
}

/// 특정 DUML cmdSet/cmdId 응답만 성공으로 칩니다. 아무 푸시나 보면 가짜 ack 가 됩니다.
static bool waitDumlCmd(uint8_t wantSet, uint8_t wantId, uint32_t ms) {
  uint32_t start = millis();
  while (millis() - start < ms) {
    boardNetPump();
    if (lastDumlSeen && lastDumlCmdSet == wantSet && lastDumlCmdId == wantId) return true;
    delay(5);
  }
  return lastDumlSeen && lastDumlCmdSet == wantSet && lastDumlCmdId == wantId;
}

static bool openServices(NimBLEClient* next, char* reason, size_t reasonCap) {
  NimBLERemoteService* service = next->getService(NimBLEUUID((uint16_t)0xFFF0));
  if (service == nullptr) {
    snprintf(reason, reasonCap, "로닌 서비스 FFF0 을 찾지 못했습니다.");
    return false;
  }
  clearRx();
  notifyChar = service->getCharacteristic(NimBLEUUID((uint16_t)0xFFF4));
  if (notifyChar != nullptr && notifyChar->canNotify()) {
    notifyChar->subscribe(true, onNotify, true);
    delay(80);
  }
  // FFF5 만 씁니다. FFF3 은 쓰기가 받아도 짐벌이 무시하는 경우가 있습니다.
  NimBLERemoteCharacteristic* write = service->getCharacteristic(NimBLEUUID((uint16_t)0xFFF5));
  const char* uuidUsed = "FFF5";
  if (write == nullptr || !(write->canWrite() || write->canWriteNoResponse())) {
    write = service->getCharacteristic(NimBLEUUID((uint16_t)0xFFF3));
    uuidUsed = "FFF3";
  }
  if (write == nullptr || !(write->canWrite() || write->canWriteNoResponse())) {
    snprintf(reason, reasonCap, "로닌 쓰기 특성 FFF5·FFF3 을 찾지 못했습니다.");
    return false;
  }
  writeChar = write;
  strncpy(writeUuid, uuidUsed, sizeof(writeUuid) - 1);
  // FFF4 에 [0x01,0x00] 페어 트리거(오즈모·로닌 공통 패턴).
  if (notifyChar != nullptr && (notifyChar->canWrite() || notifyChar->canWriteNoResponse())) {
    uint8_t kick[2] = {0x01, 0x00};
    if (notifyChar->canWriteNoResponse()) notifyChar->writeValue(kick, 2, false);
    else notifyChar->writeValue(kick, 2, true);
    delay(120);
    waitAnyNotify(250);
  }

  // AA 연결 요청(0x00/0x19). 로그 문자열은 생략(플래시).
  uint8_t mac[6] = {};
  uint8_t auth[64];
  size_t authLen = djiAuthConnect(auth, sizeof(auth), seq++, 0xC3000001u, mac, 0, 0);
  if (authLen > 0) {
    clearRx();
    if (bleWrite(auth, authLen)) {
      waitAaReply(0x00, 0x19, 800);
      if (lastAaOk && lastAaCmdSet == 0x00 && lastAaCmdId == 0x19) {
        authed = (lastAaRet == 0);
      }
    }
  }
  return true;
}

bool roninBlePair(const char* name, const char* id, char* reason, size_t reasonCap) {
  if (reason == nullptr || reasonCap == 0) return false;
  reason[0] = 0;
  if ((name == nullptr || name[0] == 0) && (id == nullptr || id[0] == 0)) {
    snprintf(reason, reasonCap, "붙일 로닌 이름이 없습니다.");
    return false;
  }
  busy = true;
  clearLink(true);
  pauseProvision();

  char wantName[40] = {};
  char wantId[24] = {};
  if (name != nullptr) strncpy(wantName, name, sizeof(wantName) - 1);
  if (id != nullptr) strncpy(wantId, id, sizeof(wantId) - 1);
  // 이름만 오고 id 가 비면 NVS 저장 MAC 을 씁니다(광고 sleep·스캔0 대비).
  if (!wantId[0] && linkedId[0]) {
    strncpy(wantId, linkedId, sizeof(wantId) - 1);
  }
  if (!wantName[0] && linkedName[0]) {
    strncpy(wantName, linkedName, sizeof(wantName) - 1);
  }

  // MAC 이 있으면 긴 스캔 없이 바로 붙입니다. MAC 없을 때만 스캔.
  if (foundCount == 0 && !wantId[0]) {
    RoninFound scratch[kMaxFound];
    roninBleScan(scratch, kMaxFound, false);
  }

  const RoninFound* hit = nullptr;
  for (size_t i = 0; i < foundCount; i++) {
    if (wantId[0] && strcasecmp(found[i].id, wantId) == 0) {
      hit = &found[i];
      break;
    }
  }
  if (hit == nullptr && wantName[0]) {
    for (size_t i = 0; i < foundCount; i++) {
      if (strcasecmp(found[i].name, wantName) == 0) {
        hit = &found[i];
        break;
      }
    }
  }
  if (hit == nullptr && wantName[0]) {
    char needle[40];
    lowerCopy(needle, sizeof(needle), wantName);
    for (size_t i = 0; i < foundCount; i++) {
      char lower[40];
      lowerCopy(lower, sizeof(lower), found[i].name);
      if (textHas(lower, needle)) {
        hit = &found[i];
        break;
      }
    }
  }

  // 스캔에 없어도 저장·요청 MAC 으로 바로 붙습니다(광고 sleep 대비).
  char connectId[24] = {};
  uint8_t connectType = linkedAddrType;
  char connectName[40] = {};
  if (hit != nullptr) {
    strncpy(connectId, hit->id, sizeof(connectId) - 1);
    connectType = hit->addrType;
    strncpy(connectName, hit->name, sizeof(connectName) - 1);
  } else if (wantId[0]) {
    strncpy(connectId, wantId, sizeof(connectId) - 1);
    strncpy(connectName, wantName[0] ? wantName : wantId, sizeof(connectName) - 1);
    // 저장 MAC 과 같으면 저장 addrType, 아니면 SC 실측 기본(random).
    if (linkedId[0] && strcasecmp(wantId, linkedId) == 0) {
      connectType = linkedAddrType;
    } else {
      connectType = BLE_ADDR_RANDOM;
    }
  } else {
    busy = false;
    resumeProvision();
    snprintf(reason, reasonCap,
             "주변에서 그 로닌 이름을 찾지 못했습니다. adsRaw=%u fff0=%u filterDrop=%u",
             lastScanDiag.adsRaw, lastScanDiag.adsFff0,
             (unsigned)(lastScanDiag.adsLooksDrop + lastScanDiag.adsTargetDrop));
    return false;
  }

  NimBLEAddress address(std::string(connectId), connectType);
  NimBLEClient* next = NimBLEDevice::createClient();
  if (next == nullptr) {
    busy = false;
    resumeProvision();
    snprintf(reason, reasonCap, "블루투스 클라이언트를 만들지 못했습니다.");
    return false;
  }
  next->setConnectTimeout(6);
  // 준 표: conn interval 짧게. 1.25ms 단위 6–12 = 7.5–15ms (Assist급 스트림).
  next->setConnectionParams(6, 12, 0, 400);
  // 짐벌이 느린 interval 을 요청하면 거절하고 다시 짧게.
  class ConnCbs : public NimBLEClientCallbacks {
   public:
    bool onConnParamsUpdateRequest(NimBLEClient* c, const ble_gap_upd_params* params) override {
      if (params == nullptr) return false;
      // 24=30ms 초과면 거절.
      if (params->itvl_min > 24 || params->itvl_max > 32) {
        c->updateConnParams(6, 12, 0, 400);
        return false;
      }
      return true;
    }
  };
  static ConnCbs connCbs;
  next->setClientCallbacks(&connCbs, false);
  boardNetPump();
  if (!next->connect(address)) {
    boardNetPump();
    // 반대 주소 타입으로 한 번 더(스캔 hit 여부와 무관 — addrType 오판·미저장 대비).
    uint8_t altType = (connectType == BLE_ADDR_PUBLIC) ? BLE_ADDR_RANDOM : BLE_ADDR_PUBLIC;
    NimBLEAddress alt(std::string(connectId), altType);
    if (!next->connect(alt)) {
      NimBLEDevice::deleteClient(next);
      busy = false;
      resumeProvision();
      // 원인 힌트: 광고 FFF0/이름 0 + GATT 실패 → 다른 중앙(맥북·아이패드·폰·DJI앱) 선점
      // 또는 짐벌 슬립/비페어. C3 는 상대 선점을 끊을 수 없음.
      if (lastScanDiag.adsFff0 == 0 && lastScanDiag.adsMatched == 0) {
        // reasonCap≈180: 원인 한 줄(스캔0+GATT=선점·비광고 힌트).
        snprintf(reason, reasonCap,
                 "GATT실패 id=%s t=%u/%u fff0=0 raw=%u. "
                 "광고없음/선점(맥북·패드·폰·DJI앱). BT끄고 짐벌페어 재시도.",
                 connectId, (unsigned)connectType, (unsigned)altType,
                 lastScanDiag.adsRaw);
      } else {
        snprintf(reason, reasonCap,
                 "GATT실패 id=%s t=%u/%u raw=%u fff0=%u. 페어화면·타기기선점 확인.",
                 connectId, (unsigned)connectType, (unsigned)altType,
                 lastScanDiag.adsRaw, lastScanDiag.adsFff0);
      }
      return false;
    }
    connectType = altType;
  }
  boardNetPump();
  if (!openServices(next, reason, reasonCap)) {
    next->disconnect();
    NimBLEDevice::deleteClient(next);
    busy = false;
    resumeProvision();
    return false;
  }
  client = next;
  linked = true;
  // 연결 간격 7.5–15ms · latency0 · DLE(준 표 write-no-resp·interval·MTU185+).
  next->updateConnParams(6, 12, 0, 400);
  next->setDataLen(251);
  // 연결 뒤에는 스캔을 멈춰 BLE 라디오를 제어에만 씁니다.
  if (NimBLEDevice::getScan()->isScanning()) {
    NimBLEDevice::getScan()->stop();
  }
  NimBLEDevice::getScan()->clearResults();
  strncpy(linkedName, connectName, sizeof(linkedName) - 1);
  strncpy(linkedId, connectId, sizeof(linkedId) - 1);
  linkedAddrType = connectType;
  store.begin("ronin-c3", false);
  store.putString("gimbalName", linkedName);
  store.putString("gimbalId", linkedId);
  store.putUChar("gimbalAddrType", linkedAddrType);
  store.end();
  busy = false;
  // 연결 직후 자동 준비: follow + 목표/대기열 리셋(절대 0° 없음).
  char prep[160];
  if (roninBlePrepare(prep, sizeof(prep))) {
    snprintf(reason, reasonCap, "로닌 %s 에 블루투스로 붙었습니다. %s", linkedName, prep);
  } else {
    snprintf(reason, reasonCap, "로닌 %s 에 블루투스로 붙었습니다. 준비 실패: %s", linkedName, prep);
  }
  Serial.println(reason);
  return true;
}

bool roninBleAutoPair(char* reason, size_t reasonCap) {
  if (reason == nullptr || reasonCap == 0) return false;
  reason[0] = 0;
  if (roninBleLinked()) {
    snprintf(reason, reasonCap, "이미 %s 에 붙어 있습니다.", linkedName);
    return true;
  }
  if (linkedName[0]) {
    return roninBlePair(linkedName, linkedId, reason, reasonCap);
  }
  RoninFound rows[kMaxFound];
  size_t n = roninBleScan(rows, kMaxFound);
  if (n == 0) {
    snprintf(reason, reasonCap, "담당 로닌을 찾지 못했습니다.");
    return false;
  }
  return roninBlePair(rows[0].name, rows[0].id, reason, reasonCap);
}

static void hexShort(char* out, size_t cap, const uint8_t* data, size_t len) {
  if (out == nullptr || cap < 3) return;
  size_t n = len;
  if (n > 12) n = 12;
  size_t at = 0;
  for (size_t i = 0; i < n && at + 3 < cap; i++) {
    at += (size_t)snprintf(out + at, cap - at, "%02x", data[i]);
  }
  if (len > n && at + 2 < cap) snprintf(out + at, cap - at, "..");
}

bool roninBleMove(float panDeg, float pitchDeg, bool home, char* reason, size_t reasonCap, float rollDeg) {
  if (reason == nullptr || reasonCap == 0) return false;
  reason[0] = 0;
  if (!roninBleLinked()) {
    // 붙어 있을 때는 절대 재연결하지 않음(연속 제어 지연 방지). 끊긴 뒤에만 저장 이름으로 한 번 붙입니다.
    if (linkedName[0]) {
      char pairReason[160];
      if (!roninBlePair(linkedName, linkedId, pairReason, sizeof(pairReason))) {
        snprintf(reason, reasonCap, "%s", pairReason);
        return false;
      }
    } else {
      snprintf(reason, reasonCap, "붙은 로닌이 없습니다. 앱에서 이름을 골라 붙이세요.");
      return false;
    }
  }
  if (home) {
    panDeg = 0;
    pitchDeg = 0;
    rollDeg = 0;
  }
  // TF124: tip에서 SC 요 반대 → RMSID 롤 부호 반전을 제거(한 번 더 맞춤).
  const float reportRoll = rollDeg;

  char path[48] = {};
  char txHex[40] = {};
  bool moved = false;
  const bool yawOnly = (reportRoll != 0 && panDeg == 0 && pitchDeg == 0);
  // 목표 체감 <0.5s: 이미 검증된 DUML 경로는 짧게, 처음만 조금 더 기다립니다.
  const uint32_t notifyMs = dumlPathOk ? 180 : 300;
  // 절대각 이동: 너무 짧으면(0.3s) 웹캠에서 안 보임. 0.9~1.2s 로 눈확인.
  const float durationSec = home ? 0.9f : 1.2f;

  // follow 미설정일 때만. 이동마다 재전송하지 않음.
  if (!followModeSet) ensureFollow(true);
  cmdPan = panDeg;
  cmdPitch = pitchDeg;
  cmdRoll = reportRoll;

  // 1) home → Ronin 앱 recenter(0x4C FE 01). 그 외 절대각 0x14. No ACK·눈확인.
  {
    uint8_t frame[48];
    size_t len = 0;
    if (home) {
      len = dumlRecenter(frame, sizeof(frame), dumlSeq++);
    } else {
      len = dumlAbsAngle(frame, sizeof(frame), dumlSeq++, panDeg, pitchDeg, durationSec, rollDeg, 0x40);
    }
    clearRx();
    hexShort(txHex, sizeof(txHex), frame, len);
    if (len > 0 && bleWrite(frame, len)) {
      lastBleSendMs = millis();
      // 짧게 기다려 푸시(0x05 등)만 수집. 응답 매칭으로 「된다」치지 않음.
      waitAnyNotify(80);
      moved = true;  // write 성공. 실제 동작은 웹캠 눈확인.
      dumlPathOk = true;
      snprintf(path, sizeof(path), home ? "DUML-recenter wr" : "DUML-abs wr");
    }
  }

  // 2) 폴백: Assist HCI(2026-12-05) rate 경로는 0x0C TX 0건 · 스틱 04/01만.
  //    절대각 write 실패 시에만 짧은 스틱 펄스(긴 rate·한 바퀴 금지).
  if (!moved && !home) {
    uint8_t frame[48];
    // 초단: ≤18°/s · ~200ms hold 2틱 → 각도 수 ° 수준.
    float panSpeed = (panDeg == 0 ? 0.0f : (panDeg >= 0 ? 14.0f : -14.0f));
    float pitchSpeed = (pitchDeg == 0 ? 0.0f : (pitchDeg >= 0 ? 12.0f : -12.0f));
    float rollSpeed = (rollDeg == 0 ? 0.0f : (rollDeg >= 0 ? 10.0f : -10.0f));
    bool any = false;
    for (int i = 0; i < 2; i++) {
      size_t len = dumlRoninStick(frame, sizeof(frame), dumlSeq++, panSpeed, pitchSpeed, rollSpeed);
      if (len > 0 && bleWrite(frame, len)) {
        lastBleSendMs = millis();
        any = true;
        hexShort(txHex, sizeof(txHex), frame, len);
      }
      delay(200);
    }
    size_t stopLen = dumlRoninStick(frame, sizeof(frame), dumlSeq++, 0, 0, 0);
    if (stopLen > 0) bleWrite(frame, stopLen);
    if (any) {
      moved = true;
      dumlPathOk = true;
      snprintf(path, sizeof(path), "DUML-stick wr");
    }
  }

  // AA 이동 폴백 제거(플래시·지연). DUML 만.

  if (moved) {
    lastBleSendMs = millis();
    if (yawOnly) {
      snprintf(reason, reasonCap, "%s yaw %d %s %s — 눈확인",
               linkedName, (int)lroundf(reportRoll), path, writeUuid[0] ? writeUuid : "?");
    } else {
      snprintf(reason, reasonCap, "%s p%d t%d r%d %s %s — 눈확인",
               linkedName, (int)lroundf(panDeg), (int)lroundf(pitchDeg), (int)lroundf(reportRoll),
               path, writeUuid[0] ? writeUuid : "?");
    }
    return true;
  }

  snprintf(reason, reasonCap, "%s no gimbal reply (%s tx %s duml=%u)",
           linkedName, writeUuid[0] ? writeUuid : "?", txHex[0] ? txHex : "-",
           (unsigned)lastDumlSeen);
  return false;
}

bool roninBleZoom(int16_t speed, char* reason, size_t reasonCap) {
  if (reason == nullptr || reasonCap == 0) return false;
  reason[0] = 0;
#if defined(BOARD_SLOT_RMSID)
  (void)speed;
  snprintf(reason, reasonCap,
           "SC 줌은 아직 없습니다. UI·프로토콜 자리만 두었고, 지금은 RS2 줌만 씁니다.");
  return false;
#else
  if (!roninBleLinked()) {
    snprintf(reason, reasonCap, "붙은 로닌이 없습니다. 앱에서 이름을 골라 붙이세요.");
    return false;
  }
  // 이름에 SC 만 있으면 RS2 줌 경로를 쓰지 않습니다.
  {
    char lower[40];
    lowerCopy(lower, sizeof(lower), linkedName);
    if (nameMatchesSc(lower) && !nameMatchesRs2(lower)) {
      snprintf(reason, reasonCap,
               "SC 줌은 아직 없습니다. UI·프로토콜 자리만 두었고, 지금은 RS2 줌만 씁니다.");
      return false;
    }
  }

  if (speed < -2048) speed = -2048;
  if (speed > 2048) speed = 2048;

  // Assist HCI: 04/2f → 0xDF 절대 pos. dial 0x0E/0x0A 응답 대기 없음(캡처에 없음).
  if (speed != 0) {
    int16_t step = speed;
    if (step > kZoomStepCap) step = kZoomStepCap;
    if (step < -kZoomStepCap) step = -kZoomStepCap;
    int32_t next = (int32_t)assistZoomPos + (int32_t)step;
    if (next < 20) next = 20;
    if (next > 4100) next = 4100;
    assistZoomPos = (uint16_t)next;
  }
  uint8_t frame[48];
  size_t len = dumlAssistZoomPos(frame, sizeof(frame), dumlSeq++, assistZoomPos);
  char txHex[40] = {};
  hexShort(txHex, sizeof(txHex), frame, len);
  if (len == 0 || !bleWrite(frame, len)) {
    snprintf(reason, reasonCap, "%s zoom write 실패 spd=%d tx %s", linkedName, (int)speed,
             txHex[0] ? txHex : "-");
    return false;
  }
  lastBleSendMs = millis();
  snprintf(reason, reasonCap, "%s zoom Assist-04/2f pos=%u spd=%d — 눈확인", linkedName,
           (unsigned)assistZoomPos, (int)speed);
  return true;
#endif
}

bool roninBleProbePayload(int axisSlot, float deg, int rawByte, int rawValue, char* reason, size_t reasonCap) {
  if (reason == nullptr || reasonCap == 0) return false;
  reason[0] = 0;
  if (!roninBleLinked()) {
    snprintf(reason, reasonCap, "붙은 로닌이 없습니다. 프로브 전에 페어하세요.");
    return false;
  }
  if (!followModeSet) ensureFollow(true);

  uint8_t payload[8] = {};
  char label[48] = {};
  if (rawByte >= 0 && rawByte <= 7) {
    payload[(size_t)rawByte] = (uint8_t)(rawValue & 0xFF);
    payload[6] = 0x07;
    payload[7] = 12;
    snprintf(label, sizeof(label), "rawByte[%d]=%d", rawByte, rawValue & 0xFF);
  } else if (axisSlot >= 0 && axisSlot <= 2) {
    // DUML 칸: 0=pitch(틸트), 1=roll(요), 2=yaw(팬). 앱 axis 0=팬→칸2, 1=요→칸1, 2=틸트→칸0.
    int16_t v = (int16_t)lroundf(deg * 10.0f);
#if defined(BOARD_SLOT_RMSID)
    if (axisSlot == 1) v = (int16_t)(-v);
#endif
    size_t slot = (axisSlot == 0) ? 2 : (axisSlot == 2) ? 0 : 1;
    size_t lo = slot * 2;
    payload[lo] = (uint8_t)(v & 0xFF);
    payload[lo + 1] = (uint8_t)(v >> 8);
    payload[6] = (uint8_t)(1u << slot);  // bit0 pitch, bit1 roll, bit2 yaw
    payload[7] = 12;
    const char* axisName = axisSlot == 0 ? "pan→yaw" : (axisSlot == 1 ? "yaw→roll" : "tilt→pitch");
    snprintf(label, sizeof(label), "axis %s=%d°", axisName, (int)lroundf(deg));
  } else {
    snprintf(reason, reasonCap, "probe 는 axis(0~2) 또는 rawByte(0~7) 가 필요합니다.");
    return false;
  }

  uint8_t frame[48];
  // 0x14 는 ACK 없음(해부). write 성공만 보고, 움직임은 눈확인.
  size_t len = dumlBuild(frame, sizeof(frame), 0x0402, dumlSeq++, 0x40, 0x04, 0x14, payload, sizeof(payload));
  char txHex[40] = {};
  hexShort(txHex, sizeof(txHex), frame, len);
  clearRx();
  if (len == 0 || !bleWrite(frame, len)) {
    snprintf(reason, reasonCap, "프로브 write 실패(%s).", label);
    return false;
  }
  lastBleSendMs = millis();
  waitAnyNotify(80);
  dumlPathOk = true;
  snprintf(reason, reasonCap,
           "프로브 %s write(특성 %s tx %s last=%u/%u). 축이 도는지 눈확인(ack≠동작).",
           label, writeUuid[0] ? writeUuid : "?", txHex[0] ? txHex : "-",
           (unsigned)lastDumlCmdSet, (unsigned)lastDumlCmdId);
  return true;
}

void roninBleGetConfig(RoninRuntimeCfg* out) {
  if (!out) return;
  out->softPan = cfgSoftPan;
  out->hardPan = cfgHardPan;
  out->softTilt = cfgSoftTilt;
  out->hardTilt = cfgHardTilt;
  out->softRoll = cfgSoftRoll;
  out->hardRoll = cfgHardRoll;
  out->ratePan = cfgRatePan;
  out->ratePitch = cfgRatePitch;
  out->rateRoll = cfgRateRoll;
  out->holdGapMs = cfgHoldGapMs;
}

void roninBleFillConfig(JsonDocument& doc) {
  RoninRuntimeCfg cur{};
  roninBleGetConfig(&cur);
  doc["softPan"] = (int)cur.softPan;  // decideg
  doc["hardPan"] = (int)cur.hardPan;
  doc["softTilt"] = (int)cur.softTilt;
  doc["hardTilt"] = (int)cur.hardTilt;
  doc["softRoll"] = (int)cur.softRoll;
  doc["hardRoll"] = (int)cur.hardRoll;
  doc["ratePan"] = cur.ratePan;
  doc["ratePitch"] = cur.ratePitch;
  doc["rateRoll"] = cur.rateRoll;
  doc["holdGapMs"] = (int)cur.holdGapMs;
  // 앱 슬라이더 상한=기존 하드캡(올리지 못함)
  doc["maxSoftPan"] = (int)kMaxSoftPan;
  doc["maxHardPan"] = (int)kMaxHardPan;
  doc["maxSoftTilt"] = (int)kMaxSoftTilt;
  doc["maxHardTilt"] = (int)kMaxHardTilt;
  doc["maxSoftRoll"] = (int)kMaxSoftRoll;
  doc["maxHardRoll"] = (int)kMaxHardRoll;
  doc["maxRatePan"] = kMaxRatePan;
  doc["maxRatePitch"] = kMaxRatePitch;
  doc["maxRateRoll"] = kMaxRateRoll;
  doc["minHoldGapMs"] = (int)kMinHoldGapMs;
  doc["maxHoldGapMs"] = (int)kMaxHoldGapMs;
  doc["unit"] = "decideg_and_dps";
}

static bool applyRuntimeCfgValues(bool persist, char* reason, size_t reasonCap) {
  normalizeRuntimeCfg();
  if (softLimOk || absHomeLocked) applySoftWindowFromHome();
  if (persist) persistRuntimeCfg();
  if (reason && reasonCap) {
    snprintf(reason, reasonCap,
             "한계 softP±%.0f°/hard±%.0f° T±%.0f/%.0f R±%.0f/%.0f ·캡 %.0f/%.0f/%.0f ·주기%ums%s",
             cfgSoftPan / 10.0f, cfgHardPan / 10.0f, cfgSoftTilt / 10.0f, cfgHardTilt / 10.0f,
             cfgSoftRoll / 10.0f, cfgHardRoll / 10.0f, cfgRatePan, cfgRatePitch, cfgRateRoll,
             (unsigned)cfgHoldGapMs, persist ? " ·NVS저장" : " ·임시");
  }
  return true;
}

bool roninBleApplyConfigRaw(const RoninRuntimeCfg& in, bool persist, char* reason, size_t reasonCap) {
  cfgSoftPan = in.softPan;
  cfgHardPan = in.hardPan;
  cfgSoftTilt = in.softTilt;
  cfgHardTilt = in.hardTilt;
  cfgSoftRoll = in.softRoll;
  cfgHardRoll = in.hardRoll;
  cfgRatePan = in.ratePan;
  cfgRatePitch = in.ratePitch;
  cfgRateRoll = in.rateRoll;
  cfgHoldGapMs = in.holdGapMs;
  return applyRuntimeCfgValues(persist, reason, reasonCap);
}

bool roninBleApplyConfig(const JsonDocument& doc, bool persist, char* reason, size_t reasonCap) {
  // 부분 갱신: 키 있으면 반영. soft/hard 는 도(°) 또는 decideg(≥50) 모두 허용.
  auto readSpan = [](JsonVariantConst v, int16_t cur) -> int16_t {
    if (v.isNull()) return cur;
    float f = v.as<float>();
    if (f <= 0) return cur;
    // 50 미만이면 도로 보고 decideg 변환. 50 이상이면 decideg로 봄.
    if (f < 50.0f) return (int16_t)lroundf(f * 10.0f);
    return (int16_t)lroundf(f);
  };
  if (!doc["softPan"].isNull()) cfgSoftPan = readSpan(doc["softPan"], cfgSoftPan);
  if (!doc["hardPan"].isNull()) cfgHardPan = readSpan(doc["hardPan"], cfgHardPan);
  if (!doc["softTilt"].isNull()) cfgSoftTilt = readSpan(doc["softTilt"], cfgSoftTilt);
  if (!doc["hardTilt"].isNull()) cfgHardTilt = readSpan(doc["hardTilt"], cfgHardTilt);
  if (!doc["softRoll"].isNull()) cfgSoftRoll = readSpan(doc["softRoll"], cfgSoftRoll);
  if (!doc["hardRoll"].isNull()) cfgHardRoll = readSpan(doc["hardRoll"], cfgHardRoll);
  if (!doc["ratePan"].isNull()) cfgRatePan = doc["ratePan"].as<float>();
  if (!doc["ratePitch"].isNull()) cfgRatePitch = doc["ratePitch"].as<float>();
  if (!doc["rateRoll"].isNull()) cfgRateRoll = doc["rateRoll"].as<float>();
  if (!doc["holdGapMs"].isNull()) cfgHoldGapMs = (uint16_t)doc["holdGapMs"].as<int>();
  // softPanDeg 등 별칭
  if (!doc["softPanDeg"].isNull()) cfgSoftPan = (int16_t)lroundf(doc["softPanDeg"].as<float>() * 10.0f);
  if (!doc["hardPanDeg"].isNull()) cfgHardPan = (int16_t)lroundf(doc["hardPanDeg"].as<float>() * 10.0f);
  if (!doc["softTiltDeg"].isNull()) cfgSoftTilt = (int16_t)lroundf(doc["softTiltDeg"].as<float>() * 10.0f);
  if (!doc["hardTiltDeg"].isNull()) cfgHardTilt = (int16_t)lroundf(doc["hardTiltDeg"].as<float>() * 10.0f);
  if (!doc["softRollDeg"].isNull()) cfgSoftRoll = (int16_t)lroundf(doc["softRollDeg"].as<float>() * 10.0f);
  if (!doc["hardRollDeg"].isNull()) cfgHardRoll = (int16_t)lroundf(doc["hardRollDeg"].as<float>() * 10.0f);
  return applyRuntimeCfgValues(persist, reason, reasonCap);
}

bool roninBleTestShort(int axis, int dir, float degCap, char* reason, size_t reasonCap) {
  if (reason && reasonCap) reason[0] = 0;
  if (!roninBleLinked()) {
    if (reason && reasonCap) snprintf(reason, reasonCap, "붙은 로닌이 없습니다. 초단 전에 페어하세요.");
    return false;
  }
#if defined(BOARD_SLOT_RMSID)
  // SC Force: rate 초단이 스틱 배율로 과회전(실측 ~15×). 긴 rate 금지 — 초단 비활성.
  if (reason && reasonCap) {
    snprintf(reason, reasonCap, "SC Force는 rate 초단 비활성(과회전). 한계·속도 슬라이더만 쓰세요.");
  }
  return false;
#endif
  if (dir == 0) dir = 1;
  if (dir > 0) dir = 1;
  else dir = -1;
  if (degCap <= 0) degCap = 4.0f;
  if (degCap > 5.0f) degCap = 5.0f;  // 긴 rate·과회전 금지(준: 긴 rate 금지)
  float dps = 0;
  if (axis == 0) dps = cfgRatePan * 0.35f;
  else if (axis == 1) dps = cfgRatePitch * 0.35f;
  else if (axis == 2) dps = cfgRateRoll * 0.35f;
  else {
    if (reason && reasonCap) snprintf(reason, reasonCap, "axis 0=팬 1=틸트 2=요");
    return false;
  }
  if (dps < 3.0f) dps = 3.0f;
  if (dps > 6.0f) dps = 6.0f;  // 초단 속도 천장
  uint32_t ms = (uint32_t)lroundf((degCap / dps) * 1000.0f);
  if (ms < 80) ms = 80;
  if (ms > 220) ms = 220;  // 긴 hold 금지
  // 이전 hold 잔여 제거 후 초단만.
  char stopWhy[96];
  roninBleStop(stopWhy, sizeof(stopWhy));
  shortTestPan = shortTestPitch = shortTestRoll = 0;
  if (axis == 0) shortTestPan = dps * (float)dir;
  else if (axis == 1) shortTestPitch = dps * (float)dir;
  else shortTestRoll = dps * (float)dir;
  shortTestUntilMs = millis() + ms;
  roninBleOfferRate(shortTestPan, shortTestPitch, shortTestRoll);
  if (reason && reasonCap) {
    const char* name = axis == 0 ? "팬" : (axis == 1 ? "틸트" : "요");
    snprintf(reason, reasonCap, "초단 %s %s ~%.0f° %ums(캡%.0f°/s). 눈확인·긴rate금지.",
             name, dir > 0 ? "+" : "-", degCap, (unsigned)ms, dps);
  }
  return true;
}
