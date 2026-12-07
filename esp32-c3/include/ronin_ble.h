#pragma once
#include <Arduino.h>
#include <ArduinoJson.h>
#include <NimBLEDevice.h>

// 로닌 짐벌을 C3 블루투스로 붙입니다. CAN 배선이 아닙니다.

struct RoninFound {
  char id[24];
  char name[40];
  uint8_t addrType;
};

/// 스캔 직후 「라디오 광고 0」 vs 「필터에 걸러짐」 구분용.
struct RoninScanDiag {
  uint16_t adsRaw;        // NimBLE 이 받은 광고 수(이름 무관)
  uint16_t adsFff0;       // 서비스 FFF0 광고
  uint16_t adsDjiMfg;     // 제조사 0x08AA
  uint16_t adsOurBoard;   // C3OLED-RS2 / C3-SC 등 우리 보드
  uint16_t adsLooksDrop;  // looksLikeRonin 탈락
  uint16_t adsTargetDrop; // RS2/SC 슬롯 필터 탈락
  uint16_t adsMatched;    // 후보로 남긴 수
};

enum class RoninTarget : uint8_t { Any = 0, Rs2Only = 1, ScOnly = 2 };

void roninBleBegin();
void roninBleSetTarget(RoninTarget target);
RoninTarget roninBleTarget();
void roninBleLoop();
void roninBleDrop();
bool roninBleBusy();
bool roninBleLinked();
const char* roninBleName();
const char* roninBleSavedId();
uint8_t roninBleSavedAddrType();
RoninScanDiag roninBleLastScanDiag();
/// 연결 직후·유휴 복귀: follow 만 넣고 목표각·대기열을 리셋합니다. 절대 0°(제자리)는 보내지 않습니다.
bool roninBlePrepare(char* reason, size_t reasonCap);
/// prepare 와 동일(호환). 예전 wake 의 절대 0° 끼움은 제거했습니다.
bool roninBleWake(char* reason, size_t reasonCap);
/// SC 시선고정: 현재 yaw를 절대 홈으로 강제 고정(끝단 prepare 재잠금과 별개).
bool roninBleLockHome(char* reason, size_t reasonCap);
/// 대기 이동·줌을 비우고 속도 0 을 보냅니다.
bool roninBleStop(char* reason, size_t reasonCap);
/// hello·진단용: paired/follow/cmd/offer/bleAge 등.
void roninBleFillStatus(JsonDocument& doc);
size_t roninBleScan(RoninFound* out, size_t cap, bool manageBusy = true);
bool roninBlePair(const char* name, const char* id, char* reason, size_t reasonCap);
bool roninBleAutoPair(char* reason, size_t reasonCap);
/// pan=좌우, pitch=틸트, roll=요(롤 모터). 팬≠요.
bool roninBleMove(float panDeg, float pitchDeg, bool home, char* reason, size_t reasonCap, float rollDeg = 0);
/// RS2 줌(다이얼). speed +줌인 / -줌아웃 / 0멈춤. SC는 자리만(지금은 거부).
bool roninBleZoom(int16_t speed, char* reason, size_t reasonCap);
/// 최신 목표만 덮어씀. 루프가 30~50ms 간격으로 한 번에 하나씩 보냄.
void roninBleOfferMove(float panDeg, float pitchDeg, float rollDeg, bool home);
/// 패드 누름 유지: 절대각이 아니라 속도(°/s). 손 떼면 stop.
void roninBleOfferRate(float panDps, float pitchDps, float rollDps);
void roninBleOfferZoom(int16_t speed);
/// 팬·틸트 DUML 페이로드 바이트/축 분리 시험. axisSlot 0=팬 1=롤(요) 2=틸트. rawByte>=0 이면 그 칸(0~7)만 씀.
bool roninBleProbePayload(int axisSlot, float deg, int rawByte, int rawValue, char* reason, size_t reasonCap);
void roninBleFillList(JsonDocument& doc);

/// 런타임 한계·속도(앱 기기세팅). 단위: soft/hard=decideg(홈±), rate=°/s, holdGap=ms.
/// 기존 하드캡 상한을 넘기지 못함(한 바퀴·선꼬임 방지). NVS 유지 가능.
struct RoninRuntimeCfg {
  int16_t softPan;    // decideg
  int16_t hardPan;
  int16_t softTilt;
  int16_t hardTilt;
  int16_t softRoll;
  int16_t hardRoll;
  float ratePan;
  float ratePitch;
  float rateRoll;
  uint16_t holdGapMs;
};

void roninBleFillConfig(JsonDocument& doc);
/// 부분 갱신: doc 에 있는 키만. persist=true 면 NVS 저장. 즉시 소프트 창·캡 반영.
bool roninBleApplyConfig(const JsonDocument& doc, bool persist, char* reason, size_t reasonCap);
/// 바이너리(UDP)용. 값은 이미 클램프 전 원본. persist 플래그.
bool roninBleApplyConfigRaw(const RoninRuntimeCfg& in, bool persist, char* reason, size_t reasonCap);
void roninBleGetConfig(RoninRuntimeCfg* out);
/// 초단 시험: 한 축만 짧게 rate → 자동 stop. degCap≤8, ms≤400. 한바퀴 금지.
bool roninBleTestShort(int axis /*0팬1틸트2요*/, int dir /*±1*/, float degCap, char* reason,
                       size_t reasonCap);
