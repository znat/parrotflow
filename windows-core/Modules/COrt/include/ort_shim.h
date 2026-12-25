#ifndef ORT_SHIM_H
#define ORT_SHIM_H
#include <stddef.h>
#include <stdint.h>

// `type` is ONNX's own number: 1 float, 7 int64, 6 int32.
typedef struct {
    int type;
    size_t rank;
    int64_t shape[8];
    const void *data;
    size_t count;
    void *owner;
} ort_tensor;

/// Each returns 0, or 1 with the reason in `why`.
int ort_shim_load(const char *library, char *why, size_t size);
int ort_shim_open(const char *model, int threads, void **session, char *why, size_t size);
int ort_shim_run(void *session, const char *const *names, const ort_tensor *inputs, size_t count,
                 const char *const *wanted, ort_tensor *outputs, size_t wanted_count, char *why, size_t size);

const char *ort_shim_version(void);
size_t ort_shim_count(void *session, int outputs);
/// The caller frees it.
char *ort_shim_name(void *session, int outputs, size_t at);
void ort_shim_free(ort_tensor *tensor);
void ort_shim_close(void *session);
#endif
