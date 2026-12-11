#import "PhoneCamNdiNative.h"

#if defined(RONIN_HAS_NDI_SDK) && RONIN_HAS_NDI_SDK
#ifndef PROCESSINGNDILIB_STATIC
#define PROCESSINGNDILIB_STATIC 1
#endif
#include "Processing.NDI.Lib.h"
#endif

#include <cstdlib>
#include <cstring>
#include <cstdio>
#include <string>

#if defined(RONIN_HAS_NDI_SDK) && RONIN_HAS_NDI_SDK

struct PhoneCamNdiSendOpaque {
    NDIlib_send_instance_t send = nullptr;
    std::string nameOwned;
};

struct PhoneCamNdiRecvOpaque {
    NDIlib_recv_instance_t recv = nullptr;
    NDIlib_find_instance_t find = nullptr;
    std::string recvNameOwned;
};

static bool g_ndiReady = false;
/// Control 목록용 Find — 매번 create/destroy 하면 recv Find와 싸우며 0건이 됨.
static NDIlib_find_instance_t g_listFind = nullptr;

bool PhoneCamNdi_isAvailable(void) {
    return PhoneCamNdi_initialize();
}

bool PhoneCamNdi_initialize(void) {
    if (g_ndiReady) {
        return true;
    }
    if (!NDIlib_initialize()) {
        return false;
    }
    g_ndiReady = true;
    return true;
}

void PhoneCamNdi_shutdown(void) {
    if (!g_ndiReady) {
        return;
    }
    if (g_listFind != nullptr) {
        NDIlib_find_destroy(g_listFind);
        g_listFind = nullptr;
    }
    NDIlib_destroy();
    g_ndiReady = false;
}

PhoneCamNdiSendRef PhoneCamNdi_sendCreate(const char *ndiNameUTF8) {
    if (!PhoneCamNdi_initialize() || ndiNameUTF8 == nullptr) {
        return nullptr;
    }
    auto *box = new PhoneCamNdiSendOpaque();
    box->nameOwned = ndiNameUTF8;
    NDIlib_send_create_t desc;
    std::memset(&desc, 0, sizeof(desc));
    desc.p_ndi_name = box->nameOwned.c_str();
    desc.p_groups = nullptr;
    // Android와 같게 false: 카메라 콜백 리듬 그대로 송출. true면 SDK가 프레임 박자를 맞추느라
    // 송출 호출이 묶여 가로↔세로 전환이 Control에 늦게 보임.
    desc.clock_video = false;
    desc.clock_audio = false;
    NDIlib_send_instance_t send = NDIlib_send_create(&desc);
    if (send == nullptr) {
        delete box;
        return nullptr;
    }
    box->send = send;
    return box;
}

void PhoneCamNdi_sendDestroy(PhoneCamNdiSendRef send) {
    if (send == nullptr) {
        return;
    }
    if (send->send != nullptr) {
        NDIlib_send_send_video_async_v2(send->send, nullptr);
        NDIlib_send_destroy(send->send);
        send->send = nullptr;
    }
    delete send;
}

void PhoneCamNdi_sendBGRA(
    PhoneCamNdiSendRef send,
    const uint8_t *bgra,
    int width,
    int height,
    int strideBytes,
    int fpsN,
    int fpsD
) {
    if (send == nullptr || send->send == nullptr || bgra == nullptr || width <= 0 || height <= 0) {
        return;
    }
    NDIlib_video_frame_v2_t frame;
    std::memset(&frame, 0, sizeof(frame));
    frame.xres = width;
    frame.yres = height;
    // AVCapture BGRA → NDI BGRX(알파 무시). 수신기 호환↑.
    frame.FourCC = NDIlib_FourCC_video_type_BGRX;
    frame.frame_rate_N = fpsN > 0 ? fpsN : 30;
    frame.frame_rate_D = fpsD > 0 ? fpsD : 1;
    frame.picture_aspect_ratio = (height > 0) ? ((float)width / (float)height) : 0.0f;
    frame.frame_format_type = NDIlib_frame_format_type_progressive;
    frame.timecode = NDIlib_send_timecode_synthesize;
    frame.p_data = const_cast<uint8_t *>(bgra);
    frame.line_stride_in_bytes = strideBytes > 0 ? strideBytes : (width * 4);
    frame.p_metadata = nullptr;
    NDIlib_send_send_video_v2(send->send, &frame);
}

