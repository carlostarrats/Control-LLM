//
// LlamaCppBridge.mm
//
#import "LlamaCppBridge.h"
#import <Foundation/Foundation.h>
#include <string>
#include <strings.h>
#include <vector>
#include <cmath>
#include <atomic>
#include <algorithm>

// If you vendor llama.cpp headers (e.g., llama.h) into Vendor/llama, include them here
// and link against a prebuilt static library (Option A). Otherwise fall back to placeholders.

// Metal shader compilation for first run setup (global variables)
// Written by the first-run shader warm-up on a background thread, read by loads.
static std::atomic<bool> s_metal_compilation_in_progress(false);
static std::atomic<bool> s_metal_compilation_complete(false);
static std::atomic<void*> s_metal_backend(nullptr);
static void bridge_wait_for_metal_compilation(void);

#if __has_include("llama.h")
#include "llama.h"

// Include Metal headers if available
#if __has_include("ggml-metal.h")
#include "ggml-metal.h"
#endif

// MARK: - Secure Memory Clearing Functions

/// Securely clears memory to prevent data leakage
/// - Parameters:
///   - ptr: Pointer to memory to clear
///   - size: Size of memory to clear
void secure_clear_memory(void* ptr, size_t size) {
    if (ptr && size > 0) {
        // Clear memory with zeros
        memset(ptr, 0, size);
        
        // Force memory barrier to ensure clearing is complete
        __asm__ __volatile__("" ::: "memory");
        
        // Additional clearing with pattern to prevent recovery
        memset(ptr, 0xFF, size);
        memset(ptr, 0x00, size);
        memset(ptr, 0xAA, size);
        memset(ptr, 0x00, size);
        
        // Final memory barrier
        __asm__ __volatile__("" ::: "memory");
    }
}

/// Securely clears context memory to prevent conversation data leakage
/// - Parameter ctx: LLM context to clear
void secure_clear_context_memory(struct llama_context* ctx) {
    if (!ctx) return;
    
    // Clear the context's memory pool
    llama_memory_clear(llama_get_memory(ctx), true);
    
    // Force garbage collection
    llama_memory_clear(llama_get_memory(ctx), false);
    
    // Additional security: clear any cached data
    // This is a best-effort approach since we can't access internal llama.cpp structures
    NSLog(@"LlamaCppBridge: Context memory securely cleared");
}

// NOTE: These are simplified glue calls. Configure params as needed.
static struct llama_model* s_model = NULL;
static struct llama_context* s_ctx = NULL;
static bool s_backend_initialized = false;

// CRASH FIX: Add mutex protection for static globals to prevent race conditions
static pthread_mutex_t s_bridge_mutex = PTHREAD_MUTEX_INITIALIZER;

// Cancellation support. Atomic because Swift sets it from any thread while a
// generation reads it on the engine queue (and from llama.cpp's abort callback).
// Swift resets it with llm_bridge_reset_cancellation() right before each
// generation, so a Stop that lands before generation starts is not lost.
static std::atomic<bool> s_generation_cancelled{false};

// Lets llama_decode() bail out of a long prompt evaluation when Stop is pressed.
// llama.cpp only honours this on the CPU backend; on Metal the token loop's own
// check is what stops generation.
static bool bridge_abort_callback(void * data) {
    (void)data;
    return s_generation_cancelled.load();
}

// Markers sent through the stream callback instead of text. LLMService maps each
// one to an error. Keep these in sync with LLMService.BridgeMarker.
static const char * const kMarkerTokenLimit    = "__TOKEN_LIMIT_REACHED__";
static const char * const kMarkerOutOfMemory   = "__MEMORY_ALLOCATION_FAILED__";
static const char * const kMarkerPromptTooLong = "__PROMPT_TOO_LONG__";
static const char * const kMarkerNotLoaded     = "__MODEL_NOT_LOADED__";
static const char * const kMarkerDecodeFailed  = "__DECODE_FAILED__";

// Smallest number of answer tokens worth starting a generation for.
static const int kMinResponseTokens = 32;

