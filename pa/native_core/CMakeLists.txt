cmake_minimum_required(VERSION 3.22)
project(pa_native_core LANGUAGES C CXX)
include(CTest)

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_library(pa_native_core SHARED
  src/api/pa_api.cpp
  src/audio/audio_capture.cpp
  src/audio/audio_ring_buffer.cpp
  src/audio/vad.cpp
  src/learning/experience_store.cpp
  src/learning/learning_manager.cpp
  src/learning/basic_knowledge.cpp
  src/llm/llm_engine.cpp
  src/llm/prompt_context.cpp
  src/pipeline/voice_pipeline.cpp
  src/stt/lang_detect.cpp
  src/stt/stt_engine.cpp
  src/tts/tts_engine.cpp
  src/tts/tts_streamer.cpp
  src/wakeword/wakeword_engine.cpp
)

target_include_directories(pa_native_core
  PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}/src/api
    ${CMAKE_CURRENT_SOURCE_DIR}/src/audio
    ${CMAKE_CURRENT_SOURCE_DIR}/src/learning
    ${CMAKE_CURRENT_SOURCE_DIR}/src/llm
    ${CMAKE_CURRENT_SOURCE_DIR}/src/pipeline
    ${CMAKE_CURRENT_SOURCE_DIR}/src/stt
    ${CMAKE_CURRENT_SOURCE_DIR}/src/tts
    ${CMAKE_CURRENT_SOURCE_DIR}/src/wakeword
)

if(BUILD_TESTING)
  add_executable(pa_pr2_audio_tests
    tests/pr2_audio_vad_voice_pipeline_test.cpp
  )
  target_link_libraries(pa_pr2_audio_tests PRIVATE pa_native_core)
  add_test(NAME pa_pr2_audio_tests COMMAND pa_pr2_audio_tests)

  add_executable(pa_api_hooks_tests
    tests/pa_api_hooks_test.cpp
  )
  target_link_libraries(pa_api_hooks_tests PRIVATE pa_native_core)
  add_test(NAME pa_api_hooks_tests COMMAND pa_api_hooks_tests)

  add_executable(pa_stt_engine_tests
    tests/stt_engine_test.cpp
  )
  target_link_libraries(pa_stt_engine_tests PRIVATE pa_native_core)
  add_test(NAME pa_stt_engine_tests COMMAND pa_stt_engine_tests)

  add_executable(pa_tts_engine_tests
    tests/tts_engine_test.cpp
  )
  target_link_libraries(pa_tts_engine_tests PRIVATE pa_native_core)
  add_test(NAME pa_tts_engine_tests COMMAND pa_tts_engine_tests)

  add_executable(pa_basic_knowledge_tests
    tests/basic_knowledge_test.cpp
  )
  target_link_libraries(pa_basic_knowledge_tests PRIVATE pa_native_core)
  add_test(NAME pa_basic_knowledge_tests COMMAND pa_basic_knowledge_tests)
endif()
