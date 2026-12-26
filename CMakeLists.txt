cmake_minimum_required(VERSION 3.16)
if(POLICY CMP0141)
    cmake_policy(SET CMP0141 NEW)
    set(CMAKE_MSVC_DEBUG_INFORMATION_FORMAT "Embedded")
endif()
project(DinoMario LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

option(DINO_ENABLE_ASAN "Enable AddressSanitizer for memory safety verification" OFF)

# Explicit ASCII-relative header dependency tracking for all translation units:
# Under non-ASCII (Chinese) workspace paths, MSVC /showIncludes emits CP936 (GBK) while Ninja expects UTF-8,
# causing Ninja's .ninja_deps to corrupt non-ASCII folder names and miss header edits (stale .obj ODR bugs!).
# Attaching OBJECT_DEPENDS with paths relative to CMAKE_BINARY_DIR writes pure-ASCII ../src/*.hpp edges into build.ninja.
file(GLOB_RECURSE DINO_ALL_HEADERS RELATIVE "${CMAKE_BINARY_DIR}" "${CMAKE_CURRENT_SOURCE_DIR}/src/*.hpp")
if(WIN32)
    set(DINO_PLATFORM_SRC src/platform/win32_platform.cpp)
else()
    set(DINO_PLATFORM_SRC src/platform/posix_platform.cpp)
endif()

set(DINO_ALL_SOURCES
    src/world/level_loader.cpp
    src/physics/physics.cpp
    src/boss/boss_ai.cpp
    src/render/renderer.cpp
    src/audio/audio.cpp
    ${DINO_PLATFORM_SRC}
    src/game/game.cpp
    src/game/main.cpp
    src/tools/level_check.cpp
    src/tools/unit_tests.cpp
    src/tools/boss_sim.cpp
)
set_source_files_properties(${DINO_ALL_SOURCES} PROPERTIES OBJECT_DEPENDS "${DINO_ALL_HEADERS}")

add_library(dino_engine STATIC
    src/world/level_loader.cpp
    src/physics/physics.cpp
    src/boss/boss_ai.cpp
    src/render/renderer.cpp
    src/audio/audio.cpp
    ${DINO_PLATFORM_SRC}
)
target_include_directories(dino_engine PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/src)

if(MSVC)
    target_compile_options(dino_engine PUBLIC /W4 /O2 /Oi /GL- /utf-8 /D_CRT_SECURE_NO_WARNINGS)
    if(DINO_ENABLE_ASAN)
        target_compile_options(dino_engine PUBLIC /fsanitize=address /Z7)
    endif()
else()
    target_compile_options(dino_engine PUBLIC -Wall -Wextra -O2)
    if(DINO_ENABLE_ASAN)
        target_compile_options(dino_engine PUBLIC -fsanitize=address -g)
        target_link_options(dino_engine PUBLIC -fsanitize=address)
    endif()
endif()

if(WIN32)
    target_link_libraries(dino_engine PUBLIC user32 gdi32 opengl32 winmm xinput9_1_0)
endif()

# 1. Playable Game Executable (5 Puzzle Levels + Markov AI Boss Arena)
add_executable(dino_mario
    src/game/game.cpp
    src/game/main.cpp
)
target_link_libraries(dino_mario PRIVATE dino_engine)
if(MSVC)
    set_target_properties(dino_mario PROPERTIES LINK_FLAGS "/SUBSYSTEM:WINDOWS /ENTRY:mainCRTStartup")
endif()

# 2. FR-20 3-Role Level Self-Checker CLI Tool
add_executable(level_check
    src/tools/level_check.cpp
)
target_link_libraries(level_check PRIVATE dino_engine)

# 3. Automated Physics / Puzzle / Boss AI / Zero-Alloc Test Suite
add_executable(unit_tests
    src/game/game.cpp
    src/tools/unit_tests.cpp
)
target_link_libraries(unit_tests PRIVATE dino_engine)

# 4. Item 10: 1000-Match Automated Boss Bot & Deterministic Replay Benchmark
add_executable(boss_sim
    src/tools/boss_sim.cpp
)
target_link_libraries(boss_sim PRIVATE dino_engine)

enable_testing()
add_test(NAME UnitTests COMMAND unit_tests)
add_test(NAME LevelSelfCheck COMMAND level_check "${CMAKE_CURRENT_SOURCE_DIR}/levels")
add_test(NAME BossSim1000 COMMAND boss_sim "${CMAKE_CURRENT_SOURCE_DIR}/levels/level6_boss.txt")