// Tokenizes `text` with the given vocab. Returns the token count, or a negative
// value on failure. Caller holds s_bridge_mutex.
static int32_t bridge_tokenize(const struct llama_vocab * vocab, const char * text, std::vector<llama_token> & out) {
    const int32_t len = (int32_t)strlen(text);
    out.resize((size_t)len + 8);
    int32_t n = llama_tokenize(vocab, text, len, out.data(), (int32_t)out.size(), /*add_special*/ true, /*parse_special*/ true);
    if (n < 0) {
        out.resize((size_t)(-n));
        n = llama_tokenize(vocab, text, len, out.data(), (int32_t)out.size(), true, true);
    }
    if (n >= 0) out.resize((size_t)n);
    return n;
}

static inline bool should_skip_token(const struct llama_vocab * vocab, llama_token id) {
    if (!vocab) return false;
    if (llama_vocab_is_control(vocab, id)) return true;
    if (id == llama_vocab_bos(vocab)) return true;
    if (id == llama_vocab_eos(vocab)) return true;
    if (id == llama_vocab_eot(vocab)) return true;
    // Do not skip sep/pad/mask; some quantizations use them as regular pieces
    return false;
}

// True for ASCII-style special tags like <|...|>. Takes the piece as a
// std::string: llama_token_to_piece does not NUL-terminate its buffer, so C
// string functions on that buffer would read past the piece.
static inline bool piece_looks_like_special(const std::string & piece) {
    return piece.find("<|") != std::string::npos && piece.find("|>") != std::string::npos;
}

// The text of `token`, sized to fit (a piece can exceed any fixed buffer).
static std::string bridge_token_piece(const struct llama_vocab * vocab, llama_token token) {
    char small[256];
    int32_t n = llama_token_to_piece(vocab, token, small, (int32_t)sizeof(small), 0, true);
    if (n >= 0) return std::string(small, (size_t)n);
    std::string big((size_t)-n, '\0');
    n = llama_token_to_piece(vocab, token, &big[0], (int32_t)big.size(), 0, true);
    if (n < 0) return std::string();
    big.resize((size_t)n);
    return big;
}

// Forward logging from llama.cpp into NSLog so we can see model load errors
static void bridge_llama_log_callback(enum ggml_log_level level, const char * text, void * user_data) {
    (void)user_data;
    // Trim trailing newlines to keep NSLog tidy
    if (text) {
        NSString * message = [NSString stringWithUTF8String:text];
        if (!message) return;
        message = [message stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]];
        NSLog(@"llama[%d]: %@", (int)level, message);
    }
}