PhoneCamNdiRecvRef PhoneCamNdi_recvCreate(const char *recvNameUTF8, bool previewLow) {
    if (!PhoneCamNdi_initialize()) {
        return nullptr;
    }
    auto *box = new PhoneCamNdiRecvOpaque();
    if (recvNameUTF8 != nullptr) {
        box->recvNameOwned = recvNameUTF8;
    }
    NDIlib_recv_create_v3_t desc;
    std::memset(&desc, 0, sizeof(desc));
    desc.source_to_connect_to.p_ndi_name = nullptr;
    desc.source_to_connect_to.p_url_address = nullptr;
    desc.color_format = NDIlib_recv_color_format_BGRX_BGRA;
    // Control 구도 미리보기=lowest. Camera 송출(send)과 무관.
    desc.bandwidth = previewLow ? NDIlib_recv_bandwidth_lowest : NDIlib_recv_bandwidth_highest;
    desc.allow_video_fields = false;
    desc.p_ndi_recv_name = box->recvNameOwned.empty() ? nullptr : box->recvNameOwned.c_str();
    NDIlib_recv_instance_t recv = NDIlib_recv_create_v3(&desc);
    if (recv == nullptr) {
        delete box;
        return nullptr;
    }
    NDIlib_find_create_t findDesc;
    std::memset(&findDesc, 0, sizeof(findDesc));
    findDesc.show_local_sources = true;
    findDesc.p_groups = nullptr;
    findDesc.p_extra_ips = nullptr;
    NDIlib_find_instance_t find = NDIlib_find_create_v2(&findDesc);
    box->recv = recv;
    box->find = find;
    return box;
}

void PhoneCamNdi_recvDestroy(PhoneCamNdiRecvRef recv) {
    if (recv == nullptr) {
        return;
    }
    if (recv->recv != nullptr) {
        NDIlib_recv_destroy(recv->recv);
        recv->recv = nullptr;
    }
    if (recv->find != nullptr) {
        NDIlib_find_destroy(recv->find);
        recv->find = nullptr;
    }
    delete recv;
}

bool PhoneCamNdi_recvConnectByNameContains(PhoneCamNdiRecvRef recv, const char *nameContainsUTF8, int waitMs) {
    if (recv == nullptr || recv->recv == nullptr || recv->find == nullptr || nameContainsUTF8 == nullptr) {
        return false;
    }
    const std::string needle(nameContainsUTF8);
    const int budget = waitMs > 0 ? waitMs : 2000;
    const int step = 250;
    int spent = 0;
    while (spent <= budget) {
        NDIlib_find_wait_for_sources(recv->find, (uint32_t)step);
        spent += step;
        uint32_t count = 0;
        const NDIlib_source_t *sources = NDIlib_find_get_current_sources(recv->find, &count);
        if (sources == nullptr || count == 0) {
            continue;
        }
        for (uint32_t i = 0; i < count; i++) {
            const char *name = sources[i].p_ndi_name;
            if (name == nullptr) {
                continue;
            }
            if (std::strstr(name, needle.c_str()) != nullptr) {
                NDIlib_recv_connect(recv->recv, &sources[i]);
                return true;
            }
        }
    }
    return false;
}

