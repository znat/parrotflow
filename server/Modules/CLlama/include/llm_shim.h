#ifndef LLM_SHIM_H
#define LLM_SHIM_H
#include <stddef.h>
#include <stdint.h>

// Each returns 0, or 1 with the reason in `why`.
// `folder` holds the libllama and libggml of one llama.cpp release.
int llm_shim_open(const char *folder, const char *model, int threads, int gpu, char *why, size_t size);
// Returns how many tokens were written, or -1.
int llm_shim_tokens(const char *text, int32_t *tokens, int room);
// Texts laid end to end in `tokens`, `lengths[i]` each. The first `shared` tokens
// are the same in all. sums[i] = log P of text i's tokens from `from[i]` on.
int llm_shim_score(const int32_t *tokens, const int32_t *lengths, const int32_t *from, int count, int shared,
                   double *sums, char *why, size_t size);
// A LoRA adapter, off but inside `llm_shim_judge`.
int llm_shim_adapter(const char *path, char *why, size_t size);
// *chance = P(yes) against P(no) after `tokens`, with the adapter on.
int llm_shim_judge(const int32_t *tokens, int count, int32_t yes, int32_t no, double *chance, char *why, size_t size);
#endif