int llm_bridge_apply_chat_template_messages(const char* const* roles, const char* const* contents, int n_messages, bool add_assistant_start, char* out_buf, int out_buf_len) {
    if (!out_buf || out_buf_len <= 1 || n_messages <= 0 || !roles || !contents) return 0;
    // s_model can be freed by a concurrent load/free; hold the mutex while using it.
    pthread_mutex_lock(&s_bridge_mutex);
    if (!s_model) {
        pthread_mutex_unlock(&s_bridge_mutex);
        return 0;
    }
    const char * tmpl = llama_model_chat_template(s_model, NULL);
    
    if (!tmpl) {
        NSLog(@"LlamaCppBridge: No chat template available for model, using fallback template.");
        // Fallback template for models without built-in templates
        // Note: This is a reference template, not used in the current implementation
        
        // Simple fallback for models without a built-in template. Built in a
        // std::string so an oversized prompt can't write past out_buf; like
        // llama_chat_apply_template, returns the negative required size if
        // out_buf is too small.
        std::string text;
        for (int i = 0; i < n_messages; ++i) {
            const char* role = roles[i] ? roles[i] : "";
            const char* content = contents[i] ? contents[i] : "";
            
            if (strcmp(role, "system") == 0) {
                text += "<|system|>\n"; text += content; text += "\n";
            } else if (strcmp(role, "user") == 0) {
                text += "<|user|>\n"; text += content; text += "\n";
            } else if (strcmp(role, "assistant") == 0) {
                text += "<|assistant|>\n"; text += content; text += "\n";
            }
        }
        
        if (add_assistant_start) {
            text += "<|assistant|>\n";
        }
        
        pthread_mutex_unlock(&s_bridge_mutex);
        if (text.size() >= (size_t)out_buf_len) {
            return -(int)(text.size() + 1);
        }
        memcpy(out_buf, text.c_str(), text.size() + 1);
        return (int)text.size();
    }

    // Gemma 4's "<|turn>" format is newer than llama_chat_apply_template's
    // built-in list, so write it here, as its GGUF template does with
    // thinking off. The tokenizer adds BOS itself.
    if (strstr(tmpl, "<|turn>") != NULL) {
        std::string text;
        for (int i = 0; i < n_messages; ++i) {
            std::string role = roles[i] ? roles[i] : "";
            std::string content = contents[i] ? contents[i] : "";
            if (role == "assistant") role = "model";
            if (role == "system") {
                size_t b = content.find_first_not_of(" \n\t"), e = content.find_last_not_of(" \n\t");
                content = b == std::string::npos ? "" : content.substr(b, e - b + 1);
            }
            text += "<|turn>" + role + "\n" + content + "<turn|>\n";
        }
        if (add_assistant_start) text += "<|turn>model\n";
        pthread_mutex_unlock(&s_bridge_mutex);
        if (text.size() >= (size_t)out_buf_len) return -(int)(text.size() + 1);
        memcpy(out_buf, text.c_str(), text.size() + 1);
        return (int)text.size();
    }

    // Allocate a temporary vector of llama_chat_message
    std::vector<llama_chat_message> msgs;
    msgs.reserve((size_t)n_messages);
    for (int i = 0; i < n_messages; ++i) {
        const char * role = roles[i] ? roles[i] : "";
        const char * text = contents[i] ? contents[i] : "";
        msgs.push_back({ role, text });
    }

    int32_t written = llama_chat_apply_template(tmpl, msgs.data(), msgs.size(), add_assistant_start, out_buf, (int32_t)out_buf_len);
    pthread_mutex_unlock(&s_bridge_mutex);
    return (int)written;
}

void* llm_bridge_load_model(const char* model_path) {
    NSLog(@"LlamaCppBridge: Loading model (real) from %s", model_path);
    
    // Wait for background Metal compilation to complete if it's still running
    bridge_wait_for_metal_compilation();
    
    // CRASH FIX: Thread-safe model loading with mutex protection
    pthread_mutex_lock(&s_bridge_mutex);
    
    // CRASH FIX: Free any existing model first to prevent memory leaks
    if (s_model) {
        NSLog(@"LlamaCppBridge: Freeing existing model before loading new one");
        llama_model_free(s_model);
        s_model = NULL;
    }
    
    // CRASH FIX: Free any existing context
    if (s_ctx) {
        NSLog(@"LlamaCppBridge: Freeing existing context before loading new model");
        llama_free(s_ctx);
        s_ctx = NULL;
    }
    
    if (!s_backend_initialized) {
        NSLog(@"LlamaCppBridge: Initializing llama backend");
        llama_backend_init();
        llama_log_set(bridge_llama_log_callback, NULL);
        s_backend_initialized = true;
        NSLog(@"LlamaCppBridge: Backend initialized successfully");
    }

    struct llama_model_params model_params = llama_model_default_params();
    // Memory-map the file (no copy into RAM, and iOS can page it); never mlock.
    model_params.load_mode = LLAMA_LOAD_MODE_MMAP;
    
    // Offload all layers to Metal on device. 999 means "every layer" (llama.cpp's
    // own default); -1, used before, offloads none. llama.cpp sets up Metal
    // itself, so this doesn't depend on the first-run shader warm-up having run
    // in this launch; it only falls back to CPU if that warm-up found no Metal
    // device. The Simulator stays on CPU.
#if TARGET_OS_SIMULATOR
    model_params.n_gpu_layers = 0;
#else
    const bool metal_unavailable = s_metal_compilation_complete.load() && s_metal_backend.load() == nullptr;
    model_params.n_gpu_layers = metal_unavailable ? 0 : 999;
#endif
    
    NSLog(@"LlamaCppBridge: Attempting to load model with params: load_mode=%d, gpu_layers=%d",
          (int)model_params.load_mode, model_params.n_gpu_layers);
    
    s_model = llama_model_load_from_file(model_path, model_params);
    
    if (!s_model) {
        NSLog(@"LlamaCppBridge: Failed to load model from %s", model_path);
        pthread_mutex_unlock(&s_bridge_mutex);
        return NULL;
    }
    
    NSLog(@"LlamaCppBridge: Successfully loaded model from %s", model_path);
    struct llama_model* result = s_model;
    pthread_mutex_unlock(&s_bridge_mutex);
    return (void*)result;
}

