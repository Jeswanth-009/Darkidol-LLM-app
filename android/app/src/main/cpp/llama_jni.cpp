#include <jni.h>
#include <android/log.h>
#include <string>
#include <vector>
#include <atomic>
#include <chrono>
#include <cstdlib>

#include "llama.h"

#define LOG_TAG "LlamaJNI"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, LOG_TAG, __VA_ARGS__)
#define LOGD(...) __android_log_print(ANDROID_LOG_DEBUG, LOG_TAG, __VA_ARGS__)

// Global state
static llama_model* g_model = nullptr;
static const llama_vocab* g_vocab = nullptr;
static llama_context* g_ctx = nullptr;
static std::atomic<bool> g_stop_generation{false};
static JavaVM* g_jvm = nullptr;
static jobject g_bridge_obj = nullptr;
static jmethodID g_onToken_method = nullptr;
static jmethodID g_onFirstToken_method = nullptr;
static jmethodID g_onComplete_method = nullptr;
static jmethodID g_onError_method = nullptr;

// Stop tokens for Llama 3.1
static std::vector<std::string> g_stop_tokens = {
    "<|eot_id|>",
    "<|end_of_text|>",
    "<|start_header_id|>"
};

// Helper to get JNI env for current thread
static JNIEnv* getEnv() {
    JNIEnv* env = nullptr;
    if (g_jvm != nullptr) {
        int status = g_jvm->GetEnv((void**)&env, JNI_VERSION_1_6);
        if (status == JNI_EDETACHED) {
            g_jvm->AttachCurrentThread(&env, nullptr);
        }
    }
    return env;
}

// Callback to send token to Kotlin
static void sendToken(const std::string& token) {
    JNIEnv* env = getEnv();
    if (env && g_bridge_obj && g_onToken_method) {
        jstring jtoken = env->NewStringUTF(token.c_str());
        env->CallVoidMethod(g_bridge_obj, g_onToken_method, jtoken);
        env->DeleteLocalRef(jtoken);
    }
}

// Callback to send first token timing
static void sendFirstToken(long ms) {
    JNIEnv* env = getEnv();
    if (env && g_bridge_obj && g_onFirstToken_method) {
        env->CallVoidMethod(g_bridge_obj, g_onFirstToken_method, (jlong)ms);
    }
}

// Callback to send completion
static void sendComplete(int tokens, long totalMs, float tps) {
    JNIEnv* env = getEnv();
    if (env && g_bridge_obj && g_onComplete_method) {
        env->CallVoidMethod(g_bridge_obj, g_onComplete_method, 
                           (jint)tokens, (jlong)totalMs, (jfloat)tps);
    }
}

// Callback to send error
static void sendError(const std::string& message) {
    JNIEnv* env = getEnv();
    if (env && g_bridge_obj && g_onError_method) {
        jstring jmessage = env->NewStringUTF(message.c_str());
        env->CallVoidMethod(g_bridge_obj, g_onError_method, jmessage);
        env->DeleteLocalRef(jmessage);
    }
}

// Check if text ends with any stop token
static bool containsStopToken(const std::string& text) {
    for (const auto& stop : g_stop_tokens) {
        if (text.length() >= stop.length()) {
            if (text.rfind(stop) != std::string::npos) {
                return true;
            }
        }
    }
    return false;
}

// Truncate text at stop token
static std::string truncateAtStopToken(const std::string& text) {
    size_t minPos = std::string::npos;
    for (const auto& stop : g_stop_tokens) {
        size_t pos = text.find(stop);
        if (pos != std::string::npos && (minPos == std::string::npos || pos < minPos)) {
            minPos = pos;
        }
    }
    if (minPos != std::string::npos) {
        return text.substr(0, minPos);
    }
    return text;
}

extern "C" {

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM* vm, void* reserved) {
    g_jvm = vm;
    LOGI("JNI_OnLoad: llama.cpp JNI bridge loaded");
    return JNI_VERSION_1_6;
}

