cmake_minimum_required(VERSION 3.22)
project(thermion_scheduling_tests LANGUAGES CXX)

if(MSVC)
  add_compile_options(/EHs-c-)
  add_compile_definitions(_HAS_EXCEPTIONS=0)
else()
  add_compile_options("$<$<COMPILE_LANGUAGE:CXX>:-fno-exceptions>")
endif()

find_package(Threads REQUIRED)
add_library(upload_lifetime_fixture SHARED upload_lifetime_fixture.cpp)
target_compile_features(upload_lifetime_fixture PRIVATE cxx_std_17)
target_link_libraries(upload_lifetime_fixture PRIVATE Threads::Threads)
add_executable(scheduling_test
    scheduling_test.cpp
    ../../src/rendering/FrameScheduler.cpp)
target_compile_features(scheduling_test PRIVATE cxx_std_17)
target_include_directories(scheduling_test PRIVATE ../../include)
target_link_libraries(scheduling_test PRIVATE Threads::Threads)
if(APPLE)
    target_link_libraries(scheduling_test PRIVATE "-framework CoreVideo")
endif()
if(WIN32)
    target_link_libraries(scheduling_test PRIVATE dxgi)
endif()
enable_testing()
add_test(NAME scheduling COMMAND scheduling_test)
set_tests_properties(scheduling PROPERTIES TIMEOUT 30)

add_executable(morph_range_test morph_range_test.cpp)
target_compile_features(morph_range_test PRIVATE cxx_std_17)
target_include_directories(morph_range_test PRIVATE ../../include)
add_test(NAME morph_ranges COMMAND morph_range_test)

add_executable(worker_queue_test
    worker_queue_test.cpp
    ../../src/rendering/NativeJobThread.cpp)
target_compile_features(worker_queue_test PRIVATE cxx_std_17)
target_include_directories(worker_queue_test PRIVATE ../../include)
target_link_libraries(worker_queue_test PRIVATE Threads::Threads)
add_test(NAME worker_queue COMMAND worker_queue_test)
set_tests_properties(worker_queue PROPERTIES TIMEOUT 30)

# Production stays exception-free. Also exercise stack unwinding for consumers
# that compile NativeJobThread with exceptions enabled.
if(NOT MSVC)
    add_executable(worker_queue_exceptions_test
        worker_queue_test.cpp
        ../../src/rendering/NativeJobThread.cpp)
    target_compile_features(worker_queue_exceptions_test PRIVATE cxx_std_17)
    target_compile_options(worker_queue_exceptions_test PRIVATE -fexceptions)
    target_include_directories(worker_queue_exceptions_test PRIVATE ../../include)
    target_link_libraries(worker_queue_exceptions_test PRIVATE Threads::Threads)
    add_test(NAME worker_queue_exceptions COMMAND worker_queue_exceptions_test)
    set_tests_properties(worker_queue_exceptions PROPERTIES TIMEOUT 30)
endif()

# Replay the Flutter web pacer through the same gate used by RenderManager::tick.
# Keep standalone native builds usable without the Dart SDK or the Flutter package.
find_program(DART_EXECUTABLE dart)
set(WEB_PACING_TEST "${CMAKE_CURRENT_SOURCE_DIR}/../../../../thermion_flutter/thermion_flutter/test/native/web_frame_pacing.dart")
if(DART_EXECUTABLE AND EXISTS "${WEB_PACING_TEST}")
    add_executable(web_frame_gate web_frame_gate.cpp)
    target_compile_features(web_frame_gate PRIVATE cxx_std_17)
    target_include_directories(web_frame_gate PRIVATE ../../include)
    add_test(NAME web_frame_pacing COMMAND "${DART_EXECUTABLE}" "${WEB_PACING_TEST}" "$<TARGET_FILE:web_frame_gate>")
endif()

# Engine API lock regression: loads a built thermion_dart library at runtime
# (path passed as the first argument), so it needs no Filament headers.
add_executable(engine_api_lock_test engine_api_lock_test.cpp)
target_compile_features(engine_api_lock_test PRIVATE cxx_std_17)
target_include_directories(engine_api_lock_test PRIVATE ../../include)
target_link_libraries(engine_api_lock_test PRIVATE Threads::Threads ${CMAKE_DL_LIBS})
if(THERMION_TEST_LIBRARY)
    add_test(NAME engine_api_lock
        COMMAND engine_api_lock_test "${THERMION_TEST_LIBRARY}" 20)
    set_tests_properties(engine_api_lock PROPERTIES TIMEOUT 90)
endif()

# The registry only uses opaque engine pointers, so this test needs no GPU or Filament SDK.
add_executable(plugin_registry_test plugin_registry_test.cpp ../../src/PluginRegistry.cpp)
target_compile_features(plugin_registry_test PRIVATE cxx_std_17)
target_include_directories(plugin_registry_test PRIVATE ../../include)
target_link_libraries(plugin_registry_test PRIVATE Threads::Threads)
add_test(NAME plugin_registry COMMAND plugin_registry_test)
set_tests_properties(plugin_registry PROPERTIES TIMEOUT 10)