void llm_bridge_free_model(void* model) {
    // CRASH FIX: Thread-safe model freeing with mutex protection
    pthread_mutex_lock(&s_bridge_mutex);
    
    // Only free the model the bridge currently owns. A pointer that is not
    // s_model was already freed (e.g. replaced by a later load), and freeing it
    // again would be a double free.
    if (!model || model != s_model) {
        NSLog(@"LlamaCppBridge: Ignoring free of a model that is no longer loaded");
        pthread_mutex_unlock(&s_bridge_mutex);
        return;
    }
    
    NSLog(@"LlamaCppBridge: Freeing model");
    
    // SECURITY FIX: Securely clear context memory before freeing
    if (s_ctx) {
        NSLog(@"LlamaCppBridge: Securely clearing context memory before freeing");
        secure_clear_context_memory(s_ctx);
        llama_free(s_ctx);
        s_ctx = NULL;
    }
    
    llama_model_free(s_model);
    s_model = NULL;
    
    // SECURITY FIX: Clear any remaining sensitive data
    secure_clear_memory(&s_model, sizeof(s_model));
    secure_clear_memory(&s_ctx, sizeof(s_ctx));
    
    NSLog(@"LlamaCppBridge: Model freed successfully with secure memory clearing");
    pthread_mutex_unlock(&s_bridge_mutex);
}

void* llm_bridge_create_context(void* model) {
    if (!model) {
        NSLog(@"LlamaCppBridge: Cannot create context - model is NULL");
        return NULL;
    }
    
    // CRASH FIX: Thread-safe context creation with mutex protection
    pthread_mutex_lock(&s_bridge_mutex);
    
    if (model != s_model) {
        NSLog(@"LlamaCppBridge: Cannot create context - model is no longer loaded");
        pthread_mutex_unlock(&s_bridge_mutex);
        return NULL;
    }
    
    NSLog(@"LlamaCppBridge: Creating context for model");
    
    // CRASH FIX: Free any existing context first
    if (s_ctx) {
        NSLog(@"LlamaCppBridge: Freeing existing context before creating new one");
        llama_free(s_ctx);
        s_ctx = NULL;
    }
    
    struct llama_context_params ctx_params = llama_context_default_params();
    
    // Get model info to determine appropriate parameters
    struct llama_model* model_ptr = (struct llama_model*)model;
    uint32_t n_embd = llama_model_n_embd(model_ptr);
    uint32_t n_layer = llama_model_n_layer(model_ptr);
    
    // Determine if this is a large model based on parameters
    // Large models (4B+ params): Gemma 3N, Phi 4, etc.
    bool is_large_model = (n_embd >= 3072 || n_layer >= 32);
    
    if (is_large_model) {
        // Large models need larger context for good performance
        ctx_params.n_ctx = 4096; // room for an attached file, the question and the answer
        ctx_params.n_batch = 4096; // the whole prompt is decoded in one batch, so n_batch >= n_ctx
        ctx_params.n_threads = 6; // More threads for large models
        ctx_params.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_AUTO; // llama.cpp turns it on where the model and GPU support it
        NSLog(@"LlamaCppBridge: Using large model parameters (ctx=4096, batch=4096, threads=6, flash_attn=auto) for %dB model", n_embd * n_layer / 1000000);
    } else {
        // Small models (1-2B params): Gemma 3, Llama, Qwen 2.5, etc.
        ctx_params.n_ctx = 4096; // room for an attached file, the question and the answer
        ctx_params.n_batch = 4096; // the whole prompt is decoded in one batch, so n_batch >= n_ctx
        ctx_params.n_threads = 4; // Fewer threads
        ctx_params.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_AUTO;
        NSLog(@"LlamaCppBridge: Using small model parameters (ctx=4096, batch=4096, threads=4, flash_attn=auto) for %dB model", n_embd * n_layer / 1000000);
    }
    
    ctx_params.abort_callback = bridge_abort_callback;
    ctx_params.abort_callback_data = NULL;
    
    s_ctx = llama_init_from_model((struct llama_model*)model, ctx_params);
    
    if (!s_ctx) {
        NSLog(@"LlamaCppBridge: Failed to create context");
        pthread_mutex_unlock(&s_bridge_mutex);
        return NULL;
    }
    
    NSLog(@"LlamaCppBridge: Successfully created context");
    struct llama_context* result = s_ctx;
    pthread_mutex_unlock(&s_bridge_mutex);
    return (void*)result;
}

