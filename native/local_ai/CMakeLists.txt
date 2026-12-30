cmake_minimum_required(VERSION 3.20)
project(ahd_local_ai VERSION 0.3.0 LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

set(AHD_ENGINE "CORE" CACHE STRING "Build target: CORE, LLAMA, or WHISPER")
set_property(CACHE AHD_ENGINE PROPERTY STRINGS CORE LLAMA WHISPER)
option(AHD_BUILD_TESTS "Build host-side native AI tests" ON)
option(AHD_BUILD_FFI_SHARED "Build shared libraries for Dart FFI packaging" OFF)

if(AHD_BUILD_FFI_SHARED)
  set(AHD_BACKEND_LIBRARY_TYPE SHARED)
else()
  set(AHD_BACKEND_LIBRARY_TYPE STATIC)
endif()

add_library(ahd_local_ai_core STATIC
  src/ahd_event_queue.cpp
  src/ahd_generation_worker.cpp
  src/ahd_audio_pcm_contract.cpp
  src/ahd_sha256.cpp
  src/ahd_utf8_stream.cpp
)
target_include_directories(ahd_local_ai_core PUBLIC include)
target_compile_features(ahd_local_ai_core PUBLIC cxx_std_17)
set_target_properties(ahd_local_ai_core PROPERTIES
  CXX_VISIBILITY_PRESET hidden
  VISIBILITY_INLINES_HIDDEN YES
  POSITION_INDEPENDENT_CODE YES
)

find_package(Threads REQUIRED)
target_link_libraries(ahd_local_ai_core PUBLIC Threads::Threads)

if(MSVC)
  target_compile_options(ahd_local_ai_core PRIVATE /W4 /WX)
else()
  target_compile_options(ahd_local_ai_core PRIVATE -Wall -Wextra -Wpedantic -Werror)
endif()

if(AHD_ENGINE STREQUAL "CORE")
  if(AHD_BUILD_TESTS)
    enable_testing()
    add_executable(ahd_local_ai_core_tests tests/native_ai_core_tests.cpp)
    target_link_libraries(ahd_local_ai_core_tests PRIVATE ahd_local_ai_core)
    target_compile_features(ahd_local_ai_core_tests PRIVATE cxx_std_17)
    if(MSVC)
      target_compile_options(ahd_local_ai_core_tests PRIVATE /W4 /WX)
    else()
      target_compile_options(ahd_local_ai_core_tests PRIVATE -Wall -Wextra -Wpedantic -Werror)
    endif()
    add_test(NAME ahd_local_ai_core_tests COMMAND ahd_local_ai_core_tests)
  endif()

elseif(AHD_ENGINE STREQUAL "LLAMA")
  set(AHD_LLAMA_SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../third_party/llama.cpp" CACHE PATH "Pinned llama.cpp source directory")
  if(NOT EXISTS "${AHD_LLAMA_SOURCE_DIR}/CMakeLists.txt")
    message(FATAL_ERROR "Pinned llama.cpp submodule is missing. Initialize submodules before configuring AHD_ENGINE=LLAMA.")
  endif()

  set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
  set(LLAMA_BUILD_IS_DEV OFF CACHE BOOL "" FORCE)
  set(LLAMA_BUILD_COMMON OFF CACHE BOOL "" FORCE)
  set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
  set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
  set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
  set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
  set(LLAMA_BUILD_APP OFF CACHE BOOL "" FORCE)
  set(LLAMA_BUILD_UI OFF CACHE BOOL "" FORCE)
  set(LLAMA_USE_PREBUILT_UI OFF CACHE BOOL "" FORCE)
  set(LLAMA_CONNECT OFF CACHE BOOL "" FORCE)
  set(LLAMA_OPENSSL OFF CACHE BOOL "" FORCE)
  set(LLAMA_SUBPROCESS OFF CACHE BOOL "" FORCE)
  set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
  set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
  set(GGML_CUDA OFF CACHE BOOL "" FORCE)
  set(GGML_METAL OFF CACHE BOOL "" FORCE)
  set(GGML_VULKAN OFF CACHE BOOL "" FORCE)
  set(GGML_RPC OFF CACHE BOOL "" FORCE)
  set(GGML_SYCL OFF CACHE BOOL "" FORCE)
  set(GGML_CANN OFF CACHE BOOL "" FORCE)
  set(GGML_LLAMAFILE OFF CACHE BOOL "" FORCE)

  add_subdirectory("${AHD_LLAMA_SOURCE_DIR}" "${CMAKE_CURRENT_BINARY_DIR}/llama.cpp" EXCLUDE_FROM_ALL)
  add_library(ahd_llama_backend ${AHD_BACKEND_LIBRARY_TYPE}
    src/ahd_llama_backend.cpp
    src/ahd_llm_c_api.cpp
  )
  target_include_directories(ahd_llama_backend PUBLIC include)
  target_link_libraries(ahd_llama_backend PUBLIC ahd_local_ai_core llama)
  target_compile_features(ahd_llama_backend PUBLIC cxx_std_17)
  if(AHD_BUILD_FFI_SHARED)
    target_compile_definitions(ahd_llama_backend
      PRIVATE AHD_LOCAL_AI_BUILD=1
      PUBLIC AHD_LOCAL_AI_SHARED=1
    )
    set_target_properties(ahd_llama_backend PROPERTIES
      CXX_VISIBILITY_PRESET hidden
      VISIBILITY_INLINES_HIDDEN YES
    )
    install(TARGETS ahd_llama_backend
      RUNTIME DESTINATION bin
      LIBRARY DESTINATION lib
      ARCHIVE DESTINATION lib
    )
  else()
    target_compile_definitions(ahd_llama_backend PRIVATE AHD_LOCAL_AI_BUILD=1)
  endif()
  if(MSVC)
    target_compile_options(ahd_llama_backend PRIVATE /W4 /WX)
  else()
    target_compile_options(ahd_llama_backend PRIVATE -Wall -Wextra -Wpedantic -Werror)
  endif()

  if(AHD_BUILD_TESTS)
    enable_testing()
    add_executable(ahd_llama_adapter_smoke tests/llama_adapter_smoke.cpp)
    target_link_libraries(ahd_llama_adapter_smoke PRIVATE ahd_llama_backend)
    add_test(NAME ahd_llama_adapter_smoke COMMAND ahd_llama_adapter_smoke)

    add_executable(ahd_llama_c_api_smoke tests/llama_c_api_smoke.cpp)
    target_link_libraries(ahd_llama_c_api_smoke PRIVATE ahd_llama_backend)
    add_test(NAME ahd_llama_c_api_smoke COMMAND ahd_llama_c_api_smoke)
  endif()

elseif(AHD_ENGINE STREQUAL "WHISPER")
  set(AHD_WHISPER_SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../third_party/whisper.cpp" CACHE PATH "Pinned whisper.cpp source directory")
  if(NOT EXISTS "${AHD_WHISPER_SOURCE_DIR}/CMakeLists.txt")
    message(FATAL_ERROR "Pinned whisper.cpp submodule is missing. Initialize submodules before configuring AHD_ENGINE=WHISPER.")
  endif()

  set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
  set(WHISPER_BUILD_IS_DEV OFF CACHE BOOL "" FORCE)
  set(WHISPER_BUILD_TESTS OFF CACHE BOOL "" FORCE)
  set(WHISPER_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
  set(WHISPER_BUILD_SERVER OFF CACHE BOOL "" FORCE)
  set(WHISPER_CURL OFF CACHE BOOL "" FORCE)
  set(WHISPER_SDL2 OFF CACHE BOOL "" FORCE)
  set(WHISPER_COREML OFF CACHE BOOL "" FORCE)
  set(WHISPER_OPENVINO OFF CACHE BOOL "" FORCE)
  set(WHISPER_VITISAI OFF CACHE BOOL "" FORCE)
  set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
  set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
  set(GGML_CUDA OFF CACHE BOOL "" FORCE)
  set(GGML_METAL OFF CACHE BOOL "" FORCE)
  set(GGML_VULKAN OFF CACHE BOOL "" FORCE)
  set(GGML_RPC OFF CACHE BOOL "" FORCE)
  set(GGML_SYCL OFF CACHE BOOL "" FORCE)

  add_subdirectory("${AHD_WHISPER_SOURCE_DIR}" "${CMAKE_CURRENT_BINARY_DIR}/whisper.cpp" EXCLUDE_FROM_ALL)
  add_library(ahd_whisper_engine ${AHD_BACKEND_LIBRARY_TYPE}
    src/ahd_whisper_engine.cpp
    src/ahd_whisper_c_api.cpp
  )
  target_include_directories(ahd_whisper_engine PUBLIC include)
  target_link_libraries(ahd_whisper_engine PUBLIC ahd_local_ai_core whisper)
  target_compile_features(ahd_whisper_engine PUBLIC cxx_std_17)
  if(AHD_BUILD_FFI_SHARED)
    target_compile_definitions(ahd_whisper_engine
      PRIVATE AHD_LOCAL_AI_BUILD=1
      PUBLIC AHD_LOCAL_AI_SHARED=1
    )
    set_target_properties(ahd_whisper_engine PROPERTIES
      CXX_VISIBILITY_PRESET hidden
      VISIBILITY_INLINES_HIDDEN YES
    )
    install(TARGETS ahd_whisper_engine
      RUNTIME DESTINATION bin
      LIBRARY DESTINATION lib
      ARCHIVE DESTINATION lib
    )
  else()
    target_compile_definitions(ahd_whisper_engine PRIVATE AHD_LOCAL_AI_BUILD=1)
  endif()
  if(MSVC)
    target_compile_options(ahd_whisper_engine PRIVATE /W4 /WX)
  else()
    target_compile_options(ahd_whisper_engine PRIVATE -Wall -Wextra -Wpedantic -Werror)
  endif()

  if(AHD_BUILD_TESTS)
    enable_testing()
    add_executable(ahd_whisper_adapter_smoke tests/whisper_adapter_smoke.cpp)
    target_link_libraries(ahd_whisper_adapter_smoke PRIVATE ahd_whisper_engine)
    add_test(NAME ahd_whisper_adapter_smoke COMMAND ahd_whisper_adapter_smoke)

    add_executable(ahd_whisper_c_api_smoke tests/whisper_c_api_smoke.cpp)
    target_link_libraries(ahd_whisper_c_api_smoke PRIVATE ahd_whisper_engine)
    add_test(NAME ahd_whisper_c_api_smoke COMMAND ahd_whisper_c_api_smoke)
  endif()

else()
  message(FATAL_ERROR "Unsupported AHD_ENGINE='${AHD_ENGINE}'. Use CORE, LLAMA, or WHISPER.")
endif()
