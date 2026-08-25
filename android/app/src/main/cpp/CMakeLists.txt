cmake_minimum_required(VERSION 3.22.1)

project(llama_jni)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Aggressive optimization flags for ARM64 (no ffast-math - ggml requires non-finite math)
set(CMAKE_C_FLAGS_RELEASE "${CMAKE_C_FLAGS_RELEASE} -O3 -DNDEBUG -march=armv8.2-a+fp16+dotprod")
set(CMAKE_CXX_FLAGS_RELEASE "${CMAKE_CXX_FLAGS_RELEASE} -O3 -DNDEBUG -march=armv8.2-a+fp16+dotprod")

# Enable NEON optimizations
add_compile_definitions(GGML_USE_NEON=1)

# Path to llama.cpp source (cloned from https://github.com/ggml-org/llama.cpp)
set(LLAMA_CPP_DIR ${CMAKE_CURRENT_SOURCE_DIR}/llama.cpp)

if(NOT EXISTS ${LLAMA_CPP_DIR}/CMakeLists.txt)
    message(FATAL_ERROR
"=======================================================================
llama.cpp not found at ${LLAMA_CPP_DIR}

Clone it with:
  cd ${CMAKE_CURRENT_SOURCE_DIR}
  git clone https://github.com/ggml-org/llama.cpp.git
=======================================================================")
endif()

# Use upstream llama.cpp CMake to build all required targets
add_subdirectory(${LLAMA_CPP_DIR} ${CMAKE_CURRENT_BINARY_DIR}/llama_build)

# JNI bridge library (use only public C API)
add_library(llama_jni SHARED
    llama_jni.cpp
)

# Expose public headers
if(EXISTS ${LLAMA_CPP_DIR}/include)
    target_include_directories(llama_jni PUBLIC ${LLAMA_CPP_DIR}/include)
endif()

# Link against upstream llama target (adjust if upstream renames)
target_link_libraries(llama_jni
    llama
    android
    log
)

set_target_properties(llama_jni PROPERTIES
    OUTPUT_NAME "llama_jni"
)