void llm_bridge_free_context(void* context) {
    // CRASH FIX: Thread-safe context freeing with mutex protection
    pthread_mutex_lock(&s_bridge_mutex);
    
    // Only free the context the bridge currently owns. Anything else was already
    // freed (by a load, a model free or an earlier free_context); freeing it again
    // would be a double free.
    if (context && context == s_ctx) {
        llama_free(s_ctx);
        s_ctx = NULL;
    } else if (context) {
        NSLog(@"LlamaCppBridge: Ignoring free of a context that is no longer live");
    }
    
    pthread_mutex_unlock(&s_bridge_mutex);
}

int llm_bridge_get_context_size(void* context) {
    pthread_mutex_lock(&s_bridge_mutex);
    int n_ctx = (context && context == s_ctx) ? (int)llama_n_ctx(s_ctx) : 0;
    pthread_mutex_unlock(&s_bridge_mutex);
    return n_ctx;
}

int llm_bridge_count_tokens(void* context, const char* text) {
    if (!text) return -1;
    pthread_mutex_lock(&s_bridge_mutex);
    if (!context || context != s_ctx || !s_model) {
        pthread_mutex_unlock(&s_bridge_mutex);
        return -1;
    }
    std::vector<llama_token> tokens;
    int32_t n = bridge_tokenize(llama_model_get_vocab(s_model), text, tokens);
    pthread_mutex_unlock(&s_bridge_mutex);
    return (int)n;
}

void llm_bridge_reset_cancellation(void) {
    s_generation_cancelled = false;
}