JNIEXPORT void JNICALL JNI_OnUnload(JavaVM* vm, void* reserved) {
    // Cleanup
    if (g_ctx) {
        llama_free(g_ctx);
        g_ctx = nullptr;
    }
    g_vocab = nullptr;
    if (g_model) {
        llama_model_free(g_model);
        g_model = nullptr;
    }
    
    JNIEnv* env = getEnv();
    if (env && g_bridge_obj) {
        env->DeleteGlobalRef(g_bridge_obj);
        g_bridge_obj = nullptr;
    }
    
    g_jvm = nullptr;
    LOGI("JNI_OnUnload: llama.cpp JNI bridge unloaded");
}

JNIEXPORT jboolean JNICALL
Java_com_master_darkidol_LlamaBridge_nativeInit(
    JNIEnv* env,
    jobject thiz,
    jstring modelPath,
    jint contextSize,
    jint threads,
    jint seed,
    jstring mmprojPath
) {
    LOGI("nativeInit: Starting model initialization");
    
    // Store bridge object reference for callbacks
    if (g_bridge_obj) {
        env->DeleteGlobalRef(g_bridge_obj);
    }
    g_bridge_obj = env->NewGlobalRef(thiz);
    
    // Get callback methods
    jclass bridgeClass = env->GetObjectClass(thiz);
    g_onToken_method = env->GetMethodID(bridgeClass, "onToken", "(Ljava/lang/String;)V");
    g_onFirstToken_method = env->GetMethodID(bridgeClass, "onFirstToken", "(J)V");
    g_onComplete_method = env->GetMethodID(bridgeClass, "onComplete", "(IJF)V");
    g_onError_method = env->GetMethodID(bridgeClass, "onError", "(Ljava/lang/String;)V");
    
    // Free existing model if any
    if (g_ctx) {
        llama_free(g_ctx);
        g_ctx = nullptr;
    }
    g_vocab = nullptr;
    if (g_model) {
        llama_model_free(g_model);
        g_model = nullptr;
    }
    
    // Get model path
    const char* pathStr = env->GetStringUTFChars(modelPath, nullptr);
    std::string modelPathStr(pathStr);
    env->ReleaseStringUTFChars(modelPath, pathStr);
    
    LOGI("nativeInit: Loading model from %s", modelPathStr.c_str());
    LOGI("nativeInit: context=%d, threads=%d, seed=%d", contextSize, threads, seed);
    
    // Initialize llama backend
    llama_backend_init();
    
    // Model params - optimized for memory efficiency
    llama_model_params model_params = llama_model_default_params();
    model_params.n_gpu_layers = 0;  // CPU only for now
    model_params.use_mmap = true;   // Memory-map the model file for efficiency
    model_params.use_mlock = false; // Don't lock in RAM (allows OS to swap if needed)
    
    // Load model
    g_model = llama_model_load_from_file(modelPathStr.c_str(), model_params);
    if (!g_model) {
        LOGE("nativeInit: Failed to load model");
        sendError("Failed to load model from file");
        return JNI_FALSE;
    }

    g_vocab = llama_model_get_vocab(g_model);
    
    LOGI("nativeInit: Model loaded successfully");
    
    // Context params - minimum memory footprint
    llama_context_params ctx_params = llama_context_default_params();
    ctx_params.n_ctx = contextSize;
    ctx_params.n_threads = threads;
    ctx_params.n_threads_batch = threads;
    ctx_params.n_batch = 512;  // Must be >= max prompt tokens to avoid crash
    ctx_params.n_ubatch = 512; // Same as n_batch
    ctx_params.no_perf = true;
    
    LOGI("nativeInit: n_ctx=%d, n_batch=512, threads=%d", contextSize, threads);
    
    // Create context
    g_ctx = llama_init_from_model(g_model, ctx_params);
    if (!g_ctx) {
        LOGE("nativeInit: Failed to create context");
        g_vocab = nullptr;
        llama_model_free(g_model);
        g_model = nullptr;
        sendError("Failed to create context");
        return JNI_FALSE;
    }
    
    LOGI("nativeInit: Context created successfully");
    return JNI_TRUE;
}

