# Lumen 自带的 linux-dmabuf 客户端缓冲插件：基于 QtWayland 6.10.2 源码，补上协议 v4 的 feedback。
# 不依赖 Qt6Quick 的 CMake 配置：直接用已装的 QtWaylandCompositor 头文件和库。
cmake_minimum_required(VERSION 3.16)
project(lumen_dmabuf LANGUAGES C CXX)
set(CMAKE_AUTOMOC ON)
set(CMAKE_CXX_STANDARD 17)
find_package(Qt6 REQUIRED COMPONENTS Core Gui OpenGL WaylandScannerTools CorePrivate GuiPrivate)
find_package(PkgConfig REQUIRED)
pkg_check_modules(DRM REQUIRED IMPORTED_TARGET libdrm)
pkg_check_modules(EGLPC REQUIRED IMPORTED_TARGET egl)
pkg_check_modules(WLS REQUIRED IMPORTED_TARGET wayland-server)
get_target_property(QT_CORE_INCS Qt6::Core INTERFACE_INCLUDE_DIRECTORIES)
list(GET QT_CORE_INCS 0 QT_CORE_INC0)
if(QT_CORE_INC0 MATCHES "/QtCore$")
    get_filename_component(QTINC "${QT_CORE_INC0}" DIRECTORY)
else()
    set(QTINC "${QT_CORE_INC0}")
endif()
find_library(QT6_WAYLAND_COMPOSITOR NAMES Qt6WaylandCompositor
    HINTS "/usr/lib/${CMAKE_LIBRARY_ARCHITECTURE}" "/usr/lib64" "/usr/lib")
if(NOT QT6_WAYLAND_COMPOSITOR)
    message(FATAL_ERROR "找不到 libQt6WaylandCompositor")
endif()
add_library(lumen_dmabuf MODULE main.cpp linuxdmabuf.cpp linuxdmabufclientbufferintegration.cpp)
set_target_properties(lumen_dmabuf PROPERTIES OUTPUT_NAME qt-wayland-compositor-linux-dmabuf-v1 PREFIX lib)
target_compile_definitions(lumen_dmabuf PRIVATE QT_PLUGIN QT_SHARED)
target_include_directories(lumen_dmabuf PRIVATE ${CMAKE_CURRENT_SOURCE_DIR} ${CMAKE_CURRENT_SOURCE_DIR}/stub
    ${QTINC}/QtWaylandCompositor ${QTINC}/QtWaylandCompositor/${Qt6_VERSION} ${QTINC}/QtWaylandCompositor/${Qt6_VERSION}/QtWaylandCompositor)
target_link_libraries(lumen_dmabuf PRIVATE Qt6::CorePrivate Qt6::GuiPrivate Qt6::OpenGL
    ${QT6_WAYLAND_COMPOSITOR} PkgConfig::DRM PkgConfig::EGLPC PkgConfig::WLS)
qt6_generate_wayland_protocol_server_sources(lumen_dmabuf PRIVATE_CODE FILES
    ${CMAKE_CURRENT_SOURCE_DIR}/linux-dmabuf-unstable-v1.xml)
