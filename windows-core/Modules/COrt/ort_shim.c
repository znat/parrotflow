#include "ort_shim.h"
#include "onnxruntime_c_api.h"
#include <stdio.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#else
#include <dlfcn.h>
#endif

static const OrtApi *api;
static const char *version = "";
static OrtEnv *env;
static OrtMemoryInfo *memory;

static int said(OrtStatus *status, char *why, size_t size) {
    if (!status) return 0;
    snprintf(why, size, "%s", api->GetErrorMessage(status));
    api->ReleaseStatus(status);
    return 1;
}
#define TRY(call) if (said((call), why, size)) goto failed

int ort_shim_load(const char *library, char *why, size_t size) {
    if (api) return 0;
    const OrtApiBase *(ORT_API_CALL *base)(void) = NULL;
#ifdef _WIN32
    // By full path: Windows has an older onnxruntime.dll of its own in System32.
    wchar_t wide[1024];
    MultiByteToWideChar(CP_UTF8, 0, library, -1, wide, 1024);
    HMODULE handle = LoadLibraryExW(wide, NULL, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
    if (!handle) { snprintf(why, size, "%s: error %lu", library, GetLastError()); return 1; }
    *(void **)&base = (void *)GetProcAddress(handle, "OrtGetApiBase");
#else
    void *handle = dlopen(library, RTLD_NOW | RTLD_LOCAL);
    if (!handle) { snprintf(why, size, "%s", dlerror()); return 1; }
    *(void **)&base = dlsym(handle, "OrtGetApiBase");
#endif
    if (!base) { snprintf(why, size, "%s has no OrtGetApiBase", library); return 1; }
    version = base()->GetVersionString();
    api = base()->GetApi(ORT_API_VERSION);
    if (!api) { snprintf(why, size, "ONNX Runtime %s is too old", version); return 1; }
    TRY(api->CreateEnv(ORT_LOGGING_LEVEL_ERROR, "parrotflow", &env));
    TRY(api->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &memory));
    return 0;
failed:
    api = NULL;
    return 1;
}

const char *ort_shim_version(void) { return version; }

int ort_shim_open(const char *model, int threads, void **session, char *why, size_t size) {
    OrtSessionOptions *options = NULL;
    TRY(api->CreateSessionOptions(&options));
    TRY(api->SetSessionGraphOptimizationLevel(options, ORT_ENABLE_ALL));
    if (threads > 0) TRY(api->SetIntraOpNumThreads(options, threads));
#ifdef _WIN32
    wchar_t wide[1024];
    MultiByteToWideChar(CP_UTF8, 0, model, -1, wide, 1024);
    TRY(api->CreateSession(env, wide, options, (OrtSession **)session));
#else
    TRY(api->CreateSession(env, model, options, (OrtSession **)session));
#endif
    api->ReleaseSessionOptions(options);
    return 0;
failed:
    if (options) api->ReleaseSessionOptions(options);
    return 1;
}

size_t ort_shim_count(void *session, int outputs) {
    size_t count = 0;
    OrtStatus *status = outputs ? api->SessionGetOutputCount(session, &count) : api->SessionGetInputCount(session, &count);
    if (status) api->ReleaseStatus(status);
    return count;
}

char *ort_shim_name(void *session, int outputs, size_t at) {
    OrtAllocator *allocator = NULL;
    char *name = NULL, *copy = NULL;
    OrtStatus *status = api->GetAllocatorWithDefaultOptions(&allocator);
    if (!status) status = outputs ? api->SessionGetOutputName(session, at, allocator, &name)
                                  : api->SessionGetInputName(session, at, allocator, &name);
    if (status) { api->ReleaseStatus(status); return NULL; }
    size_t size = strlen(name) + 1;
    copy = malloc(size);
    if (copy) memcpy(copy, name, size);
    status = api->AllocatorFree(allocator, name);
    if (status) api->ReleaseStatus(status);
    return copy;
}

int ort_shim_run(void *session, const char *const *names, const ort_tensor *inputs, size_t count,
                 const char *const *wanted, ort_tensor *outputs, size_t wanted_count, char *why, size_t size) {
    OrtValue *given[16] = {0}, *made[16] = {0};
    if (count > 16 || wanted_count > 16) { snprintf(why, size, "over 16 tensors"); return 1; }
    for (size_t i = 0; i < count; i++) {
        size_t bytes = inputs[i].count * (inputs[i].type == ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64 ? 8 : 4);
        TRY(api->CreateTensorWithDataAsOrtValue(memory, (void *)inputs[i].data, bytes, inputs[i].shape, inputs[i].rank,
                                                (ONNXTensorElementDataType)inputs[i].type, &given[i]));
    }
    TRY(api->Run(session, NULL, names, (const OrtValue *const *)given, count, wanted, wanted_count, made));
    for (size_t i = 0; i < wanted_count; i++) {
        OrtTensorTypeAndShapeInfo *info = NULL;
        ONNXTensorElementDataType type;
        void *data = NULL;
        TRY(api->GetTensorTypeAndShape(made[i], &info));
        OrtStatus *status = api->GetTensorElementType(info, &type);
        if (!status) status = api->GetDimensionsCount(info, &outputs[i].rank);
        if (!status && outputs[i].rank <= 8) status = api->GetDimensions(info, outputs[i].shape, outputs[i].rank);
        if (!status) status = api->GetTensorShapeElementCount(info, &outputs[i].count);
        api->ReleaseTensorTypeAndShapeInfo(info);
        TRY(status);
        TRY(api->GetTensorMutableData(made[i], &data));
        outputs[i].type = type;
        outputs[i].data = data;
        outputs[i].owner = made[i];
    }
    for (size_t i = 0; i < count; i++) api->ReleaseValue(given[i]);
    return 0;
failed:
    for (size_t i = 0; i < 16; i++) {
        if (given[i]) api->ReleaseValue(given[i]);
        if (made[i]) api->ReleaseValue(made[i]);
    }
    return 1;
}

void ort_shim_free(ort_tensor *tensor) {
    if (tensor->owner) api->ReleaseValue(tensor->owner);
    tensor->owner = NULL;
}

void ort_shim_close(void *session) { api->ReleaseSession(session); }
