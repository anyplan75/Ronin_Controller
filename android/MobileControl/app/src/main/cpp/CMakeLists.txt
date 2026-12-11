cmake_minimum_required(VERSION 3.22.1)
project(ndimobilecontrol_ndi)

add_library(ndimobilecontrol_ndi SHARED ndi_ctrl_jni.cpp)

find_library(log-lib log)
find_library(jnigraphics-lib jnigraphics)

# Vendor NDI (gitignore). cpp → main → src → app → MobileControl → android
set(NDI_ROOT "${CMAKE_SOURCE_DIR}/../../../../../Vendor/NDI")
if(NOT EXISTS "${NDI_ROOT}/include/Processing.NDI.Lib.h")
    message(FATAL_ERROR "NDI SDK missing at ${NDI_ROOT}")
endif()
target_include_directories(ndimobilecontrol_ndi PRIVATE "${NDI_ROOT}/include")

add_library(ndi SHARED IMPORTED)
set_target_properties(ndi PROPERTIES
    IMPORTED_LOCATION "${NDI_ROOT}/lib/${ANDROID_ABI}/libndi.so"
)

target_link_libraries(ndimobilecontrol_ndi ndi ${log-lib} ${jnigraphics-lib})