bool PhoneCamNdi_recvCaptureBGRA(
    PhoneCamNdiRecvRef recv,
    uint8_t **outData,
    int *outWidth,
    int *outHeight,
    int *outStride,
    int timeoutMs
) {
    if (outData != nullptr) {
        *outData = nullptr;
    }
    if (recv == nullptr || recv->recv == nullptr || outData == nullptr || outWidth == nullptr || outHeight == nullptr || outStride == nullptr) {
        return false;
    }
    NDIlib_video_frame_v2_t frame;
    std::memset(&frame, 0, sizeof(frame));
    const NDIlib_frame_type_e kind = NDIlib_recv_capture_v2(
        recv->recv,
        &frame,
        nullptr,
        nullptr,
        (uint32_t)(timeoutMs > 0 ? timeoutMs : 40)
    );
    if (kind != NDIlib_frame_type_video || frame.p_data == nullptr || frame.xres <= 0 || frame.yres <= 0) {
        if (kind == NDIlib_frame_type_video) {
            NDIlib_recv_free_video_v2(recv->recv, &frame);
        }
        return false;
    }
    const int stride = frame.line_stride_in_bytes > 0 ? frame.line_stride_in_bytes : (frame.xres * 4);
    const size_t bytes = (size_t)stride * (size_t)frame.yres;
    uint8_t *copy = (uint8_t *)std::malloc(bytes);
    if (copy == nullptr) {
        NDIlib_recv_free_video_v2(recv->recv, &frame);
        return false;
    }
    std::memcpy(copy, frame.p_data, bytes);
    *outData = copy;
    *outWidth = frame.xres;
    *outHeight = frame.yres;
    *outStride = stride;
    NDIlib_recv_free_video_v2(recv->recv, &frame);
    return true;
}

int PhoneCamNdi_findListSources(
    char *outNames,
    char *outUrls,
    int maxCount,
    int nameCap,
    int waitMs
) {
    if (outNames == nullptr || outUrls == nullptr || maxCount <= 0 || nameCap < 8) {
        return 0;
    }
    if (!PhoneCamNdi_initialize()) {
        return 0;
    }
    if (g_listFind == nullptr) {
        NDIlib_find_create_t findDesc;
        std::memset(&findDesc, 0, sizeof(findDesc));
        findDesc.show_local_sources = true;
        findDesc.p_groups = nullptr;
        findDesc.p_extra_ips = nullptr;
        g_listFind = NDIlib_find_create_v2(&findDesc);
        if (g_listFind == nullptr) {
            return 0;
        }
    }
    const int budget = waitMs > 0 ? waitMs : 1500;
    NDIlib_find_wait_for_sources(g_listFind, (uint32_t)budget);
    uint32_t count = 0;
    const NDIlib_source_t *sources = NDIlib_find_get_current_sources(g_listFind, &count);
    int filled = 0;
    if (sources != nullptr) {
        for (uint32_t i = 0; i < count && filled < maxCount; i++) {
            const char *n = sources[i].p_ndi_name ? sources[i].p_ndi_name : "";
            const char *u = sources[i].p_url_address ? sources[i].p_url_address : "";
            char *nameSlot = outNames + (filled * nameCap);
            char *urlSlot = outUrls + (filled * nameCap);
            std::snprintf(nameSlot, (size_t)nameCap, "%s", n);
            std::snprintf(urlSlot, (size_t)nameCap, "%s", u);
            filled += 1;
        }
    }
    return filled;
}

#else // SDK 없음

bool PhoneCamNdi_isAvailable(void) { return false; }
bool PhoneCamNdi_initialize(void) { return false; }
void PhoneCamNdi_shutdown(void) {}
PhoneCamNdiSendRef PhoneCamNdi_sendCreate(const char *) { return nullptr; }
void PhoneCamNdi_sendDestroy(PhoneCamNdiSendRef) {}
void PhoneCamNdi_sendBGRA(PhoneCamNdiSendRef, const uint8_t *, int, int, int, int, int) {}
PhoneCamNdiRecvRef PhoneCamNdi_recvCreate(const char *, bool) { return nullptr; }
void PhoneCamNdi_recvDestroy(PhoneCamNdiRecvRef) {}
bool PhoneCamNdi_recvConnectByNameContains(PhoneCamNdiRecvRef, const char *, int) { return false; }
bool PhoneCamNdi_recvCaptureBGRA(PhoneCamNdiRecvRef, uint8_t **, int *, int *, int *, int) { return false; }
int PhoneCamNdi_findListSources(char *, char *, int, int, int) { return 0; }

#endif
