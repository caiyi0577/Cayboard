cmake_minimum_required(VERSION 3.18.0)

project(cayboard VERSION 1.0.0)

set(CMAKE_CXX_STANDARD 17)

# AGP invokes Ninja directly; bound its compiler and linker jobs too.
set_property(GLOBAL PROPERTY JOB_POOLS cayboard_compile=2 cayboard_link=1)
set(CMAKE_JOB_POOL_COMPILE cayboard_compile)
set(CMAKE_JOB_POOL_LINK cayboard_link)

# F-Droid 可复现构建：AGP 对 release 变体使用 RelWithDebInfo（-O2 -g -DNDEBUG），
# 其中的 -g 会把绝对源码路径嵌入 .so 的调试信息，不同构建环境路径不同
# 导致产物不一致。此处统一去掉 -g，使 native 产物与源码路径无关。
string(REPLACE "-g" "" CMAKE_C_FLAGS_RELWITHDEBINFO "${CMAKE_C_FLAGS_RELWITHDEBINFO}")
string(REPLACE "-g" "" CMAKE_CXX_FLAGS_RELWITHDEBINFO "${CMAKE_CXX_FLAGS_RELWITHDEBINFO}")

# __FILE__/__BASE_FILE__ 宏会把源码绝对路径嵌入产物（异常消息、日志等），
# 各构建环境绝对路径不同（/Users/...、/home/runner/...、/home/vagrant/...），
# 导致 .so 不一致。用 -ffile-prefix-map 把项目根前缀映射为空，
# 使产物中只含相对路径，与构建环境无关。对所有子项目（librime/boost/opencc 等）全局生效。
set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} -ffile-prefix-map=${CMAKE_SOURCE_DIR}=")
set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -ffile-prefix-map=${CMAKE_SOURCE_DIR}=")

# CMake 构建目录（app/.cxx/...）里生成的文件也会通过 __FILE__ 嵌入路径，
# 且该目录名含环境相关的 hash（如 59353x1w），必须一并映射掉。
set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} -ffile-prefix-map=${CMAKE_BINARY_DIR}=")
set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -ffile-prefix-map=${CMAKE_BINARY_DIR}=")

# NDK 头文件路径会嵌入 RTTI 类型名（anonymous struct 等），各环境 SDK 路径不同。
# AGP 通过缓存变量 ANDROID_NDK 提供 NDK 路径（勿用环境变量 ANDROID_NDK_HOME，构建时未必设置）。
if(ANDROID_NDK)
  set(CMAKE_C_FLAGS "${CMAKE_C_FLAGS} -ffile-prefix-map=${ANDROID_NDK}=")
  set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -ffile-prefix-map=${ANDROID_NDK}=")
endif()

# Debug 构建也启用优化，解决大词典查询性能问题
if(CMAKE_BUILD_TYPE STREQUAL "Debug")
  set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -O2 -g")
endif()

option(BUILD_SHARED_LIBS "" OFF)
option(BUILD_TESTING "" OFF)

if(ANDROID)
  set(CMAKE_THREAD_LIBS_INIT "" CACHE STRING "" FORCE)
endif()

set(CMAKE_MODULE_PATH "${CMAKE_CURRENT_SOURCE_DIR}/cmake" ${CMAKE_MODULE_PATH})

include(Boost)

option(WITH_GFLAGS "Use gflags" OFF)
option(WITH_GTEST "Use googletest" OFF)
set(WITH_UNWIND "none" CACHE STRING "Enable libunwind support (values: none, unwind, libunwind)")
add_subdirectory(librime/deps/glog)
target_compile_options(glog_internal PRIVATE "-ffile-prefix-map=${CMAKE_CURRENT_SOURCE_DIR}=.")

set(Glog_FOUND TRUE CACHE BOOL "" FORCE)
set(Glog_INCLUDE_PATH "${CMAKE_CURRENT_SOURCE_DIR}/librime/deps/glog/src" CACHE PATH "" FORCE)
set(Glog_LIBRARY glog CACHE STRING "" FORCE)
set(Glog_STATIC TRUE CACHE BOOL "" FORCE)

option(YAML_CPP_BUILD_TOOLS "" OFF)
option(YAML_CPP_BUILD_TESTS "" OFF)
option(YAML_CPP_INSTALL "" OFF)
add_subdirectory(librime/deps/yaml-cpp)

