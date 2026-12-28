#include <jni.h>
#include <android/log.h>
#include <mutex>
#include <string>
#include <vector>

#include <Processing.NDI.Lib.h>

#include "i420_convert.h"

#define LOG_TAG "PhoneCamNdi"
#define ALOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define ALOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

namespace {
std::mutex g_mu;
bool g_inited = false;
NDIlib_send_instance_t g_send = nullptr;
std::string g_name;
std::vector<uint8_t> g_i420;
i420::Scratch g_scratch;

bool ensure_init_locked() {
    if (g_inited) return true;
    if (!NDIlib_initialize()) {
        ALOGE("NDIlib_initialize failed");
        return false;
    }
    g_inited = true;
    ALOGI("NDIlib initialized · version %s", NDIlib_version());
    return true;
}
} // namespace

extern "C" JNIEXPORT jboolean JNICALL
Java_com_anyplan75_phonecam_NdiNative_nativeAvailable(JNIEnv*, jclass) {
    std::lock_guard<std::mutex> lock(g_mu);
    return ensure_init_locked() ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_anyplan75_phonecam_NdiNative_nativeStart(JNIEnv* env, jclass, jstring jname) {
    std::lock_guard<std::mutex> lock(g_mu);
    if (!ensure_init_locked()) return JNI_FALSE;
    if (g_send) {
        NDIlib_send_destroy(g_send);
        g_send = nullptr;
    }
    const char* name = env->GetStringUTFChars(jname, nullptr);
    g_name = name ? name : "RoninPhoneCam";
    if (name) env->ReleaseStringUTFChars(jname, name);

    NDIlib_send_create_t create{};
    create.p_ndi_name = g_name.c_str();
    create.p_groups = nullptr;
    // clock_video=false: 카메라 콜백 리듬으로 보냄(블로킹으로 프레임 드롭 방지)
    create.clock_video = false;
    create.clock_audio = false;
    g_send = NDIlib_send_create(&create);
    if (!g_send) {
        ALOGE("NDIlib_send_create failed for %s", g_name.c_str());
        return JNI_FALSE;
    }
    const NDIlib_source_t* src = NDIlib_send_get_source_name(g_send);
    ALOGI("NDI sender start name=%s advertised=%s",
          g_name.c_str(),
          (src && src->p_ndi_name) ? src->p_ndi_name : "(null)");
    return JNI_TRUE;
}

extern "C" JNIEXPORT void JNICALL
Java_com_anyplan75_phonecam_NdiNative_nativeStop(JNIEnv*, jclass) {
    std::lock_guard<std::mutex> lock(g_mu);
    if (g_send) {
        NDIlib_send_destroy(g_send);
        g_send = nullptr;
        ALOGI("NDI sender stop");
    }
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_anyplan75_phonecam_NdiNative_nativeSendI420(
    JNIEnv* env,
    jclass,
    jint width,
    jint height,
    jbyteArray jY,
    jint yStride,
    jbyteArray jU,
    jint uStride,
    jbyteArray jV,
    jint vStride,
    jint rotateDeg,
    jint outWidth,
    jint outHeight,
    jint fpsN,
    jint fpsD
) {
    std::lock_guard<std::mutex> lock(g_mu);
    if (!g_send || width <= 0 || height <= 0 || outWidth <= 0 || outHeight <= 0) return JNI_FALSE;

    const size_t need = i420::packedSize(outWidth, outHeight);
    if (g_i420.size() < need) g_i420.resize(need);

    jbyte* yPtr = env->GetByteArrayElements(jY, nullptr);
    jbyte* uPtr = env->GetByteArrayElements(jU, nullptr);
    jbyte* vPtr = env->GetByteArrayElements(jV, nullptr);
    if (!yPtr || !uPtr || !vPtr) {
        if (yPtr) env->ReleaseByteArrayElements(jY, yPtr, JNI_ABORT);
        if (uPtr) env->ReleaseByteArrayElements(jU, uPtr, JNI_ABORT);
        if (vPtr) env->ReleaseByteArrayElements(jV, vPtr, JNI_ABORT);
        return JNI_FALSE;
    }

    const i420::Planes in{
        reinterpret_cast<const uint8_t*>(yPtr),
        reinterpret_cast<const uint8_t*>(uPtr),
        reinterpret_cast<const uint8_t*>(vPtr),
        yStride, uStride, vStride, width, height,
    };
    const bool ok = i420::convert(in, rotateDeg, outWidth, outHeight, g_i420.data(), g_scratch);

    env->ReleaseByteArrayElements(jY, yPtr, JNI_ABORT);
    env->ReleaseByteArrayElements(jU, uPtr, JNI_ABORT);
    env->ReleaseByteArrayElements(jV, vPtr, JNI_ABORT);

    if (!ok) {
        ALOGE("convert failed %dx%d -> %dx%d rot=%d", width, height, outWidth, outHeight, rotateDeg);
        return JNI_FALSE;
    }

    NDIlib_video_frame_v2_t frame{};
    frame.xres = outWidth;
    frame.yres = outHeight;
    frame.FourCC = NDIlib_FourCC_type_I420;
    frame.frame_rate_N = fpsN > 0 ? fpsN : 30000;
    frame.frame_rate_D = fpsD > 0 ? fpsD : 1001;
    frame.picture_aspect_ratio = 0.0f;
    frame.frame_format_type = NDIlib_frame_format_type_progressive;
    frame.timecode = NDIlib_send_timecode_synthesize;
    frame.p_data = g_i420.data();
    frame.line_stride_in_bytes = outWidth;
    frame.p_metadata = nullptr;
    frame.timestamp = 0;

    NDIlib_send_send_video_v2(g_send, &frame);
    return JNI_TRUE;
}
