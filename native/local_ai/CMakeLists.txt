cmake_minimum_required(VERSION 3.20)
project(ahd_local_ai_core VERSION 0.1.0 LANGUAGES CXX)

option(AHD_BUILD_TESTS "Build host-side native AI core tests" ON)
option(AHD_ENABLE_LLAMA "Enable the pinned llama.cpp adapter (not wired in this stage)" OFF)
option(AHD_ENABLE_WHISPER "Enable the pinned whisper.cpp adapter (not wired in this stage)" OFF)

if(AHD_ENABLE_LLAMA OR AHD_ENABLE_WHISPER)
  message(FATAL_ERROR
    "Third-party inference adapters are intentionally not enabled in Stage 27.31.4. "
    "Only the deterministic, dependency-free native core is implemented.")
endif()

add_library(ahd_local_ai_core STATIC
  src/ahd_event_queue.cpp
  src/ahd_generation_worker.cpp
  src/ahd_audio_pcm_contract.cpp
)

target_include_directories(ahd_local_ai_core PUBLIC include)
target_compile_features(ahd_local_ai_core PUBLIC cxx_std_17)
target_compile_definitions(ahd_local_ai_core PRIVATE AHD_LOCAL_AI_BUILD=1)
set_target_properties(ahd_local_ai_core PROPERTIES
  CXX_VISIBILITY_PRESET hidden
  VISIBILITY_INLINES_HIDDEN YES
  POSITION_INDEPENDENT_CODE YES
)

if(MSVC)
  target_compile_options(ahd_local_ai_core PRIVATE /W4 /WX)
else()
  target_compile_options(ahd_local_ai_core PRIVATE
    -Wall -Wextra -Wpedantic -Werror
  )
endif()

if(AHD_BUILD_TESTS)
  enable_testing()
  add_executable(ahd_local_ai_core_tests tests/native_ai_core_tests.cpp)
  target_link_libraries(ahd_local_ai_core_tests PRIVATE ahd_local_ai_core)
  target_compile_features(ahd_local_ai_core_tests PRIVATE cxx_std_17)
  if(MSVC)
    target_compile_options(ahd_local_ai_core_tests PRIVATE /W4 /WX)
  else()
    target_compile_options(ahd_local_ai_core_tests PRIVATE
      -Wall -Wextra -Wpedantic -Werror
    )
  endif()
  add_test(NAME ahd_local_ai_core_tests COMMAND ahd_local_ai_core_tests)
endif()