set(YamlCpp_FOUND TRUE CACHE BOOL "" FORCE)
set(YamlCpp_INCLUDE_PATH "${CMAKE_CURRENT_SOURCE_DIR}/librime/deps/yaml-cpp/include" CACHE PATH "" FORCE)
set(YamlCpp_LIBRARY yaml-cpp CACHE STRING "" FORCE)
set(YamlCpp_STATIC TRUE CACHE BOOL "" FORCE)
set(YamlCpp_NEW_API TRUE CACHE BOOL "" FORCE)

# 配置 snappy (用于 leveldb 压缩)
option(SNAPPY_BUILD_TESTS "" OFF)
option(SNAPPY_BUILD_BENCHMARKS "" OFF)
option(SNAPPY_INSTALL "" OFF)
add_subdirectory(snappy)

set(HAVE_SNAPPY TRUE)
option(LEVELDB_BUILD_TESTS "" OFF)
option(LEVELDB_BUILD_BENCHMARKS "" OFF)
option(LEVELDB_INSTALL "" OFF)
if(APPLE)
  # Apple's SDK exports a crc32c_value symbol without Google's CRC32C header.
  # Force LevelDB's portable implementation instead of accepting that false positive.
  set(HAVE_CRC32C OFF CACHE BOOL "Use the portable LevelDB CRC32C implementation" FORCE)
endif()
add_subdirectory(librime/deps/leveldb)

set(LevelDb_FOUND TRUE CACHE BOOL "" FORCE)
set(LevelDb_INCLUDE_PATH "${CMAKE_CURRENT_SOURCE_DIR}/librime/deps/leveldb/include" CACHE PATH "" FORCE)
set(LevelDb_LIBRARY leveldb CACHE STRING "" FORCE)
set(LevelDb_STATIC TRUE CACHE BOOL "" FORCE)

set(ENABLE_TOOLS OFF CACHE BOOL "" FORCE)
add_subdirectory(librime/deps/marisa-trie)
target_compile_options(marisa PRIVATE "-ffile-prefix-map=${CMAKE_CURRENT_SOURCE_DIR}=.")

set(Marisa_FOUND TRUE CACHE BOOL "" FORCE)
set(Marisa_INCLUDE_PATH "${CMAKE_CURRENT_SOURCE_DIR}/librime/deps/marisa-trie/include" CACHE PATH "" FORCE)
set(Marisa_LIBRARY marisa CACHE STRING "" FORCE)
set(Marisa_STATIC TRUE CACHE BOOL "" FORCE)
set(LIBMARISA marisa)
option(USE_SYSTEM_MARISA "" OFF)