// Streaming version using ObjC block.
//
// Emits raw text pieces through `callback`, then either one of the kMarker*
// strings (an error) or nothing, then NULL (end of stream). Reasoning-tag
// filtering and UTF-8 reassembly happen in Swift (ModelOutputFilter), so every
// sampled token is always decoded here.
//
// The context window is enforced: a prompt that leaves fewer than
// kMinResponseTokens free gets kMarkerPromptTooLong, and the answer is capped at
// whatever fits (reported as kMarkerTokenLimit if it runs out).
void llm_bridge_generate_stream_block(void* context, const char* model_name, const char* prompt, llm_piece_block callback, int max_new_tokens) {
    (void)model_name;
    if (!callback) return;
    if (!context || !prompt) {
        NSLog(@"LlamaCppBridge: Invalid parameters for streaming generation");
        callback(kMarkerNotLoaded);
        callback(NULL);
        return;
    }
    
    pthread_mutex_lock(&s_bridge_mutex);
    
    // The pointer Swift passed must still be the live context; it could have been
    // freed by a load or unload that ran before this call took the mutex.
    struct llama_context * ctx = (struct llama_context *) context;
    struct llama_model   * model = s_model;
    if (ctx != s_ctx || !model) {
        NSLog(@"LlamaCppBridge: Context is no longer live; refusing to generate");
        pthread_mutex_unlock(&s_bridge_mutex);
        callback(kMarkerNotLoaded);
        callback(NULL);
        return;
    }
    
    const struct llama_vocab * vocab = llama_model_get_vocab(model);
    if (!vocab) {
        NSLog(@"LlamaCppBridge: No vocabulary available for streaming generation");
        pthread_mutex_unlock(&s_bridge_mutex);
        callback(kMarkerNotLoaded);
        callback(NULL);
        return;
    }
    
    // Start from an empty KV cache so the whole window is available.
    llama_memory_clear(llama_get_memory(ctx), true);
    
    std::vector<llama_token> prompt_tokens;
    const int32_t n_prompt = bridge_tokenize(vocab, prompt, prompt_tokens);
    const int n_ctx = (int)llama_n_ctx(ctx);
    
    if (n_prompt <= 0) {
        NSLog(@"LlamaCppBridge: Tokenization failed (returned %d) for a %zu-char prompt", n_prompt, strlen(prompt));
        pthread_mutex_unlock(&s_bridge_mutex);
        callback(kMarkerPromptTooLong);
        callback(NULL);
        return;
    }
    
    if (n_prompt > n_ctx - kMinResponseTokens) {
        NSLog(@"LlamaCppBridge: Prompt is %d tokens; context window is %d", n_prompt, n_ctx);
        pthread_mutex_unlock(&s_bridge_mutex);
        callback(kMarkerPromptTooLong);
        callback(NULL);
        return;
    }
    
    // Never generate past the end of the context window.
    const int budget = std::min(max_new_tokens, n_ctx - n_prompt);
    NSLog(@"LlamaCppBridge: Prompt %d tokens, n_ctx %d, generating up to %d tokens (requested %d)", n_prompt, n_ctx, budget, max_new_tokens);
    
    bool cancelled = false;
    bool out_of_memory = false;
    bool decode_failed = false;
    bool hit_token_limit = false;
    int tokens_generated = 0;
    
    struct llama_batch batch = llama_batch_get_one(prompt_tokens.data(), n_prompt);
    int32_t prompt_status = llama_decode(ctx, batch);
    if (prompt_status != 0 && !s_generation_cancelled.load()) {
        NSLog(@"LlamaCppBridge: Initial decode failed (%d); clearing memory and retrying", prompt_status);
        llama_memory_clear(llama_get_memory(ctx), true);
        prompt_status = llama_decode(ctx, batch);
        if (prompt_status != 0 && !s_generation_cancelled.load()) {
            out_of_memory = true;
        }
    }
    if (prompt_status != 0 && s_generation_cancelled.load()) {
        cancelled = true;
    }
    
    struct llama_sampler * smpl = NULL;
    if (!cancelled && !out_of_memory) {
        struct llama_sampler_chain_params sparams = llama_sampler_chain_default_params();
        smpl = llama_sampler_chain_init(sparams);
        if (smpl) {
            llama_sampler_chain_add(smpl, llama_sampler_init_top_k(20));
            llama_sampler_chain_add(smpl, llama_sampler_init_top_p(0.70f, 1));
            llama_sampler_chain_add(smpl, llama_sampler_init_min_p(0.05f, 1));
            llama_sampler_chain_add(smpl, llama_sampler_init_typical(0.70f, 1));
            llama_sampler_chain_add(smpl, llama_sampler_init_temp(0.20f));
            // The chain must end with a selection sampler.
            llama_sampler_chain_add(smpl, llama_sampler_init_greedy());
        } else {
            NSLog(@"LlamaCppBridge: Failed to initialize sampler chain");
            decode_failed = true;
        }
    }
    
    
    for (int t = 0; smpl && t < budget; ++t) {
        if (s_generation_cancelled.load()) {
            cancelled = true;
            break;
        }
        
        llama_token next_id = llama_sampler_sample(smpl, ctx, -1);
        if (next_id < 0) {
            NSLog(@"LlamaCppBridge: Invalid token ID %d during streaming generation", next_id);
            decode_failed = true;
            break;
        }
        llama_sampler_accept(smpl, next_id);
        
        if (llama_vocab_is_eog(vocab, next_id)) {
            break;
        }
        
        if (!should_skip_token(vocab, next_id)) {
            std::string piece = bridge_token_piece(vocab, next_id);
            if (!piece.empty() && !piece_looks_like_special(piece)) {
                callback(piece.c_str());
                tokens_generated++;
            }
        }
        
        if (t == budget - 1) {
            // Out of room: the answer is cut off here. No need to decode the
            // final token, nothing will be sampled after it.
            hit_token_limit = true;
            break;
        }
        
        // Always advance the context with the sampled token, whether or not it
        // was shown. Skipping this re-samples the same logits forever.
        llama_token cur = next_id;
        struct llama_batch next_batch = llama_batch_get_one(&cur, 1);
        int32_t status = llama_decode(ctx, next_batch);
        if (status != 0) {
            if (s_generation_cancelled.load()) {
                cancelled = true;
            } else {
                NSLog(@"LlamaCppBridge: Decode failed (%d) at token %d", status, t);
                decode_failed = true;
            }
            break;
        }
    }
    
    if (smpl) llama_sampler_free(smpl);
    
    NSLog(@"LlamaCppBridge: Generation finished: %d pieces, cancelled=%d, limit=%d, oom=%d, failed=%d",
          tokens_generated, cancelled, hit_token_limit, out_of_memory, decode_failed);
    
    // Clear conversation state from the context before releasing it.
    secure_clear_context_memory(ctx);
    pthread_mutex_unlock(&s_bridge_mutex);
    
    // A cancelled run ends quietly; Swift knows it asked for the cancel.
    if (!cancelled) {
        if (out_of_memory) {
            callback(kMarkerOutOfMemory);
        } else if (decode_failed) {
            callback(kMarkerDecodeFailed);
        } else if (hit_token_limit) {
            callback(kMarkerTokenLimit);
        }
    }
    callback(NULL);
}

