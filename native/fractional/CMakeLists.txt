# wp_fractional_scale_v1：告诉应用“这个窗口的缩放是多少”（GNOME/KDE 都有，QtWayland 6.10 没有）。
# Chromium / Electron（Claude、VS Code…）没有它会画出两倍大的画面、只露出左上角。
# 编成普通共享库，Lumen 启动时用 ctypes 调 lumen_fractional_scale_init(compositor 指针, 缩放×120)。
cmake_minimum_required(VERSION 3.16)
project(lumen_fractional LANGUAGES C CXX)
set(CMAKE_CXX_STANDARD 17)
find_package(Qt6 REQUIRED COMPONENTS Core Gui WaylandScannerTools)
find_package(PkgConfig REQUIRED)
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
add_library(lumen_fractional SHARED fractional.cpp)
target_include_directories(lumen_fractional PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/../dmabuf/stub
    ${QTINC}/QtWaylandCompositor)
target_link_libraries(lumen_fractional PRIVATE Qt6::Core Qt6::Gui
    ${QT6_WAYLAND_COMPOSITOR} PkgConfig::WLS)
qt6_generate_wayland_protocol_server_sources(lumen_fractional FILES
    ${CMAKE_CURRENT_SOURCE_DIR}/fractional-scale-v1.xml)
