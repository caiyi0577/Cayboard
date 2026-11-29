# SPDX-FileCopyrightText: 2015 - 2024 Rime community
#
# SPDX-License-Identifier: GPL-3.0-or-later

# Lua's Android fseeko guard comes from patches/cayboard-lua-android.patch (Gradle applyCayboardSourcePatches).
include("${CMAKE_CURRENT_LIST_DIR}/CayboardPatches.cmake")
# Nine-key whole-word grammar scoring and host replay counters.
cayboard_apply_patch("${CMAKE_SOURCE_DIR}/librime-octagram" "${CMAKE_CURRENT_LIST_DIR}/OctagramT9.patch")

set(CAYBOARD_ENGINE_PLUGINS librime-octagram librime-predict librime-t9)
if(ANDROID)
  list(APPEND CAYBOARD_ENGINE_PLUGINS cayboard_azookey)
endif()

foreach(plugin IN LISTS CAYBOARD_ENGINE_PLUGINS)
  file(COPY "${CMAKE_SOURCE_DIR}/${plugin}/"
       DESTINATION "${CMAKE_SOURCE_DIR}/librime/plugins/${plugin}")
endforeach()

file(COPY "${CMAKE_SOURCE_DIR}/librime-lua/"
     DESTINATION "${CMAKE_SOURCE_DIR}/librime/plugins/lua")

file(COPY "${CMAKE_SOURCE_DIR}/librime-lua-deps/"
     DESTINATION "${CMAKE_SOURCE_DIR}/librime/plugins/lua/thirdparty")

