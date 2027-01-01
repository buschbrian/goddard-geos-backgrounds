add_library(geosdata STATIC
  src/Engine.h src/StatsCache.h src/Events.h
  src/Look.cpp src/ModelStep.cpp src/Species.cpp)
target_include_directories(geosdata PUBLIC src)
target_link_libraries(geosdata PUBLIC saltcore Qt6::Core Qt6::Gui Qt6::Network)