# The manual input-pipeline regression is compiled from sources and must not
# link the shared Thermion library. The test calls
# thermion::plugin::UpdatePlugins (PluginRegistry.cpp), an ordinary C++ symbol
# with no __declspec(dllexport) (only the extern "C" API in c_api/APIExport.h
# is exported), so linking against the library succeeds only by accident on
# macOS and Linux, where unhidden symbols stay visible in the .dylib/.so, and
# fails on Windows with an unresolved external. Compiling PluginRegistry.cpp
# into the executable while still linking the library would not do either: its
# file-static plugin registry would then exist twice, once per image. The
# Filament headers are still needed (the test and the c_api units include
# <filament/Engine.h> and <utils/Entity.h>), hence the include-dir gate.
if(FILAMENT_TEST_INCLUDE_DIR)
    add_executable(input_pipeline_time_test
        input_pipeline_time_test.cpp
        ../../src/transform_pipeline/Pipeline.cpp
        ../../src/transform_pipeline/InputEventManager.cpp
        ../../src/transform_pipeline/MovementIntentCalculator.cpp
        ../../src/c_api/transform_pipeline/TTransformPipeline.cpp
        ../../src/c_api/transform_pipeline/TMovementIntentExecutor.cpp
        ../../src/PluginRegistry.cpp
        ../../src/rendering/NativeJobThread.cpp)
    target_compile_features(input_pipeline_time_test PRIVATE cxx_std_20)
    target_include_directories(input_pipeline_time_test PRIVATE
        ../../include "${FILAMENT_TEST_INCLUDE_DIR}")
    target_link_libraries(input_pipeline_time_test PRIVATE Threads::Threads)
    add_test(NAME input_pipeline_time COMMAND input_pipeline_time_test)
    set_tests_properties(input_pipeline_time PROPERTIES TIMEOUT 10)
endif()

# Optional: regressions that link an existing native Thermion build and
# Filament headers, without creating a GPU context.
if(THERMION_TEST_LIBRARY AND FILAMENT_TEST_INCLUDE_DIR)
    if(WIN32)
        # THERMION_TEST_LIBRARY is the runtime .dll (used by engine_api_lock_test);
        # MSVC link.exe requires the sibling .lib import library instead.
        cmake_path(SET _thermion_test_library_cmake NORMALIZE "${THERMION_TEST_LIBRARY}")
        cmake_path(GET _thermion_test_library_cmake EXTENSION LAST_ONLY _thermion_lib_ext)
        string(TOLOWER "${_thermion_lib_ext}" _thermion_lib_ext)
        set(_thermion_link_library "${_thermion_test_library_cmake}")
        if(_thermion_lib_ext STREQUAL ".dll")
            cmake_path(REPLACE_EXTENSION _thermion_link_library LAST_ONLY ".lib")
            if(NOT EXISTS "${_thermion_link_library}")
                message(FATAL_ERROR
                    "Expected MSVC import library beside ${THERMION_TEST_LIBRARY}: "
                    "${_thermion_link_library} does not exist")
            endif()
        endif()
        cmake_path(GET _thermion_test_library_cmake PARENT_PATH _thermion_dll_dir)
    else()
        set(_thermion_link_library "${THERMION_TEST_LIBRARY}")
    endif()

    add_executable(job_thread_handle_test job_thread_handle_test.cpp)
    target_compile_features(job_thread_handle_test PRIVATE cxx_std_20)
    target_include_directories(job_thread_handle_test PRIVATE
        ../../include "${FILAMENT_TEST_INCLUDE_DIR}")
    if(WIN32)
        target_compile_definitions(job_thread_handle_test PRIVATE IS_DLL)
    endif()
    target_link_libraries(job_thread_handle_test PRIVATE
        Threads::Threads "${_thermion_link_library}")
    add_test(NAME job_thread_handles COMMAND job_thread_handle_test)
    set_tests_properties(job_thread_handles PROPERTIES TIMEOUT 20)
    if(WIN32 AND _thermion_dll_dir)
        set_tests_properties(job_thread_handles PROPERTIES
            ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<SHELL_PATH:${_thermion_dll_dir}>")
    endif()

    # These tests link Filament C++ symbols from the shared Thermion library.
    # The Windows import library only exposes the extern "C" API.
    if(NOT WIN32)
        add_executable(indirect_light_irradiance_test indirect_light_irradiance_test.cpp)
        target_compile_features(indirect_light_irradiance_test PRIVATE cxx_std_20)
        target_include_directories(indirect_light_irradiance_test PRIVATE
            ../../include "${FILAMENT_TEST_INCLUDE_DIR}")
        target_link_libraries(indirect_light_irradiance_test PRIVATE "${_thermion_link_library}")
        add_test(NAME indirect_light_irradiance COMMAND indirect_light_irradiance_test)

        add_executable(render_control_test
            render_control_test.cpp
            ../../src/rendering/RenderManager.cpp
            ../../src/PluginRegistry.cpp)
        target_compile_features(render_control_test PRIVATE cxx_std_20)
        target_include_directories(render_control_test PRIVATE
            ../../include "${FILAMENT_TEST_INCLUDE_DIR}")
        target_link_libraries(render_control_test PRIVATE
            Threads::Threads "${_thermion_link_library}")
        add_test(NAME render_pause_nonblocking COMMAND render_control_test)
        set_tests_properties(render_pause_nonblocking
            PROPERTIES TIMEOUT 10)
    endif()
endif()
