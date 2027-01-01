add_library(geosoverlays STATIC
  src/NameArt.cpp src/Names.cpp src/PlacesItem.cpp)
target_include_directories(geosoverlays PUBLIC src)
target_link_libraries(geosoverlays PUBLIC geosdata Qt6::Quick)
set_target_properties(geosoverlays PROPERTIES AUTOMOC ON)

# geosscreen places the globe. Until it is there, the tests carry a copy of that one part.
add_library(overlaystest INTERFACE)
target_link_libraries(overlaystest INTERFACE geosoverlays Qt6::Test)
if(TARGET geosscreen)
  target_link_libraries(geosoverlays PUBLIC geosscreen)
else()
  target_sources(overlaystest INTERFACE ${CMAKE_CURRENT_SOURCE_DIR}/tests/overlays_layout.cpp)
endif()

foreach(test places events)
  add_executable(overlays_${test} tests/overlays_${test}.cpp)
  set_target_properties(overlays_${test} PROPERTIES AUTOMOC ON)
  target_link_libraries(overlays_${test} PRIVATE overlaystest)
  add_test(NAME overlays_${test} COMMAND overlays_${test})
  set_tests_properties(overlays_${test} PROPERTIES ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_QUICK_BACKEND=software")
endforeach()

add_executable(overlays_pictures tests/overlays_pictures.cpp)
target_link_libraries(overlays_pictures PRIVATE overlaystest)