JNIEXPORT jboolean JNICALL
Java_com_master_darkidol_LlamaBridge_nativeStartText(
    JNIEnv* env,
    jobject thiz,
    jstring prompt,
    jfloat temperature,
    jfloat topP,
    jfloat repeatPenalty,
    jint maxTokens
) {
    if (!g_model || !g_ctx) {
        sendError("Model not initialized");
        return JNI_FALSE;
    }
    
    g_stop_generation.store(false);
    
    // Get prompt string
    const char* promptStr = env->GetStringUTFChars(prompt, nullptr);
    std::string promptCpp(promptStr);
    env->ReleaseStringUTFChars(prompt, promptStr);
    
    LOGI("nativeStartText: Starting generation with %zu chars", promptCpp.length());
    LOGD("nativeStartText: temp=%.2f, top_p=%.2f, repeat=%.2f, max=%d", 
         temperature, topP, repeatPenalty, maxTokens);
    
    if (!g_vocab) {
        LOGE("nativeStartText: Vocab not available");
        sendError("Vocab not initialized");
        return JNI_FALSE;
    }

    // Tokenize prompt
    std::vector<llama_token> tokens(promptCpp.length() + 256);
    int n_tokens = llama_tokenize(
        g_vocab,
        promptCpp.c_str(),
        promptCpp.length(),
        tokens.data(),
        tokens.size(),
        true,   // add_special (BOS)
        false   // parse_special
    );
    
    if (n_tokens < 0) {
        LOGE("nativeStartText: Tokenization failed");
        sendError("Failed to tokenize prompt");
        return JNI_FALSE;
    }
    
    tokens.resize(n_tokens);
    LOGI("nativeStartText: Tokenized to %d tokens", n_tokens);
    
    // Check context size
    int n_ctx = llama_n_ctx(g_ctx);
    if (n_tokens > n_ctx - 4) {
        LOGE("nativeStartText: Prompt too long (%d tokens, max %d)", n_tokens, n_ctx - 4);
        sendError("Prompt too long for context size");
        return JNI_FALSE;
    }
    
    // Get batch size from context
    int n_batch = llama_n_batch(g_ctx);
    LOGI("nativeStartText: n_batch=%d", n_batch);
    
    // Evaluate prompt - process in chunks if larger than n_batch
    auto start_time = std::chrono::high_resolution_clock::now();
    
    for (int i = 0; i < n_tokens; i += n_batch) {
        int n_eval = std::min(n_batch, n_tokens - i);
        llama_batch batch = llama_batch_get_one(tokens.data() + i, n_eval);
        
        if (llama_decode(g_ctx, batch) != 0) {
            LOGE("nativeStartText: Failed to evaluate prompt chunk at %d", i);
            sendError("Failed to evaluate prompt");
            return JNI_FALSE;
        }
        
        if (g_stop_generation.load()) {
            LOGI("nativeStartText: Generation stopped during prompt eval");
            return JNI_TRUE;
        }
    }
    // Note: Do NOT call llama_batch_free on batches from llama_batch_get_one
    
    // Sampling setup
    int n_generated = 0;
    std::string full_response;
    bool first_token_sent = false;
    
    // Sampling parameters
    const int top_k = 40;
    const float min_p = 0.05f;
    const int penalty_last_n = 64;

    auto sparams = llama_sampler_chain_default_params();
    llama_sampler* sampler = llama_sampler_chain_init(sparams);
    if (!sampler) {
        LOGE("nativeStartText: Failed to init sampler chain");
        sendError("Failed to init sampler");
        return JNI_FALSE;
    }

    if (top_k > 0) {
        llama_sampler_chain_add(sampler, llama_sampler_init_top_k(top_k));
    }
    llama_sampler_chain_add(sampler, llama_sampler_init_top_p(topP, 1));
    llama_sampler_chain_add(sampler, llama_sampler_init_min_p(min_p, 1));
    llama_sampler_chain_add(sampler, llama_sampler_init_temp(temperature));
    llama_sampler_chain_add(sampler, llama_sampler_init_penalties(
        penalty_last_n,
        repeatPenalty,
        0.0f,
        0.0f));

    const uint32_t rng_seed = LLAMA_DEFAULT_SEED;
    llama_sampler_chain_add(sampler, llama_sampler_init_dist(rng_seed));

    // Prime sampler with prompt history for repetition penalties
    for (const auto& t : tokens) {
        llama_sampler_accept(sampler, t);
    }
    
    // Generation loop
    while (n_generated < maxTokens && !g_stop_generation.load()) {
        // Sample next token
        // Apply sampler chain
        llama_token new_token_id = llama_sampler_sample(sampler, g_ctx, -1);
        
        // Check for EOS
        if (llama_vocab_is_eog(g_vocab, new_token_id)) {
            LOGI("nativeStartText: EOS token received");
            break;
        }
        
        // Convert token to text
        char buf[256];
        int n = llama_token_to_piece(g_vocab, new_token_id, buf, sizeof(buf), 0, false);
        if (n < 0) {
            n = 0;
        }
        std::string token_str(buf, n);
        
        // Send first token timing
        if (!first_token_sent) {
            auto first_token_time = std::chrono::high_resolution_clock::now();
            auto ttft = std::chrono::duration_cast<std::chrono::milliseconds>(
                first_token_time - start_time
            ).count();
            sendFirstToken(ttft);
            first_token_sent = true;
            LOGI("nativeStartText: Time to first token: %lldms", (long long) ttft);
        }
        
        // Send token to callback
        sendToken(token_str);
        full_response += token_str;
        n_generated++;
        
        // Check for stop tokens
        if (containsStopToken(full_response)) {
            LOGI("nativeStartText: Stop token detected");
            full_response = truncateAtStopToken(full_response);
            break;
        }
        
        // Add token to context
        tokens.push_back(new_token_id);

        // Update sampler state for penalties
        llama_sampler_accept(sampler, new_token_id);
        
        // Evaluate the new token - llama_batch_get_one returns lightweight wrapper
        llama_batch single_batch = llama_batch_get_one(&new_token_id, 1);
        // No need to set logits - get_one already handles this

        if (llama_decode(g_ctx, single_batch) != 0) {
            LOGE("nativeStartText: Failed to evaluate token");
            break;
        }
        // Note: Do NOT call llama_batch_free on batches from llama_batch_get_one
    }
    
    // Calculate stats
    auto end_time = std::chrono::high_resolution_clock::now();
    auto total_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
        end_time - start_time
    ).count();
    
    float tps = (total_ms > 0) ? (n_generated * 1000.0f / total_ms) : 0.0f;
    
        LOGI("nativeStartText: Generated %d tokens in %lldms (%.2f t/s)", 
            n_generated, (long long) total_ms, tps);
    
    sendComplete(n_generated, total_ms, tps);

    llama_sampler_free(sampler);
    
    return JNI_TRUE;
}