if(APPLE)
  set(CAYBOARD_USE_PREBUILT_OPENCC_DATA ON CACHE BOOL "Use bundled OpenCC tables for Apple builds" FORCE)
  set(OPENCC_ENABLE_INSTALL OFF CACHE BOOL "" FORCE)
  set(USE_SYSTEM_MARISA ON CACHE BOOL "Use the Rime Marisa target" FORCE)
  set(LIBMARISA "marisa" CACHE FILEPATH "Use the Rime Marisa target" FORCE)
  set(BUILD_DOCUMENTATION OFF CACHE BOOL "" FORCE)
  set(ENABLE_GTEST OFF CACHE BOOL "" FORCE)
  set(ENABLE_BENCHMARK OFF CACHE BOOL "" FORCE)
  set(USE_SYSTEM_GTEST OFF CACHE BOOL "" FORCE)
  set(USE_SYSTEM_GOOGLE_BENCHMARK OFF CACHE BOOL "" FORCE)
  set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
  set(ENABLE_LOGGING ON CACHE BOOL "" FORCE)
  set(WITH_GFLAGS OFF CACHE BOOL "" FORCE)
  set(WITH_GTEST OFF CACHE BOOL "" FORCE)
  set(WITH_UNWIND "none" CACHE STRING "" FORCE)
  set(WITH_SYMBOLIZE OFF CACHE BOOL "" FORCE)
  set(WITH_PKGCONFIG OFF CACHE BOOL "" FORCE)
  set(OPENCC_ENABLE_GTEST OFF CACHE BOOL "" FORCE)
  set(OPENCC_ENABLE_BENCHMARK OFF CACHE BOOL "" FORCE)
  set(USE_SYSTEM_RAPIDJSON OFF CACHE BOOL "" FORCE)
  set(USE_SYSTEM_TCLAP OFF CACHE BOOL "" FORCE)
  set(OPENCC_SOURCE_PACKAGE_PROFILE opencc CACHE STRING "" FORCE)
  include(CayboardPatches)
  set(CAYBOARD_OPENCC_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/librime/deps/opencc")
  foreach(_file CMakeLists.txt src/CMakeLists.txt)
    set(_path "${CAYBOARD_OPENCC_ROOT}/${_file}")
    file(READ "${_path}" _content)
    if(NOT _content MATCHES "CAYBOARD_USE_PREBUILT_OPENCC_DATA")
      if(_file STREQUAL "CMakeLists.txt")
        set(_needle "add_subdirectory(data)")
        set(_replacement "if(NOT CAYBOARD_USE_PREBUILT_OPENCC_DATA)\n  add_subdirectory(data)\nendif()")
      else()
        set(_needle "add_subdirectory(tools)")
        set(_replacement "if(NOT CAYBOARD_USE_PREBUILT_OPENCC_DATA)\n  add_subdirectory(tools)\nendif()")
      endif()
      string(FIND "${_content}" "${_needle}" _position)
      if(_position EQUAL -1)
        message(FATAL_ERROR "Cannot exclude host-generated OpenCC data in ${_path}")
      endif()
      string(REPLACE "${_needle}" "${_replacement}" _content "${_content}")
      file(WRITE "${_path}" "${_content}")
    endif()
  endforeach()

  set(_opencc_source "${CMAKE_CURRENT_SOURCE_DIR}/librime/src/rime/gear/opencc.cc")
  file(READ "${_opencc_source}" _opencc_content)
  if(NOT _opencc_content MATCHES "resource_directory")
    set(_opencc_include "#include <rime/gear/opencc.h>\n")
    set(_opencc_include_apple "#include <rime/gear/opencc.h>\n#if defined(CAYBOARD_IOS_BUILD)\n#define CAYBOARD_IOS_RESOURCE_PROVIDER\n#include <rime/deployer.h>\n#include <rime/service.h>\n#include <opencc/ResourceProvider.hpp>\n#include <memory>\n#include <vector>\n#endif\n")
    string(REPLACE "${_opencc_include}" "${_opencc_include_apple}" _opencc_content "${_opencc_content}")
    set(_opencc_load "converter_ = config.NewFromFile(config_path_.u8string());")
    set(_opencc_load_apple "#if defined(CAYBOARD_IOS_BUILD)\n    const std::filesystem::path config_path = config_path_;\n    const path resource_directory =\n        Service::instance().deployer().shared_data_dir / \"opencc\";\n    auto provider = std::make_shared<opencc::FilesystemResourceProvider>(\n        std::vector<std::string>{resource_directory.u8string()});\n    converter_ = config.NewFromFile(config_path.filename().u8string(), provider);\n#else\n    converter_ = config.NewFromFile(config_path_.u8string());\n#endif")
    string(REPLACE "${_opencc_load}" "${_opencc_load_apple}" _opencc_content "${_opencc_content}")
    if(NOT _opencc_content MATCHES "resource_directory")
      message(FATAL_ERROR "Cannot adapt OpenCC resources for the iOS App Group")
    endif()
    file(WRITE "${_opencc_source}" "${_opencc_content}")
  endif()
endif()
add_subdirectory(librime/deps/opencc)
include(OpenccWorkarounds)

set(Opencc_FOUND TRUE CACHE BOOL "" FORCE)
set(Opencc_INCLUDE_PATH "${CMAKE_CURRENT_SOURCE_DIR}/librime/deps/opencc/src" CACHE PATH "" FORCE)
set(Opencc_LIBRARY libopencc CACHE STRING "" FORCE)
set(Opencc_STATIC TRUE CACHE BOOL "" FORCE)

set(X11Keysym "${CMAKE_SOURCE_DIR}/librime/include")
include_directories("${X11Keysym}")

include_directories(
    "${CMAKE_BINARY_DIR}/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/algorithm/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/crc/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/dll/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/interprocess/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/range/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/regex/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/scope_exit/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/signals2/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/utility/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/uuid/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/assert/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/config/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/core/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/throw_exception/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/static_assert/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/mpl/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/type_index/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/preprocessor/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/vmd/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/type_traits/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/smart_ptr/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/move/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/container/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/container_hash/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/describe/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/intrusive/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/detail/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/integer/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/predef/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/io/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/lexical_cast/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/regex/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/numeric/conversion/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/spirit/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/serialization/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/foreach/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/iterator/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/function/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/bind/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/tuple/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/optional/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/any/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/array/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/mp11/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/unordered/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/multi_index/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/variant/include"
    "${CMAKE_SOURCE_DIR}/boost/libs/concept_check/include"
)

if(APPLE)
  add_compile_definitions(CAYBOARD_IOS_BUILD=1)
  set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
  set(BUILD_SEPARATE_LIBS OFF CACHE BOOL "" FORCE)
  set(BUILD_MERGED_PLUGINS ON CACHE BOOL "" FORCE)
  set(BUILD_STATIC ON CACHE BOOL "" FORCE)
  set(ENABLE_THREADING ON CACHE BOOL "" FORCE)
  set(ENABLE_TIMESTAMP OFF CACHE BOOL "" FORCE)
  set(BUILD_TOOLS OFF CACHE BOOL "" FORCE)
  set(BUILD_TEST OFF CACHE BOOL "" FORCE)
  set(BUILD_DATA ON CACHE BOOL "" FORCE)
  set(LEVELDB_BUILD_TESTS OFF CACHE BOOL "" FORCE)
  set(LEVELDB_BUILD_BENCHMARKS OFF CACHE BOOL "" FORCE)
  set(LEVELDB_INSTALL OFF CACHE BOOL "" FORCE)
  set(SNAPPY_BUILD_TESTS OFF CACHE BOOL "" FORCE)
  set(SNAPPY_BUILD_BENCHMARKS OFF CACHE BOOL "" FORCE)
  set(SNAPPY_INSTALL OFF CACHE BOOL "" FORCE)
  set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
  set(YAML_CPP_BUILD_CONTRIB OFF CACHE BOOL "" FORCE)
  set(WITH_TLS OFF CACHE BOOL "" FORCE)
  set(WITH_SYMBOLIZE OFF CACHE BOOL "" FORCE)
endif()

include(CayboardNativeEngine)

# Android system IME bridge and Apple Swift-facing static engine share the same
# Rime/T9 decoder but keep their platform entry points separate.
if(ANDROID)
  add_subdirectory(cayboard_jni)
elseif(APPLE)
  add_library(cayboard_ime_core STATIC
      ${CMAKE_SOURCE_DIR}/../../../../ios/NativeBridge/cayboard_native_engine.cc
  )
  set_target_properties(cayboard_ime_core PROPERTIES
      POSITION_INDEPENDENT_CODE ON
  )
  target_include_directories(cayboard_ime_core PRIVATE
      ${CMAKE_SOURCE_DIR}/../../../../ios/CayboardInputCore/Sources/CayboardNativeABI/include
      ${CMAKE_SOURCE_DIR}/cayboard_jni
      ${CMAKE_SOURCE_DIR}/librime/deps/marisa-trie/include
      ${CMAKE_SOURCE_DIR}/librime/include
      ${CMAKE_SOURCE_DIR}/librime/src
      ${CMAKE_SOURCE_DIR}/librime/deps/glog/src
      ${CMAKE_BINARY_DIR}/librime/deps/glog
      ${CMAKE_BINARY_DIR}/librime/src
      ${CMAKE_SOURCE_DIR}/librime-lua-deps/lua5.4
      ${CMAKE_SOURCE_DIR}/librime-t9/src
      ${CMAKE_SOURCE_DIR}/librime/deps/opencc/data
      ${CMAKE_SOURCE_DIR}/librime/deps/opencc/deps/darts-clone-0.32h/include
      ${CMAKE_SOURCE_DIR}/librime/deps/opencc/src
      ${CMAKE_BINARY_DIR}/include
      ${CMAKE_BINARY_DIR}/include/opencc
      ${CMAKE_BINARY_DIR}/librime/deps/opencc/src
  )
  target_include_directories(rime-static PRIVATE
      ${CMAKE_SOURCE_DIR}/librime-lua-deps/lua5.4)
  set_target_properties(marisa PROPERTIES POSITION_INDEPENDENT_CODE ON)
  target_include_directories(libopencc PUBLIC
      "${CMAKE_BINARY_DIR}/include/opencc"
      "${CMAKE_SOURCE_DIR}/librime/deps/opencc/src"
      "${CMAKE_BINARY_DIR}/librime/deps/opencc/src")
  target_include_directories(libopencc PUBLIC "${CMAKE_SOURCE_DIR}/librime/deps/marisa-trie/include")
  target_link_libraries(libopencc marisa)
  target_include_directories(cayboard_ime_core PRIVATE
      ${CMAKE_SOURCE_DIR}/boost/libs/regex/include)
  target_include_directories(cayboard_ime_core PRIVATE
      ${CMAKE_SOURCE_DIR}/librime-t9/src)
  target_include_directories(rime-static PRIVATE
      ${CMAKE_SOURCE_DIR}/boost/libs/regex/include)
  target_include_directories(rime-lua-objs PRIVATE
      ${CMAKE_SOURCE_DIR}/boost/libs/regex/include)
  target_compile_definitions(rime-static PRIVATE BOOST_REGEX_NO_LIB=1 BOOST_REGEX_NO_EXTERNAL_TEMPLATES=1)
  target_compile_definitions(rime-lua-objs PRIVATE BOOST_REGEX_NO_LIB=1 BOOST_REGEX_NO_EXTERNAL_TEMPLATES=1)
  target_compile_definitions(cayboard_ime_core PRIVATE BOOST_REGEX_NO_LIB=1 BOOST_REGEX_NO_EXTERNAL_TEMPLATES=1)
  target_compile_options(cayboard_ime_core PRIVATE
      "-include" "${CMAKE_SOURCE_DIR}/librime/include/utf8.h"
  )
  target_compile_options(libopencc PRIVATE "-Wno-error=deprecated-declarations")
  target_compile_options(marisa PRIVATE "-Wno-error=deprecated-declarations")
  target_compile_options(yaml-cpp PRIVATE "-Wno-error=deprecated-declarations")
  target_compile_definitions(cayboard_ime_core PRIVATE
      GLOG_NO_ABBREVIATED_SEVERITIES
      GLOG_EXPORT=
      GLOG_NO_EXPORT=
      "GLOG_DEPRECATED=__attribute__((deprecated))"
      RIME_STATIC
      Opencc_BUILT_AS_STATIC
      CAYBOARD_IOS_BUILD=1
  )
  target_compile_definitions(rime-static PRIVATE
      GLOG_NO_ABBREVIATED_SEVERITIES
      BOOST_REGEX_NO_LIB=1 BOOST_REGEX_NO_EXTERNAL_TEMPLATES=1 Opencc_BUILT_AS_STATIC)
  target_compile_options(rime-static PRIVATE "-Wno-error=deprecated-declarations")
  target_compile_options(rime-lua-objs PRIVATE "-Wno-error=deprecated-declarations")
  target_compile_options(rime-static PRIVATE
      "$<$<COMPILE_LANGUAGE:CXX>:-include>"
      "$<$<COMPILE_LANGUAGE:CXX>:${CMAKE_SOURCE_DIR}/librime/include/utf8.h>")
  target_include_directories(rime-static PRIVATE
      ${CMAKE_SOURCE_DIR}/cayboard_jni
      ${CMAKE_SOURCE_DIR}/librime-t9/src
      ${CMAKE_SOURCE_DIR}/librime/deps/opencc/src)
  target_sources(rime-static PRIVATE
      ${CMAKE_SOURCE_DIR}/cayboard_jni/candidate_policy.cc
      ${CMAKE_SOURCE_DIR}/cayboard_jni/candidate_pins.cc
      ${CMAKE_SOURCE_DIR}/cayboard_jni/basic_particle_choices.cc)
  set_target_properties(rime-lua-objs PROPERTIES POSITION_INDEPENDENT_CODE ON)
  set_target_properties(glog yaml-cpp leveldb marisa libopencc snappy rime-static
      PROPERTIES POSITION_INDEPENDENT_CODE ON)
  set_target_properties(rime-octagram-objs rime-predict-objs rime-t9-objs rime-lua-objs
      PROPERTIES POSITION_INDEPENDENT_CODE ON)
  target_link_libraries(cayboard_ime_core PRIVATE
      rime-static glog yaml-cpp leveldb marisa libopencc snappy Boost::regex Iconv::Iconv)
  target_link_libraries(rime-static glog yaml-cpp leveldb marisa libopencc snappy Boost::regex)
  target_compile_definitions(rime-static PRIVATE RIME_STATIC Opencc_BUILT_AS_STATIC)
  target_include_directories(rime-static PRIVATE
      ${CMAKE_BINARY_DIR}/include/opencc
      ${CMAKE_SOURCE_DIR}/librime/deps/opencc/src)
  set_target_properties(rime-static PROPERTIES ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}")
  foreach(target glog yaml-cpp leveldb marisa libopencc snappy)
    set_target_properties(${target} PROPERTIES ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}")
  endforeach()
  set_target_properties(cayboard_ime_core PROPERTIES OUTPUT_NAME CayboardNativeEngine)
  file(GENERATE
      OUTPUT "${CMAKE_BINARY_DIR}/cayboard-archive-inputs.txt"
      CONTENT "$<TARGET_FILE:cayboard_ime_core>\n$<TARGET_FILE:rime-static>\n$<TARGET_FILE:glog>\n$<TARGET_FILE:yaml-cpp>\n$<TARGET_FILE:leveldb>\n$<TARGET_FILE:marisa>\n$<TARGET_FILE:libopencc>\n$<TARGET_FILE:snappy>\n"
  )
  set(CAYBOARD_IOS_NATIVE_ARCHIVE "${CMAKE_BINARY_DIR}/libCayboardNativeEngine.a")
  add_library(CayboardNativeEngine INTERFACE)
  target_link_libraries(CayboardNativeEngine INTERFACE cayboard_ime_core Iconv::Iconv)
  set(CAYBOARD_APPLE_ENGINE_TARGET cayboard_ime_core)
else()
  set(CAYBOARD_APPLE_ENGINE_TARGET cayboard_jni)
endif()

# ONNX Runtime is an Android-only dependency. The iOS decoder uses Rime's dictionary fallback.
if(ANDROID)
set(ONNXRUNTIME_DIR "${CMAKE_SOURCE_DIR}/onnxruntime")

add_library(onnxruntime SHARED IMPORTED)
set_target_properties(onnxruntime PROPERTIES
    IMPORTED_LOCATION "${ONNXRUNTIME_DIR}/lib/${ANDROID_ABI}/libonnxruntime.so"
    INTERFACE_INCLUDE_DIRECTORIES "${ONNXRUNTIME_DIR}/include"
)
target_link_libraries(cayboard_jni onnxruntime)
target_link_libraries(rime-static "$<LINK_ONLY:onnxruntime>")
target_include_directories(rime-t9-objs PRIVATE "${ONNXRUNTIME_DIR}/include")

add_library(onnx_env SHARED
    onnx_env.cc
    onnx_env.h
)

target_include_directories(onnx_env PRIVATE
    ${ONNXRUNTIME_DIR}/include
)

target_link_libraries(onnx_env
    onnxruntime
    log
)

add_library(onnx_jni SHARED
    onnx_jni.cc
)

target_include_directories(onnx_jni PRIVATE
    ${ONNXRUNTIME_DIR}/include
)

target_link_libraries(onnx_jni
    onnx_env
    onnxruntime
    log
)

target_link_options(onnx_jni PRIVATE "-Wl,-z,max-page-size=16384")

# Handwriting ONNX JNI 库
add_library(handwriting_jni SHARED
    handwriting_jni.cc
)

target_include_directories(handwriting_jni PRIVATE
    ${ONNXRUNTIME_DIR}/include
)

target_link_libraries(handwriting_jni
    onnx_env
    onnxruntime
    log
)

target_link_options(handwriting_jni PRIVATE "-Wl,-z,max-page-size=16384")

# CyLM decoder (from Cayboard-Windows tools/cylm, commit 8d7107f). Not used by the IME yet: CylmNative.enabled is
# false and nothing loads libcylm.so until a user-approved switch turns it on.
add_library(cylm SHARED
    cylm/cylm.cpp
    cylm/cylm_jni.cpp
)
target_compile_definitions(cylm PRIVATE CYLM_LIBRARY CYLM_ORT)
target_link_libraries(cylm onnxruntime)
target_compile_features(cylm PRIVATE cxx_std_17)
target_compile_options(cylm PRIVATE -O2 -Wno-unused-result)
target_link_options(cylm PRIVATE "-Wl,-z,max-page-size=16384")
endif()

# CPU 测速（CpuBenchmark.kt）：一段固定计算，给性能档位用。Debug 也固定 -O2，和正式包量出同样的数。

