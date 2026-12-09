#include <jni.h>
#include <android/bitmap.h>
#include <android/log.h>
#include <cstring>
#include <mutex>
#include <string>
#include <vector>

#include <Processing.NDI.Lib.h>

#define LOG_TAG "NdiMobileCtrl"
#define ALOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define ALOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)

namespace {
std::mutex g_mu;
bool g_inited = false;
/** Control 목록용 Find — 매번 create/destroy하면 iPhone 소스를 자주 놓침. */
NDIlib_find_instance_t g_listFind = nullptr;

struct RecvBox {
    NDIlib_recv_instance_t recv = nullptr;
    NDIlib_find_instance_t find = nullptr;
    std::string recvName;
};

bool ensure_init_locked() {
    if (g_inited) return true;
    if (!NDIlib_initialize()) {
        ALOGE("NDIlib_initialize failed");
        return false;
    }
    g_inited = true;
    ALOGI("NDIlib initialized · %s", NDIlib_version());
    return true;
}

jobjectArray make_string_array(JNIEnv* env, const std::vector<std::string>& items) {
    jclass strCls = env->FindClass("java/lang/String");
    jobjectArray arr = env->NewObjectArray(static_cast<jsize>(items.size()), strCls, nullptr);
    for (size_t i = 0; i < items.size(); ++i) {
        jstring s = env->NewStringUTF(items[i].c_str());
        env->SetObjectArrayElement(arr, static_cast<jsize>(i), s);
        env->DeleteLocalRef(s);
    }
    return arr;
}
} // namespace

