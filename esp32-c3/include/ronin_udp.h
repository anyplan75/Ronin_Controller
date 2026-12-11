#pragma once
#include <stdint.h>

// App→C3 저지연 제어(A1). rate/zoom/stop/config UDP 바이너리.
// 페어·OTA·prepare·상태·getConfig = 기존 WS:82.
// 포트 8282. 매직 'R''C' ver=1. 최신 패킷만 적용(ack 없음).

static constexpr uint16_t kRoninUdpPort = 8282;

void roninUdpBegin();
void roninUdpLoop();  // loop 에서 호출. 수신분 비움.
uint16_t roninUdpPort();
