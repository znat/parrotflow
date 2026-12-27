#include "llm_shim.h"
#include "llama.h"
#include <dlfcn.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef __APPLE__
#define EXT "dylib"
#else
#define EXT "so"
#endif

#define USED(X) X(llama_model_default_params) X(llama_context_default_params) X(llama_model_load_from_file) \
    X(llama_init_from_model) X(llama_model_get_vocab) X(llama_vocab_n_tokens) X(llama_tokenize) X(llama_batch_init) \
    X(llama_decode) X(llama_get_logits_ith) X(llama_get_memory) X(llama_memory_clear) X(llama_log_set) \
    X(llama_adapter_lora_init) X(llama_set_adapters_lora)
#define DECLARE(name) static __typeof__(name) *p_##name;
USED(DECLARE)

enum { ROOM = 2048, TEXTS = 16 };
static struct llama_context *context;
static struct llama_model *model;
static struct llama_adapter_lora *adapter;
static const struct llama_vocab *vocab;
static struct llama_batch batch;

static void quiet(enum ggml_log_level level, const char *text, void *data) {
    (void)data;
    if (level == GGML_LOG_LEVEL_ERROR) fputs(text, stderr);
}

int llm_shim_open(const char *folder, const char *path, int threads, int gpu, char *why, size_t size) {
    char file[2048];
    snprintf(file, sizeof file, "%s/libggml." EXT, folder);
    void *ggml = dlopen(file, RTLD_NOW | RTLD_GLOBAL);
    if (!ggml) { snprintf(why, size, "%s", dlerror()); return 1; }
    snprintf(file, sizeof file, "%s/libllama." EXT, folder);
    void *library = dlopen(file, RTLD_NOW | RTLD_GLOBAL);
    if (!library) { snprintf(why, size, "%s", dlerror()); return 1; }
#define FIND(name) if (!(*(void **)&p_##name = dlsym(library, #name))) { snprintf(why, size, "no " #name); return 1; }
    USED(FIND)
    void (*load)(const char *) = NULL;
    *(void **)&load = dlsym(ggml, "ggml_backend_load_all_from_path");
    if (load) load(folder);
    p_llama_log_set(quiet, NULL);

    struct llama_model_params how = p_llama_model_default_params();
    how.n_gpu_layers = gpu ? 999 : 0;
    model = p_llama_model_load_from_file(path, how);
    if (!model) { snprintf(why, size, "%s did not load", path); return 1; }
    struct llama_context_params with = p_llama_context_default_params();
    with.n_ctx = ROOM;
    with.n_batch = ROOM;
    with.n_ubatch = 512;
    with.n_seq_max = TEXTS;
    with.kv_unified = true;
    with.offload_kqv = gpu;
    with.op_offload = gpu;
    if (threads > 0) with.n_threads = with.n_threads_batch = threads;
    context = p_llama_init_from_model(model, with);
    if (!context) { snprintf(why, size, "no context"); return 1; }
    vocab = p_llama_model_get_vocab(model);
    batch = p_llama_batch_init(ROOM, 0, TEXTS);
    return 0;
}

int llm_shim_tokens(const char *text, int32_t *tokens, int room) {
    return p_llama_tokenize(vocab, text, (int)strlen(text), tokens, room, false, false);
}

static void add(int32_t token, int at, int first, int last, int wanted) {
    int k = batch.n_tokens++;
    batch.token[k] = token;
    batch.pos[k] = at;
    batch.n_seq_id[k] = last - first;
    for (int s = first; s < last; s++) batch.seq_id[k][s - first] = s;
    batch.logits[k] = wanted;
}

int llm_shim_score(const int32_t *tokens, const int32_t *lengths, const int32_t *from, int count, int shared,
                   double *sums, char *why, size_t size) {
    int total = shared, slots[ROOM], next[ROOM], owner[ROOM], places = 0;
    for (int i = 0; i < count; i++) total += lengths[i] - shared;
    if (count > TEXTS || total > ROOM) { snprintf(why, size, "%d texts, %d tokens", count, total); return 1; }
    batch.n_tokens = 0;
    for (int at = 0; at < shared; at++) add(tokens[at], at, 0, count, at == shared - 1);
    const int32_t *text = tokens;
    for (int i = 0; i < count; text += lengths[i++]) {
        sums[i] = 0;
        for (int at = shared; at < lengths[i]; at++) add(text[at], at, i, i + 1, at < lengths[i] - 1);
        for (int at = from[i]; at < lengths[i]; at++) {
            owner[places] = i;
            next[places] = text[at];
            slots[places++] = at - 1 < shared ? at - 1 : batch.n_tokens - lengths[i] + at - 1;
        }
    }
    for (int k = 0; k < places; k++) batch.logits[slots[k]] = 1;
    p_llama_memory_clear(p_llama_get_memory(context), false);
    int failed = p_llama_decode(context, batch);
    if (failed) { snprintf(why, size, "llama_decode: %d", failed); return 1; }
    int words = p_llama_vocab_n_tokens(vocab);
    for (int k = 0; k < places; k++) {
        const float *scores = p_llama_get_logits_ith(context, slots[k]);
        if (!scores) { snprintf(why, size, "no scores at %d", slots[k]); return 1; }
        float top = scores[0];
        for (int w = 1; w < words; w++) if (scores[w] > top) top = scores[w];
        double sum = 0;
        for (int w = 0; w < words; w++) sum += expf(scores[w] - top);
        sums[owner[k]] += scores[next[k]] - top - log(sum);
    }
    return 0;
}

int llm_shim_adapter(const char *path, char *why, size_t size) {
    adapter = p_llama_adapter_lora_init(model, path);
    if (adapter) return 0;
    snprintf(why, size, "%s did not load", path);
    return 1;
}

int llm_shim_judge(const int32_t *tokens, int count, int32_t yes, int32_t no, double *chance, char *why, size_t size) {
    if (!adapter) { snprintf(why, size, "no adapter"); return 1; }
    if (count < 1 || count > ROOM) { snprintf(why, size, "%d tokens", count); return 1; }
    float full = 1;
    batch.n_tokens = 0;
    for (int at = 0; at < count; at++) add(tokens[at], at, 0, 1, at == count - 1);
    p_llama_memory_clear(p_llama_get_memory(context), false);
    int failed = p_llama_set_adapters_lora(context, &adapter, 1, &full);
    if (!failed) failed = p_llama_decode(context, batch);
    const float *scores = failed ? NULL : p_llama_get_logits_ith(context, count - 1);
    if (scores) *chance = 1 / (1 + exp((double)scores[no] - scores[yes]));
    p_llama_set_adapters_lora(context, NULL, 0, NULL);
    if (!scores) { snprintf(why, size, "llama_decode: %d", failed); return 1; }
    return 0;
}
