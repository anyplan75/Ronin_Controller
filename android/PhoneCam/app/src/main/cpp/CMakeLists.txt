cmake_minimum_required(VERSION 3.22.1)
project(phonecam_ndi)

add_library(phonecam_ndi SHARED ndi_jni.cpp)

find_library(log-lib log)

# Vendor NDI headers + prebuilt libndi.so (재배포 금지 · gitignore)
# cpp → main → src → app → PhoneCam → android
set(NDI_ROOT "${CMAKE_SOURCE_DIR}/../../../../../Vendor/NDI")
if(NOT EXISTS "${NDI_ROOT}/include/Processing.NDI.Lib.h")
    message(FATAL_ERROR "NDI SDK missing at ${NDI_ROOT} (Desktop Install_NDI_SDK_v6_Android → android/Vendor/NDI)")
endif()
target_include_directories(phonecam_ndi PRIVATE "${NDI_ROOT}/include")

add_library(ndi SHARED IMPORTED)
set_target_properties(ndi PROPERTIES
    IMPORTED_LOCATION "${NDI_ROOT}/lib/${ANDROID_ABI}/libndi.so"
)

target_link_libraries(phonecam_ndi ndi ${log-lib})