extern "C" JNIEXPORT jboolean JNICALL
Java_com_anyplan75_ndimobilecontrol_NdiNative_nativeAvailable(JNIEnv*, jclass) {
    std::lock_guard<std::mutex> lock(g_mu);
    return ensure_init_locked() ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT jobjectArray JNICALL
Java_com_anyplan75_ndimobilecontrol_NdiNative_nativeFindSources(
    JNIEnv* env, jclass, jint waitMs
) {
    std::lock_guard<std::mutex> lock(g_mu);
    std::vector<std::string> names;
    if (!ensure_init_locked()) {
        return make_string_array(env, names);
    }
    if (!g_listFind) {
        NDIlib_find_create_t findDesc{};
        findDesc.show_local_sources = true;
        g_listFind = NDIlib_find_create_v2(&findDesc);
    }
    if (!g_listFind) {
        return make_string_array(env, names);
    }
    // iPhone Camera 광고가 늦게 잡히는 경우가 있어 최소 1.5s.
    const int budget = waitMs > 0 ? waitMs : 1500;
    NDIlib_find_wait_for_sources(g_listFind, static_cast<uint32_t>(budget));
    uint32_t count = 0;
    const NDIlib_source_t* sources = NDIlib_find_get_current_sources(g_listFind, &count);
    if (sources) {
        for (uint32_t i = 0; i < count; ++i) {
            const char* n = sources[i].p_ndi_name ? sources[i].p_ndi_name : "";
            if (n[0] != '\0') names.emplace_back(n);
        }
    }
    return make_string_array(env, names);
}

extern "C" JNIEXPORT jlong JNICALL
Java_com_anyplan75_ndimobilecontrol_NdiNative_nativeRecvCreate(
    JNIEnv* env, jclass, jstring jname, jboolean previewLow
) {
    std::lock_guard<std::mutex> lock(g_mu);
    if (!ensure_init_locked()) return 0;
    auto* box = new RecvBox();
    if (jname) {
        const char* n = env->GetStringUTFChars(jname, nullptr);
        if (n) {
            box->recvName = n;
            env->ReleaseStringUTFChars(jname, n);
        }
    }
    NDIlib_recv_create_v3_t desc{};
    desc.color_format = NDIlib_recv_color_format_BGRX_BGRA;
    desc.bandwidth = previewLow ? NDIlib_recv_bandwidth_lowest : NDIlib_recv_bandwidth_highest;
    desc.allow_video_fields = false;
    desc.p_ndi_recv_name = box->recvName.empty() ? nullptr : box->recvName.c_str();
    box->recv = NDIlib_recv_create_v3(&desc);
    if (!box->recv) {
        delete box;
        return 0;
    }
    NDIlib_find_create_t findDesc{};
    findDesc.show_local_sources = true;
    box->find = NDIlib_find_create_v2(&findDesc);
    return reinterpret_cast<jlong>(box);
}

extern "C" JNIEXPORT void JNICALL
Java_com_anyplan75_ndimobilecontrol_NdiNative_nativeRecvDestroy(JNIEnv*, jclass, jlong handle) {
    if (handle == 0) return;
    auto* box = reinterpret_cast<RecvBox*>(handle);
    std::lock_guard<std::mutex> lock(g_mu);
    if (box->recv) {
        NDIlib_recv_destroy(box->recv);
        box->recv = nullptr;
    }
    if (box->find) {
        NDIlib_find_destroy(box->find);
        box->find = nullptr;
    }
    delete box;
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_anyplan75_ndimobilecontrol_NdiNative_nativeRecvConnect(
    JNIEnv* env, jclass, jlong handle, jstring jneedle, jint waitMs
) {
    if (handle == 0 || !jneedle) return JNI_FALSE;
    auto* box = reinterpret_cast<RecvBox*>(handle);
    const char* needleC = env->GetStringUTFChars(jneedle, nullptr);
    if (!needleC) return JNI_FALSE;
    const std::string needle(needleC);
    env->ReleaseStringUTFChars(jneedle, needleC);

    std::lock_guard<std::mutex> lock(g_mu);
    if (!box->recv || !box->find) return JNI_FALSE;
    const int budget = waitMs > 0 ? waitMs : 2000;
    const int step = 250;
    int spent = 0;
    while (spent <= budget) {
        NDIlib_find_wait_for_sources(box->find, static_cast<uint32_t>(step));
        spent += step;
        uint32_t count = 0;
        const NDIlib_source_t* sources = NDIlib_find_get_current_sources(box->find, &count);
        if (!sources || count == 0) continue;
        for (uint32_t i = 0; i < count; ++i) {
            const char* name = sources[i].p_ndi_name;
            if (!name) continue;
            if (std::strstr(name, needle.c_str()) != nullptr) {
                NDIlib_recv_connect(box->recv, &sources[i]);
                return JNI_TRUE;
            }
        }
    }
    return JNI_FALSE;
}

extern "C" JNIEXPORT jobject JNICALL
Java_com_anyplan75_ndimobilecontrol_NdiNative_nativeRecvCaptureBitmap(
    JNIEnv* env, jclass, jlong handle, jint timeoutMs
) {
    if (handle == 0) return nullptr;
    auto* box = reinterpret_cast<RecvBox*>(handle);
    NDIlib_video_frame_v2_t frame{};
    NDIlib_frame_type_e kind;
    {
        std::lock_guard<std::mutex> lock(g_mu);
        if (!box->recv) return nullptr;
        kind = NDIlib_recv_capture_v2(
            box->recv, &frame, nullptr, nullptr,
            static_cast<uint32_t>(timeoutMs > 0 ? timeoutMs : 40)
        );
    }
    if (kind != NDIlib_frame_type_video || !frame.p_data || frame.xres <= 0 || frame.yres <= 0) {
        if (kind == NDIlib_frame_type_video) {
            std::lock_guard<std::mutex> lock(g_mu);
            if (box->recv) NDIlib_recv_free_video_v2(box->recv, &frame);
        }
        return nullptr;
    }

    const int w = frame.xres;
    const int h = frame.yres;
    const int stride = frame.line_stride_in_bytes > 0 ? frame.line_stride_in_bytes : (w * 4);

    jclass bmpCls = env->FindClass("android/graphics/Bitmap");
    jmethodID create = env->GetStaticMethodID(
        bmpCls, "createBitmap", "(IILandroid/graphics/Bitmap$Config;)Landroid/graphics/Bitmap;");
    jclass cfgCls = env->FindClass("android/graphics/Bitmap$Config");
    jfieldID argbField = env->GetStaticFieldID(cfgCls, "ARGB_8888", "Landroid/graphics/Bitmap$Config;");
    jobject cfg = env->GetStaticObjectField(cfgCls, argbField);
    jobject bitmap = env->CallStaticObjectMethod(bmpCls, create, w, h, cfg);
    if (!bitmap) {
        std::lock_guard<std::mutex> lock(g_mu);
        if (box->recv) NDIlib_recv_free_video_v2(box->recv, &frame);
        return nullptr;
    }

    AndroidBitmapInfo info{};
    void* pixels = nullptr;
    if (AndroidBitmap_getInfo(env, bitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS ||
        AndroidBitmap_lockPixels(env, bitmap, &pixels) != ANDROID_BITMAP_RESULT_SUCCESS ||
        !pixels) {
        std::lock_guard<std::mutex> lock(g_mu);
        if (box->recv) NDIlib_recv_free_video_v2(box->recv, &frame);
        return nullptr;
    }

    // BGRX/BGRA → ARGB_8888
    auto* dst = static_cast<uint32_t*>(pixels);
    for (int y = 0; y < h; ++y) {
        const uint8_t* src = frame.p_data + y * stride;
        for (int x = 0; x < w; ++x) {
            const uint8_t b = src[x * 4 + 0];
            const uint8_t g = src[x * 4 + 1];
            const uint8_t r = src[x * 4 + 2];
            const uint8_t a = src[x * 4 + 3];
            dst[y * w + x] = (static_cast<uint32_t>(a == 0 ? 255 : a) << 24) |
                             (static_cast<uint32_t>(r) << 16) |
                             (static_cast<uint32_t>(g) << 8) |
                             static_cast<uint32_t>(b);
        }
    }
    AndroidBitmap_unlockPixels(env, bitmap);

    {
        std::lock_guard<std::mutex> lock(g_mu);
        if (box->recv) NDIlib_recv_free_video_v2(box->recv, &frame);
    }
    return bitmap;
}
