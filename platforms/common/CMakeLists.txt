cmake_minimum_required(VERSION 3.16)
project(tsime_ipc LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

find_package(Protobuf REQUIRED)
find_package(PkgConfig REQUIRED)
pkg_check_modules(PROTOBUF REQUIRED protobuf)

set(TSIME_PROTO_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../proto")
set(TSIME_PROTO "${TSIME_PROTO_ROOT}/ime/v1/ime.proto")
set(TSIME_GENERATED "${CMAKE_CURRENT_BINARY_DIR}/generated")
set(TSIME_PROTO_CPP "${TSIME_GENERATED}/ime/v1/ime.pb.cc")
set(TSIME_PROTO_HEADER "${TSIME_GENERATED}/ime/v1/ime.pb.h")

add_custom_command(
  OUTPUT "${TSIME_PROTO_CPP}" "${TSIME_PROTO_HEADER}"
  COMMAND ${CMAKE_COMMAND} -E make_directory "${TSIME_GENERATED}"
  COMMAND protobuf::protoc "--proto_path=${TSIME_PROTO_ROOT}" "--cpp_out=${TSIME_GENERATED}" "${TSIME_PROTO}"
  DEPENDS "${TSIME_PROTO}" protobuf::protoc
  VERBATIM
)

set(TSIME_NATIVE_SOURCES
  native/frame.cpp
  native/client.cpp
  native/tsime_c_api.cpp
  "${TSIME_PROTO_CPP}"
  "${TSIME_PROTO_HEADER}"
)

add_library(tsime_ipc STATIC ${TSIME_NATIVE_SOURCES})
target_include_directories(tsime_ipc
  PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/native
    "${TSIME_GENERATED}"
    ${PROTOBUF_INCLUDE_DIRS}
)
target_link_libraries(tsime_ipc PUBLIC protobuf::libprotobuf)
target_compile_options(tsime_ipc PRIVATE ${PROTOBUF_CFLAGS_OTHER})

add_executable(tsime_frame_smoke native/frame_smoke.cpp)
target_link_libraries(tsime_frame_smoke PRIVATE tsime_ipc)