// Cancellation support
void llm_bridge_cancel_generation(void) {
    NSLog(@"LlamaCppBridge: Cancelling generation");
    s_generation_cancelled = true;
}

// Voice recognition function removed

// Speech synthesis function removed

// Voice support check function removed

#else

// Placeholders if llama.h is not present yet
void* llama_load_model(const char* model_path) {
    NSLog(@"LlamaCppBridge: Loading model (placeholder) from %s", model_path);
    return (void*)0x12345678;
}

void llama_free_model(void* model) {
    NSLog(@"LlamaCppBridge: Freeing model (placeholder)");
}

void* llama_create_context(void* model) {
    NSLog(@"LlamaCppBridge: Creating context (placeholder)");
    return (void*)0x87654321;
}

void llama_free_context(void* context) {
    NSLog(@"LlamaCppBridge: Freeing context (placeholder)");
}

int llama_generate_text(void* context, const char* prompt, char* output, int max_length) {
    NSLog(@"LlamaCppBridge: Generating text (placeholder) for prompt: %s", prompt);
    const char* response = "This is a placeholder response from llama.cpp integration.";
    int response_len = (int)strlen(response);
    if (response_len >= max_length) response_len = max_length - 1;
    strncpy(output, response, response_len);
    output[response_len] = '\0';
    return response_len;
}

int llama_generate_token(void* context, char* token, int max_token_length) {
    const char* dummy_token = "token";
    int token_len = (int)strlen(dummy_token);
    if (token_len >= max_token_length) token_len = max_token_length - 1;
    strncpy(token, dummy_token, token_len);
    token[token_len] = '\0';
    return token_len;
}

void llama_reset_context(void* context) {
    if (context) {
        struct llama_context * ctx = (struct llama_context *) context;
        // Clear the memory to free accumulated memory
        llama_memory_clear(llama_get_memory(ctx), true);
        NSLog(@"LlamaCppBridge: Context reset - memory cleared");
    }
}

int llama_get_context_size(void* context) { 
    if (context) {
        struct llama_context * ctx = (struct llama_context *) context;
        return (int)llama_get_kv_cache_token_count(ctx);
    }
    return 0; 
}

void llm_bridge_cancel_generation(void) {
    NSLog(@"LlamaCppBridge: Cancel generation (placeholder)");
}

#endif

bool llm_bridge_metal_shaders_ready(void) {
    return s_metal_compilation_complete.load();
}

