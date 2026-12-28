cmake_minimum_required(VERSION 3.20)
project(drivelink_telemetry LANGUAGES CXX)

if(NOT WIN32 OR NOT CMAKE_SIZEOF_VOID_P EQUAL 8)
  message(FATAL_ERROR "Build the ETS2 plugin for Windows x64")
endif()

set(SCS_SDK_ROOT "" CACHE PATH "Extracted official SCS Telemetry SDK")
if(NOT EXISTS "${SCS_SDK_ROOT}/include/scssdk_telemetry.h")
  message(FATAL_ERROR "Set SCS_SDK_ROOT to the extracted SCS SDK 1.17 directory")
endif()

add_library(drivelink_telemetry SHARED telemetry.cpp)
target_compile_features(drivelink_telemetry PRIVATE cxx_std_17)
target_include_directories(drivelink_telemetry PRIVATE "${SCS_SDK_ROOT}/include")
set_target_properties(drivelink_telemetry PROPERTIES PREFIX "")
if(MINGW)
  target_link_options(drivelink_telemetry PRIVATE -static)
endif()
