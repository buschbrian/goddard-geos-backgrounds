add_library(geosdata STATIC src/HomeValues.h src/HomeValues.cpp src/Flight.cpp
  src/Engine.h src/StatsCache.h src/Events.h src/Updater.h src/Daylight.h src/Daylight.cpp src/Engine.cpp src/Events.cpp src/FieldStore.cpp src/MotionCache.cpp src/NASAFeed.cpp src/StatsCache.cpp src/Track.cpp src/Updater.cpp
  src/Look.cpp src/ModelStep.cpp src/Species.cpp)
target_include_directories(geosdata PUBLIC src)
target_link_libraries(geosdata PUBLIC saltcore Qt6::Core Qt6::Gui Qt6::Network)

foreach(name steps fields engine visits updater events reference)
  add_executable(data_${name} tests/data_${name}.cpp tests/data_help.h)
  target_link_libraries(data_${name} PRIVATE geosdata Qt6::Test)
  add_test(NAME data_${name} COMMAND data_${name})
endforeach()
