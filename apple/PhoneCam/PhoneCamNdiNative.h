#pragma once

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// NDI SDK C 래퍼. 제어 TCP·BLE Write와 스레드/소켓 공유 금지.
/// soft/hard 각도·「된다」 판정과 무관.

bool PhoneCamNdi_initialize(void);
void PhoneCamNdi_shutdown(void);
bool PhoneCamNdi_isAvailable(void);

typedef struct PhoneCamNdiSendOpaque *PhoneCamNdiSendRef;
PhoneCamNdiSendRef PhoneCamNdi_sendCreate(const char *ndiNameUTF8);
void PhoneCamNdi_sendDestroy(PhoneCamNdiSendRef send);
/// BGRA 한 프레임 송출. stride=줄 바이트. fpsN/fpsD 예: 30/1.
void PhoneCamNdi_sendBGRA(
    PhoneCamNdiSendRef send,
    const uint8_t *bgra,
    int width,
    int height,
    int strideBytes,
    int fpsN,
    int fpsD
);

typedef struct PhoneCamNdiRecvOpaque *PhoneCamNdiRecvRef;
/// previewLow=true면 대역 lowest(구도 미리보기). false=highest(고화질 수신).
PhoneCamNdiRecvRef PhoneCamNdi_recvCreate(const char *recvNameUTF8, bool previewLow);
void PhoneCamNdi_recvDestroy(PhoneCamNdiRecvRef recv);
/// 이름에 부분문자열이 들어간 NDI 소스를 찾아 연결. 찾으면 true.
bool PhoneCamNdi_recvConnectByNameContains(PhoneCamNdiRecvRef recv, const char *nameContainsUTF8, int waitMs);
/// BGRA 프레임 복사본. 성공 시 *outData는 malloc, 호출측 free.
bool PhoneCamNdi_recvCaptureBGRA(
    PhoneCamNdiRecvRef recv,
    uint8_t **outData,
    int *outWidth,
    int *outHeight,
    int *outStride,
    int timeoutMs
);

/// NDI Find로 현재 소스 스냅샷. outNames/outUrls는 maxCount칸, 각 칸은 nameCap 바이트.
/// 반환=채운 개수. waitMs 동안 대기 후 목록.
int PhoneCamNdi_findListSources(
    char *outNames,
    char *outUrls,
    int maxCount,
    int nameCap,
    int waitMs
);

#ifdef __cplusplus
}
#endif
