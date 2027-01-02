cmake_minimum_required(VERSION 3.24)
project(geos-visualization-background VERSION 0.1.0 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()
add_compile_options(-Wall -Wextra)

find_package(Qt6 6.8 REQUIRED COMPONENTS Core Gui GuiPrivate Network Qml Quick QuickPrivate ShaderTools Test)
find_package(LayerShellQt REQUIRED)
find_package(ZLIB REQUIRED)
qt_standard_project_setup(REQUIRES 6.8)

# The same C++ as the Mac app: decoding, colors, motion and statistics.
add_library(saltcore STATIC
  ../Sources/SaltCore/Field.cpp ../Sources/SaltCore/Layers.cpp ../Sources/SaltCore/Motion.cpp ../Sources/SaltCore/Pack.cpp ../Sources/SaltCore/Stats.cpp)
target_include_directories(saltcore PUBLIC ../Sources/SaltCore/include ../Sources/SaltCore)
target_link_libraries(saltcore PRIVATE ZLIB::ZLIB)

enable_testing()
# Each part lists its own files, so that parts can be worked on side by side.
include(cmake/data.cmake OPTIONAL)      # library geosdata: fields, downloads, loop timing. Qt Core and Network only
include(cmake/globe.cmake OPTIONAL)     # library geosglobe: the renderer and the GlobeItem QML type
include(cmake/screen.cmake OPTIONAL)    # library geosscreen: layout, panels, labels, legend
include(cmake/overlays.cmake OPTIONAL)  # library geosoverlays: city names, storms and wildfires
include(cmake/app.cmake OPTIONAL)       # the program: windows, settings, commands, stills
include(cmake/packaging.cmake OPTIONAL)
