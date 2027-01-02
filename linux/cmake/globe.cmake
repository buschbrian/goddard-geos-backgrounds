target_sources(saltcore PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/../Sources/SaltCore/Land.cpp)

add_library(geosglobe STATIC
  src/GlobeFrame.cpp src/GlobeFrame.h src/GlobeItem.cpp src/GlobeItem.h src/GlobeRenderer.cpp src/GlobeRenderer.h
  src/GlobeStill.cpp src/GlobeStill.h)
set_target_properties(geosglobe PROPERTIES AUTOMOC ON)
target_include_directories(geosglobe PUBLIC src)
target_link_libraries(geosglobe PUBLIC geosdata saltcore Qt6::Quick Qt6::GuiPrivate)

qt_add_resources(geosglobe globe_pictures PREFIX /globe BASE ${CMAKE_CURRENT_SOURCE_DIR}/../Resources FILES
  ${CMAKE_CURRENT_SOURCE_DIR}/../Resources/black-marble-2016.jpg ${CMAKE_CURRENT_SOURCE_DIR}/../Resources/borders-50m.bin
  ${CMAKE_CURRENT_SOURCE_DIR}/../Resources/land-50m.bin)

# Vulkan, and the first versions of OpenGL and OpenGL ES whose shaders can gather.
set(globe_targets PREFIX /globe GLSL "310es,400" NOHLSL NOMSL)
qt_add_shaders(geosglobe globe_shaders ${globe_targets} FILES shaders/globe.vert shaders/borders.vert shaders/borders.frag)
# One fragment shader for each look and scale. A Day globe has no lights, so it has no globe 0.
foreach(variant IN ITEMS "0;0" "0;1" "0;2" "1;1" "1;2")
  list(GET variant 0 day)
  list(GET variant 1 globe)
  foreach(scale RANGE 3)
    set(name globe_${day}${globe}${scale})
    qt_add_shaders(geosglobe ${name} ${globe_targets} FILES shaders/globe.frag
      OUTPUTS shaders/${name}.frag.qsb DEFINES "DAY=${day}" "GLOBE=${globe}" "SCALE=${scale}" "SUN=0")
    # The Day look has no night.
    if(NOT day)
      qt_add_shaders(geosglobe ${name}_sun ${globe_targets} FILES shaders/globe.frag
        OUTPUTS shaders/${name}_sun.frag.qsb DEFINES "DAY=${day}" "GLOBE=${globe}" "SCALE=${scale}" "SUN=1")
    endif()
  endforeach()
endforeach()

qt_add_executable(globe_test tests/globe_test.cpp)
set_target_properties(globe_test PROPERTIES AUTOMOC ON)
target_link_libraries(globe_test PRIVATE geosglobe Qt6::Test)
# Vulkan needs no display on this platform of Qt's. OpenGL needs a desktop, so a headless one is started where sway is installed.
add_test(NAME globe-vulkan COMMAND globe_test)
set_tests_properties(globe-vulkan PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=vkkhrdisplay")
add_test(NAME globe-desktop COMMAND sh ${CMAKE_CURRENT_SOURCE_DIR}/tests/globe_desktop.sh $<TARGET_FILE:globe_test>)
set_tests_properties(globe-desktop PROPERTIES SKIP_RETURN_CODE 77 ENVIRONMENT "QT_QPA_PLATFORM=wayland;GEOS_BACKENDS=2")
