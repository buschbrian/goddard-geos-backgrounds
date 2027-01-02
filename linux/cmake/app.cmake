find_package(Qt6 6.8 REQUIRED COMPONENTS DBus)
find_package(PkgConfig REQUIRED)
pkg_check_modules(WAYLAND REQUIRED IMPORTED_TARGET wayland-client)
include(GNUInstallDirs)

add_library(geosapp STATIC
  src/App.cpp src/App.h src/Control.cpp src/Control.h src/Desktop.cpp src/Desktop.h src/LayerState.cpp src/LayerState.h
  src/Power.cpp src/Power.h src/Settings.cpp src/Settings.h src/Snapshot.cpp src/Snapshot.h src/Wallpaper.cpp src/Wallpaper.h)
set_target_properties(geosapp PROPERTIES AUTOMOC ON)
target_link_libraries(geosapp PUBLIC geosdata geosglobe geosscreen geosoverlays Qt6::Quick Qt6::DBus LayerShellQt::Interface)

add_executable(geos-visualization-background src/main.cpp)
target_link_libraries(geos-visualization-background PRIVATE geosapp PkgConfig::WAYLAND)
file(RELATIVE_PATH omarchy_setup ${CMAKE_INSTALL_FULL_BINDIR} ${CMAKE_INSTALL_FULL_DATADIR}/geos-visualization-background/omarchy/setup)
target_compile_definitions(geos-visualization-background PRIVATE VERSION="${PROJECT_VERSION}" OMARCHY_SETUP="${omarchy_setup}")

add_executable(app_test tests/app_test.cpp)
set_target_properties(app_test PROPERTIES AUTOMOC ON)
target_link_libraries(app_test PRIVATE geosapp Qt6::Test)
target_compile_definitions(app_test PRIVATE SOURCE="${CMAKE_CURRENT_SOURCE_DIR}" PROGRAM="$<TARGET_FILE:geos-visualization-background>")
add_dependencies(app_test geos-visualization-background)
add_test(NAME app COMMAND app_test)
set_tests_properties(app PROPERTIES ENVIRONMENT QT_QPA_PLATFORM=offscreen)
# These need a shell, and the last one a headless sway. Each skips, with exit code 77, where its tools are missing.
foreach(name IN ITEMS omarchy desktop)
  add_test(NAME ${name} COMMAND bash ${CMAKE_CURRENT_SOURCE_DIR}/tests/${name}_test.sh $<TARGET_FILE:geos-visualization-background>)
  set_tests_properties(${name} PROPERTIES SKIP_RETURN_CODE 77 RUN_SERIAL ON)
endforeach()
# A still of an empty globe, which needs Vulkan but no desktop.
add_test(NAME still COMMAND geos-visualization-background --snapshot still.png 640x400@1.5 0.5 no-fields)