void llm_bridge_preload_metal_shaders(void) {
    NSLog(@"LlamaCppBridge: Starting Metal shader compilation...");
    
    #if __has_include("llama.h")
    // Initialize llama backend if not already done
    static bool s_backend_initialized = false;
    if (!s_backend_initialized) {
        NSLog(@"LlamaCppBridge: Initializing backend for Metal shader compilation");
        llama_backend_init();
        s_backend_initialized = true;
    }
    
    // Mark compilation as in progress
    s_metal_compilation_in_progress = true;
    NSLog(@"LlamaCppBridge: Metal compilation status set to IN PROGRESS");
    
    // Initialize Metal backend to trigger shader compilation
    #if __has_include("ggml-metal.h")
    NSLog(@"LlamaCppBridge: About to call ggml_backend_metal_init()...");
    s_metal_backend = (void*)ggml_backend_metal_init();
    NSLog(@"LlamaCppBridge: ggml_backend_metal_init() returned, result: %p", s_metal_backend.load());
    if (s_metal_backend) {
        NSLog(@"LlamaCppBridge: ✅ Metal shaders compiled successfully");
        
        // Store the Metal backend for later use
        NSLog(@"LlamaCppBridge: Metal backend stored for model loading");
        
        s_metal_compilation_complete = true;
        NSLog(@"LlamaCppBridge: Metal compilation status set to COMPLETE");
        // Keep the backend alive so shaders stay compiled
        // Don't free it - this ensures shaders are ready for model loading
    } else {
        NSLog(@"LlamaCppBridge: ⚠️ Failed to compile Metal shaders");
        s_metal_compilation_complete = true; // Mark as complete even if failed
        NSLog(@"LlamaCppBridge: Metal compilation status set to COMPLETE (failed)");
    }
    #else
    NSLog(@"LlamaCppBridge: Metal support not available");
    s_metal_compilation_complete = true; // Mark as complete
    NSLog(@"LlamaCppBridge: Metal compilation status set to COMPLETE (not available)");
    #endif
    
    // Mark compilation as no longer in progress
    s_metal_compilation_in_progress = false;
    NSLog(@"LlamaCppBridge: Metal compilation status set to NOT IN PROGRESS");
    
    #else
    NSLog(@"LlamaCppBridge: llama.h not available - using placeholder");
    s_metal_compilation_complete = true; // Mark as complete
    s_metal_compilation_in_progress = false;
    NSLog(@"LlamaCppBridge: Metal compilation status set to COMPLETE (placeholder)");
    #endif
    
    NSLog(@"LlamaCppBridge: Metal shader compilation completed");
}

// Wait for Metal compilation to complete (with timeout)
static void bridge_wait_for_metal_compilation(void) {
    NSLog(@"LlamaCppBridge: Checking Metal compilation status - Complete: %d, In Progress: %d", 
          (int)s_metal_compilation_complete.load(), (int)s_metal_compilation_in_progress.load());
    
    if (s_metal_compilation_complete) {
        NSLog(@"LlamaCppBridge: Metal compilation already complete, returning immediately");
        return; // Already complete
    }
    
    if (!s_metal_compilation_in_progress) {
        NSLog(@"LlamaCppBridge: Metal compilation not started, returning immediately");
        return; // Not started, so nothing to wait for
    }
    
    NSLog(@"LlamaCppBridge: Waiting for background Metal compilation to complete...");
    
    // Wait up to 60 seconds for compilation to complete
    int timeout_seconds = 60;
    int waited = 0;
    
    while (s_metal_compilation_in_progress && waited < timeout_seconds) {
        usleep(100000); // Wait 0.1 seconds
        waited++;
        if (waited % 10 == 0) { // Log every second
            NSLog(@"LlamaCppBridge: Still waiting... %d seconds elapsed", waited / 10);
        }
    }
    
    if (s_metal_compilation_complete) {
        NSLog(@"LlamaCppBridge: ✅ Background Metal compilation completed after %d seconds", waited / 10);
    } else {
        NSLog(@"LlamaCppBridge: ⚠️ Timeout waiting for Metal compilation after %d seconds", waited / 10);
    }
}
