cmake_minimum_required(VERSION 3.16)
project(freefall LANGUAGES CXX)
add_library(probe SHARED probe.cpp capture.cpp)
target_compile_features(probe PRIVATE cxx_std_17)
set_source_files_properties(capture.cpp PROPERTIES COMPILE_OPTIONS "-O2")
target_link_libraries(probe PRIVATE libace_napi.z.so libohinput.so libnative_avscreen_capture.so
  libnative_media_venc.so
  libnative_media_codecbase.so libnative_media_core.so libnative_window.so libnative_buffer.so)