JNIEXPORT jboolean JNICALL
Java_com_master_darkidol_LlamaBridge_nativeStartVision(
    JNIEnv* env,
    jobject thiz,
    jstring prompt,
    jstring imagePath,
    jfloat temperature,
    jfloat topP,
    jfloat repeatPenalty,
    jint maxTokens
) {
    // Vision mode requires llava integration which is complex
    // For now, just call the text generation with a note
    LOGI("nativeStartVision: Vision mode not implemented, falling back to text");
    sendError("Vision mode requires llava integration - not yet implemented");
    return JNI_FALSE;
}

JNIEXPORT void JNICALL
Java_com_master_darkidol_LlamaBridge_nativeStop(
    JNIEnv* env,
    jobject thiz
) {
    LOGI("nativeStop: Stopping generation");
    g_stop_generation.store(true);
}

JNIEXPORT void JNICALL
Java_com_master_darkidol_LlamaBridge_nativeFree(
    JNIEnv* env,
    jobject thiz
) {
    LOGI("nativeFree: Freeing resources");
    
    g_stop_generation.store(true);
    
    if (g_ctx) {
        llama_free(g_ctx);
        g_ctx = nullptr;
    }
    
    if (g_model) {
        llama_model_free(g_model);
        g_model = nullptr;
    }
    g_vocab = nullptr;
    
    llama_backend_free();
    LOGI("nativeFree: Resources freed");
}

} // extern "C"
