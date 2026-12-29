#ifndef LLMEngineBridge_h
#define LLMEngineBridge_h

#include <Foundation/Foundation.h>

// C-friendly wrapper functions to bridge Swift and the LLM engine without symbol/type conflicts
#ifdef __cplusplus
extern "C" {
#endif

// Model loading and context management (opaque pointers on the boundary)
void* llm_bridge_load_model(const char* model_path);
void llm_bridge_free_model(void* model);
void* llm_bridge_create_context(void* model);
void llm_bridge_free_context(void* context);

// Context window (n_ctx) of `context`, or 0 if it is not the live context.
int llm_bridge_get_context_size(void* context);
// Number of tokens `text` tokenizes to with the live model, or -1 if `context` is not live.
int llm_bridge_count_tokens(void* context, const char* text);

// Streaming generation using a callback block. Sends text pieces, then optionally
// one "__...__" error marker, then NULL. Refuses (with a marker) if `context` is
// no longer the live context.
typedef void (^llm_piece_block)(const char* piece);
void llm_bridge_generate_stream_block(void* context, const char* model_name, const char* prompt, llm_piece_block callback, int max_new_tokens);

// Cancellation support. cancel is safe from any thread; reset is called by the
// engine right before each generation (generation no longer resets it itself).
void llm_bridge_cancel_generation(void);
void llm_bridge_reset_cancellation(void);

// Warms up Metal shaders during first-run setup. Loads wait for it if it is
// still running; they offload to Metal whether or not it ran this launch.
void llm_bridge_preload_metal_shaders(void);
/// True once the GPU warm-up started by llm_bridge_preload_metal_shaders has finished (or failed).
bool llm_bridge_metal_shaders_ready(void);

// Apply the model's built-in chat template with multiple messages.
// roles[i] should be one of: "system", "user", "assistant". contents[i] is the message text.
// Returns number of bytes written to out_buf, or negative required size if buffer too small, or 0 on failure.
int llm_bridge_apply_chat_template_messages(const char* const* roles, const char* const* contents, int n_messages, bool add_assistant_start, char* out_buf, int out_buf_len);

// Voice processing functions removed

#ifdef __cplusplus
}
#endif

#endif /* LLMEngineBridge_h */
