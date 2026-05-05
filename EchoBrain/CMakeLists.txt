cmake_minimum_required(VERSION 3.20)
project(EchoBrain LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_library(EchoBrain STATIC
    src/memory.cpp
    src/villager.cpp
    src/cheap_brain.cpp
    src/local_deep_brain.cpp
    src/simulation.cpp
)
target_include_directories(EchoBrain PUBLIC include)

if(MSVC)
    target_compile_options(EchoBrain PRIVATE /W4 /permissive-)
else()
    target_compile_options(EchoBrain PRIVATE -Wall -Wextra -Wpedantic)
endif()

enable_testing()
add_executable(EchoBrainSmoke tests/smoke.cpp)
target_link_libraries(EchoBrainSmoke PRIVATE EchoBrain)
add_test(NAME smoke COMMAND EchoBrainSmoke)

add_executable(echo tools/repl.cpp)
target_link_libraries(echo PRIVATE EchoBrain)
