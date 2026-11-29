cmake_minimum_required(VERSION 3.18.0)

# librime JNI 库
add_library(cayboard_jni SHARED
    cayboard_jni.cc
    candidate_policy.cc
    candidate_pins.cc
    basic_particle_choices.cc
)

add_library(cayboard_native_engine STATIC
    ${CMAKE_SOURCE_DIR}/../../../../ios/NativeBridge/cayboard_native_engine.cc
)
set_target_properties(cayboard_native_engine PROPERTIES POSITION_INDEPENDENT_CODE ON)

# 日志开关：Debug 构建保留 verbose 日志（支持运行时切换），
# Release 构建编译期消除，避免高频日志的格式化和 logcat IPC 开销。
if(CMAKE_BUILD_TYPE STREQUAL "Debug")
  target_compile_definitions(cayboard_jni PRIVATE CAYBOARD_JNI_VERBOSE_LOGGING=1)
else()
  target_compile_definitions(cayboard_jni PRIVATE CAYBOARD_JNI_VERBOSE_LOGGING=0)
endif()

# 包含 librime 头文件
target_include_directories(cayboard_jni PRIVATE
    ${CMAKE_SOURCE_DIR}/librime/include
    ${CMAKE_SOURCE_DIR}/librime/src
    ${CMAKE_SOURCE_DIR}/librime/deps/glog/src
    ${CMAKE_SOURCE_DIR}/librime/deps/marisa-trie/include
    ${CMAKE_BINARY_DIR}/librime/deps/glog
    ${CMAKE_BINARY_DIR}/librime/src
    ${CMAKE_SOURCE_DIR}/librime-t9/src
)

target_include_directories(cayboard_native_engine PRIVATE
    ${CMAKE_SOURCE_DIR}/../../../../ios/CayboardInputCore/Sources/CayboardNativeABI/include
    ${CMAKE_CURRENT_SOURCE_DIR}
    ${CMAKE_SOURCE_DIR}/librime/include
    ${CMAKE_SOURCE_DIR}/librime/src
    ${CMAKE_SOURCE_DIR}/librime/deps/glog/src
    ${CMAKE_SOURCE_DIR}/librime/deps/marisa-trie/include
    ${CMAKE_BINARY_DIR}/librime/deps/glog
    ${CMAKE_BINARY_DIR}/librime/src
    ${CMAKE_SOURCE_DIR}/librime-t9/src
)

target_compile_definitions(cayboard_native_engine PRIVATE
    CAYBOARD_NATIVE_ENGINE_ANDROID=1
    GLOG_EXPORT=
    GLOG_NO_EXPORT=
    "GLOG_DEPRECATED=__attribute__((deprecated))"
)

# 链接 librime 和其他依赖库
target_link_libraries(cayboard_jni
    -Wl,--whole-archive
    rime-static
    cayboard_native_engine
    -Wl,--no-whole-archive
    log
)

# 支持 16 KB 页面大小对齐 (Android 15+ 要求)
target_link_options(cayboard_jni PRIVATE "-Wl,-z,max-page-size=16384")