option(BUILD_TEST "" OFF)
option(BUILD_STATIC "" ON)
if(APPLE)
  set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
  set(BUILD_MERGED_PLUGINS ON CACHE BOOL "" FORCE)
  set(BUILD_SEPARATE_LIBS OFF CACHE BOOL "" FORCE)
  set(BUILD_DATA OFF CACHE BOOL "" FORCE)
  set(BUILD_TOOLS OFF CACHE BOOL "" FORCE)
  set(ENABLE_LOGGING ON CACHE BOOL "" FORCE)
  set(WITH_GFLAGS OFF CACHE BOOL "" FORCE)
  set(WITH_GTEST OFF CACHE BOOL "" FORCE)
  set(WITH_UNWIND none CACHE STRING "" FORCE)
  set(WITH_SYMBOLIZE OFF CACHE BOOL "" FORCE)
  set(WITH_PKGCONFIG OFF CACHE BOOL "" FORCE)
  set(OPENCC_ENABLE_GTEST OFF CACHE BOOL "" FORCE)
  set(OPENCC_ENABLE_BENCHMARK OFF CACHE BOOL "" FORCE)
  set(USE_SYSTEM_MARISA ON CACHE BOOL "Use the Rime Marisa target" FORCE)
  set(LIBMARISA "marisa" CACHE FILEPATH "Use the Rime Marisa target" FORCE)
  set(USE_SYSTEM_RAPIDJSON OFF CACHE BOOL "" FORCE)
  set(USE_SYSTEM_TCLAP OFF CACHE BOOL "" FORCE)
  set(OPENCC_SOURCE_PACKAGE_PROFILE opencc CACHE STRING "" FORCE)
  set(ENABLE_GTEST OFF CACHE BOOL "" FORCE)
  set(ENABLE_BENCHMARK OFF CACHE BOOL "" FORCE)
  set(BUILD_DOCUMENTATION OFF CACHE BOOL "" FORCE)
  set(BUILD_TOOLS OFF CACHE BOOL "" FORCE)
  set(OPENCC_ENABLE_INSTALL OFF CACHE BOOL "" FORCE)
  set(OPENCC_ENABLE_GTEST OFF CACHE BOOL "" FORCE)
  set(OPENCC_ENABLE_BENCHMARK OFF CACHE BOOL "" FORCE)
  set(USE_SYSTEM_GTEST OFF CACHE BOOL "" FORCE)
  set(LEVELDB_BUILD_TESTS OFF CACHE BOOL "" FORCE)
  set(LEVELDB_BUILD_BENCHMARKS OFF CACHE BOOL "" FORCE)
  set(LEVELDB_INSTALL OFF CACHE BOOL "" FORCE)
  set(SNAPPY_BUILD_TESTS OFF CACHE BOOL "" FORCE)
  set(SNAPPY_BUILD_BENCHMARKS OFF CACHE BOOL "" FORCE)
  set(SNAPPY_INSTALL OFF CACHE BOOL "" FORCE)
  set(WITH_SNAPPY ON CACHE BOOL "" FORCE)
  set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
  set(BUILD_SEPARATE_LIBS OFF CACHE BOOL "" FORCE)
  set(BUILD_MERGED_PLUGINS ON CACHE BOOL "" FORCE)
  set(BUILD_STATIC ON CACHE BOOL "" FORCE)
  set(ENABLE_THREADING ON CACHE BOOL "" FORCE)
  set(ENABLE_TIMESTAMP OFF CACHE BOOL "" FORCE)
  set(BUILD_DOCUMENTATION OFF CACHE BOOL "" FORCE)
  set(BUILD_TOOLS OFF CACHE BOOL "" FORCE)
  set(BUILD_TEST OFF CACHE BOOL "" FORCE)
  set(BUILD_DATA OFF CACHE BOOL "" FORCE)
  set(OPENCC_ENABLE_INSTALL OFF CACHE BOOL "" FORCE)
  set(YAML_CPP_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
  set(YAML_CPP_BUILD_TESTS OFF CACHE BOOL "" FORCE)
  set(YAML_CPP_INSTALL OFF CACHE BOOL "" FORCE)
  set(YAML_CPP_BUILD_CONTRIB OFF CACHE BOOL "" FORCE)
  set(YAML_USE_SYSTEM_GTEST OFF CACHE BOOL "" FORCE)
  set(YAML_ENABLE_PIC ON CACHE BOOL "" FORCE)
  set(BUILD_TESTING OFF CACHE BOOL "" FORCE)
  set(YAML_CPP_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
  set(YAML_CPP_BUILD_TESTS OFF CACHE BOOL "" FORCE)
  set(YAML_CPP_INSTALL OFF CACHE BOOL "" FORCE)
  set(YAML_CPP_BUILD_CONTRIB OFF CACHE BOOL "" FORCE)
  set(YAML_USE_SYSTEM_GTEST OFF CACHE BOOL "" FORCE)
  set(YAML_ENABLE_PIC ON CACHE BOOL "" FORCE)
  set(WITH_GFLAGS OFF CACHE BOOL "" FORCE)
  add_compile_definitions(RIME_STATIC)
endif()
option(CAYBOARD_ENGINE_VERBOSE_TRACE "Trace every native dictionary lookup (slow)" OFF)
if(CAYBOARD_ENGINE_VERBOSE_TRACE)
  add_compile_definitions(CAYBOARD_ENGINE_VERBOSE_TRACE=1)
endif()
include("${CMAKE_CURRENT_LIST_DIR}/T9WorkCounters.cmake")
# Every Cayboard decoder integration change; the same file as patches/cayboard-librime.patch, which Gradle applies first.
cayboard_apply_patch("${CMAKE_SOURCE_DIR}/librime" "${CMAKE_CURRENT_LIST_DIR}/CayboardEngineIntegration.patch")
if(APPLE)
  set(CAYBOARD_RIME_PLUGIN_CMAKE "${CMAKE_SOURCE_DIR}/librime/plugins/CMakeLists.txt")
  file(READ "${CAYBOARD_RIME_PLUGIN_CMAKE}" CAYBOARD_RIME_PLUGIN_CMAKE_CONTENT)
  if(NOT CAYBOARD_RIME_PLUGIN_CMAKE_CONTENT MATCHES "CAYBOARD_PLUGIN_SOURCE_ROOT")
    set(CAYBOARD_PLUGIN_SUBDIRECTORY "  if(CAYBOARD_PLUGIN_SOURCE_ROOT)\n    add_subdirectory(\"\${CAYBOARD_PLUGIN_SOURCE_ROOT}/\${plugin}\" \"\${CMAKE_CURRENT_BINARY_DIR}/\${plugin}\")\n  else()\n    add_subdirectory(\${plugin})\n  endif()")
    string(REPLACE "  add_subdirectory(\${plugin})" "${CAYBOARD_PLUGIN_SUBDIRECTORY}"
        CAYBOARD_RIME_PLUGIN_CMAKE_CONTENT "${CAYBOARD_RIME_PLUGIN_CMAKE_CONTENT}")
    if(NOT CAYBOARD_RIME_PLUGIN_CMAKE_CONTENT MATCHES "CAYBOARD_PLUGIN_SOURCE_ROOT")
      message(FATAL_ERROR "Cannot stage external Rime plugins for the Apple build")
    endif()
    file(WRITE "${CAYBOARD_RIME_PLUGIN_CMAKE}" "${CAYBOARD_RIME_PLUGIN_CMAKE_CONTENT}")
  endif()
  set(CAYBOARD_USE_PREBUILT_OPENCC_DATA ON CACHE BOOL "Use the bundled OpenCC tables for Apple builds" FORCE)
  set(BUILD_OPENCC_JIEBA_PLUGIN OFF CACHE BOOL "" FORCE)
  set(ENABLE_GTEST OFF CACHE BOOL "" FORCE)
  set(ENABLE_BENCHMARK OFF CACHE BOOL "" FORCE)
endif()
# Stage the Apple plugin sources before librime's plugins/CMakeLists is evaluated.
if(APPLE)
  set(CAYBOARD_IOS_PLUGIN_ROOT "${CMAKE_BINARY_DIR}/cayboard-librime-plugins")
  file(MAKE_DIRECTORY "${CAYBOARD_IOS_PLUGIN_ROOT}")
  foreach(plugin IN LISTS CAYBOARD_ENGINE_PLUGINS)
    file(COPY "${CMAKE_SOURCE_DIR}/${plugin}/"
         DESTINATION "${CAYBOARD_IOS_PLUGIN_ROOT}/${plugin}")
  endforeach()
  file(COPY "${CMAKE_SOURCE_DIR}/librime-lua/"
       DESTINATION "${CAYBOARD_IOS_PLUGIN_ROOT}/lua")
  file(COPY "${CMAKE_SOURCE_DIR}/librime-lua-deps/"
       DESTINATION "${CAYBOARD_IOS_PLUGIN_ROOT}/lua/thirdparty")
  set(CAYBOARD_PLUGIN_SOURCE_ROOT "${CAYBOARD_IOS_PLUGIN_ROOT}" CACHE PATH "iOS plugin staging directory" FORCE)
endif()
# Use librime's explicit module list so stale copies in its ignored plugins/ directory cannot join the build.
set(cayboard_saved_plugins "$ENV{RIME_PLUGINS}")
if(APPLE)
  set(CAYBOARD_APPLE_LUA_PLUGIN_DIR "${CAYBOARD_IOS_PLUGIN_ROOT}/lua")
  set(CAYBOARD_APPLE_LUA_PLUGIN_SPEC "${CAYBOARD_APPLE_LUA_PLUGIN_DIR}/lua")
  string(JOIN " " cayboard_plugin_list ${CAYBOARD_ENGINE_PLUGINS} "${CAYBOARD_APPLE_LUA_PLUGIN_SPEC}")
else()
  string(JOIN " " cayboard_plugin_list ${CAYBOARD_ENGINE_PLUGINS} lua)
endif()
set(ENV{RIME_PLUGINS} "${cayboard_plugin_list}")
set(BUILD_MERGED_PLUGINS ON CACHE BOOL "" FORCE)
add_subdirectory(librime)
set(ENV{RIME_PLUGINS} "${cayboard_saved_plugins}")
include("${CMAKE_CURRENT_LIST_DIR}/CayboardDecoderSources.cmake")

if(APPLE)
  target_compile_definitions(rime-static PRIVATE CAYBOARD_IOS_BUILD=1)
  target_compile_definitions(libopencc PRIVATE CAYBOARD_IOS_BUILD=1 Opencc_BUILT_AS_STATIC)
  target_compile_definitions(rime-octagram-objs PRIVATE CAYBOARD_IOS_BUILD=1)
  target_include_directories(cayboard_ime_core PRIVATE
      "${CMAKE_SOURCE_DIR}/librime-t9/src")
  find_package(Iconv REQUIRED)
  set(CAYBOARD_IOS_REQUIRED_RIME_TARGETS
      rime-static
      rime-octagram-objs
      rime-predict-objs
      rime-t9-objs
      rime-lua-objs
      glog
      yaml-cpp
      leveldb
      marisa
      libopencc
      snappy)
  foreach(target IN LISTS CAYBOARD_IOS_REQUIRED_RIME_TARGETS)
    if(NOT TARGET "${target}")
      message(FATAL_ERROR "Required iOS static dependency is missing: ${target}")
    endif()
  endforeach()
  target_link_libraries(libopencc PUBLIC Iconv::Iconv)
  set(CAYBOARD_IOS_OBJECT_TARGETS
      rime-octagram-objs rime-predict-objs rime-t9-objs rime-lua-objs)
  foreach(target IN LISTS CAYBOARD_IOS_OBJECT_TARGETS)
    target_compile_options(${target} PRIVATE "-include" "${CMAKE_SOURCE_DIR}/librime/include/utf8.h")
    target_compile_definitions(${target} PRIVATE RIME_STATIC CAYBOARD_IOS_BUILD=1)
  endforeach()
  target_include_directories(rime-static PRIVATE
      "${CMAKE_SOURCE_DIR}/cayboard_jni"
      "${CMAKE_SOURCE_DIR}/librime-t9/src")
  set_property(TARGET glog APPEND PROPERTY INTERFACE_LINK_LIBRARIES Iconv::Iconv)
  target_link_libraries(rime-static PUBLIC Iconv::Iconv)
endif()

if(APPLE)
  target_compile_definitions(rime-lua-objs PRIVATE BOOST_REGEX_NO_LIB=1)
endif()
target_compile_options(
  rime-static PRIVATE "-ffile-prefix-map=${CMAKE_SOURCE_DIR}=." "-Wno-error=deprecated-declarations")

target_compile_options(
  rime-lua-objs PRIVATE "-ffile-prefix-map=${CMAKE_SOURCE_DIR}=.")
