/* format_napi.cpp - NAPI wrapper for the HarmonyOS format converters.
 *
 * Exposes async entry points to ArkTS (all run on the libuv worker pool):
 *   convertFormatAsync(input, output, kind, onProgress?) -> Promise<{code,message}>
 *     kind 0 = AZW/AZW3/MOBI -> EPUB
 *     kind 1 = DOC           -> HTML
 *     kind 2 = CBR           -> CBZ
 *     kind 3 = AZW4          -> PDF
 *     kind 4 = image folder  -> CBZ
 *   archiveListAsync(path)                  -> Promise<string JSON>
 *   archiveExtractAsync(path, entry, out)   -> Promise<{code,message}>
 *
 * The output path is used exactly as given; the ArkTS side writes to a
 * ".tmp" path and renames on success. onProgress is optional and delivered
 * through a threadsafe function.
 *
 * Registration: RegisterFormatConvert(env, exports) is called from
 * mupdf_napi.cpp Init().
 */
#include <napi/native_api.h>

#include <cstdint>
#include <string>

#include "hr_format.h"

namespace {

struct ConvertJob {
    std::string in;
    std::string out;
    int kind = 0;
    int rc = HR_FMT_OK;
    int skipped = 0;
    char err[256] = {0};
    napi_deferred deferred = nullptr;
    napi_threadsafe_function tsfn = nullptr;
};

static std::string GetStrArg(napi_env env, napi_value v)
{
    napi_valuetype t = napi_undefined;
    napi_typeof(env, v, &t);
    if (t != napi_string) {
        return std::string();
    }
    size_t len = 0;
    napi_get_value_string_utf8(env, v, nullptr, 0, &len);
    std::string out(len, '\0');
    if (len > 0) {
        napi_get_value_string_utf8(env, v, &out[0], len + 1, &len);
        out.resize(len);
    }
    return out;
}

static void ProgressCallJs(napi_env env, napi_value jsCb, void * /*context*/, void *data)
{
    if (env != nullptr && jsCb != nullptr) {
        int pct = static_cast<int>(reinterpret_cast<intptr_t>(data));
        napi_value arg = nullptr;
        napi_value undefinedVal = nullptr;
        napi_get_undefined(env, &undefinedVal);
        napi_create_int32(env, pct, &arg);
        napi_call_function(env, undefinedVal, jsCb, 1, &arg, nullptr);
    }
}

static void ProgressTrampoline(int percent, void *user)
{
    auto *job = static_cast<ConvertJob *>(user);
    if (job != nullptr && job->tsfn != nullptr) {
        napi_call_threadsafe_function(job->tsfn,
            reinterpret_cast<void *>(static_cast<intptr_t>(percent)),
            napi_tsfn_nonblocking);
    }
}

/* Fail a queued job: reject the already-created promise (a synchronous
 * throw would leave ArkTS waiting forever, V-04) and release the progress
 * threadsafe function before deleting the job (V-05). */
static void FailQueuedJob(napi_env env, ConvertJob *job, const char *code)
{
    napi_value errVal = nullptr;
    napi_create_string_utf8(env, code, NAPI_AUTO_LENGTH, &errVal);
    if (job->deferred != nullptr) {
        napi_reject_deferred(env, job->deferred, errVal);
        job->deferred = nullptr;
    }
    if (job->tsfn != nullptr) {
        napi_release_threadsafe_function(job->tsfn, napi_tsfn_release);
        job->tsfn = nullptr;
    }
    delete job;
}

static void ConvertExecute(napi_env /*env*/, void *data)
{
    auto *job = static_cast<ConvertJob *>(data);
    job->err[0] = '\0';
    switch (job->kind) {
    case 0:
        job->rc = hr_convert_mobi(job->in.c_str(), job->out.c_str(),
                                  ProgressTrampoline, job, job->err, sizeof(job->err));
        break;
    case 1:
        job->rc = hr_convert_doc(job->in.c_str(), job->out.c_str(), job->err, sizeof(job->err));
        break;
    case 2:
        job->rc = hr_convert_cbr(job->in.c_str(), job->out.c_str(),
                                 ProgressTrampoline, job, &job->skipped,
                                 job->err, sizeof(job->err));
        break;
    case 3:
        job->rc = hr_convert_azw4(job->in.c_str(), job->out.c_str(), job->err, sizeof(job->err));
        break;
    case 4:
        job->rc = hr_pack_cbz(job->in.c_str(), job->out.c_str(),
                              ProgressTrampoline, job, job->err, sizeof(job->err));
        break;
    default:
        job->rc = HR_FMT_UNSUPPORTED;
        break;
    }
}

static void ConvertComplete(napi_env env, napi_status status, void *data)
{
    auto *job = static_cast<ConvertJob *>(data);
    if (job->tsfn != nullptr) {
        napi_release_threadsafe_function(job->tsfn, napi_tsfn_release);
        job->tsfn = nullptr;
    }
    if (job->deferred != nullptr) {
        if (status == napi_cancelled) {
            napi_value e = nullptr;
            napi_create_string_utf8(env, "CANCELLED", NAPI_AUTO_LENGTH, &e);
            napi_reject_deferred(env, job->deferred, e);
        } else {
            napi_value obj = nullptr;
            napi_value rcVal = nullptr;
            napi_value msgVal = nullptr;
            napi_create_object(env, &obj);
            napi_create_int32(env, job->rc, &rcVal);
            napi_create_string_utf8(env, job->err, NAPI_AUTO_LENGTH, &msgVal);
            napi_set_named_property(env, obj, "code", rcVal);
            napi_set_named_property(env, obj, "message", msgVal);
            napi_value skipVal = nullptr;
            napi_create_int32(env, job->skipped, &skipVal);
            napi_set_named_property(env, obj, "skipped", skipVal);
            napi_resolve_deferred(env, job->deferred, obj);
        }
    }
    delete job;
}

/* convertFormatAsync(input, output, kind, onProgress?) -> Promise<{code,message}> */
static napi_value ConvertFormatAsync(napi_env env, napi_callback_info info)
{
    size_t argc = 4;
    napi_value args[4];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 3) {
        napi_throw_type_error(env, nullptr, "convertFormatAsync(input, output, kind[, onProgress]) required");
        return nullptr;
    }

    auto *job = new ConvertJob();
    job->in = GetStrArg(env, args[0]);
    job->out = GetStrArg(env, args[1]);
    if (napi_get_value_int32(env, args[2], &job->kind) != napi_ok) {
        delete job;
        napi_throw_type_error(env, nullptr, "kind must be a number");
        return nullptr;
    }
    if (job->in.empty() || job->out.empty()) {
        delete job;
        napi_throw_type_error(env, nullptr, "input and output paths are required");
        return nullptr;
    }
    if (job->kind < 0 || job->kind > 4) {
        delete job;
        napi_throw_type_error(env, nullptr, "kind out of range (0..4)");
        return nullptr;
    }

    if (argc >= 4) {
        napi_valuetype pt = napi_undefined;
        napi_typeof(env, args[3], &pt);
        if (pt == napi_function) {
            napi_value name = nullptr;
            napi_create_string_utf8(env, "hr_format_progress", NAPI_AUTO_LENGTH, &name);
            if (napi_create_threadsafe_function(env, args[3], nullptr, name, 0, 1, nullptr,
                    nullptr, nullptr, ProgressCallJs, &job->tsfn) != napi_ok) {
                job->tsfn = nullptr; /* progress is best effort */
            }
        }
    }

    napi_value deferredVal = nullptr;
    if (napi_create_promise(env, &job->deferred, &deferredVal) != napi_ok || job->deferred == nullptr) {
        if (job->tsfn != nullptr) {
            napi_release_threadsafe_function(job->tsfn, napi_tsfn_release);
        }
        delete job;
        napi_throw_error(env, "PROMISE_FAILED", "cannot create promise");
        return nullptr;
    }

    napi_async_work work = nullptr;
    napi_value nameVal = nullptr;
    napi_create_string_utf8(env, "hr_format_convert", NAPI_AUTO_LENGTH, &nameVal);
    if (napi_create_async_work(env, nullptr, nameVal, ConvertExecute, ConvertComplete, job, &work) != napi_ok ||
        work == nullptr) {
        FailQueuedJob(env, job, "WORK_FAILED");
        return deferredVal;
    }
    if (napi_queue_async_work(env, work) != napi_ok) {
        napi_delete_async_work(env, work);
        FailQueuedJob(env, job, "QUEUE_FAILED");
        return deferredVal;
    }
    return deferredVal;
}

/* ------------------------------------------------------------------ */
/* archive browsing                                                    */
/* ------------------------------------------------------------------ */

struct ArchiveJob {
    int op = 0; /* 0 = list, 1 = extract */
    std::string in;
    std::string entry;
    std::string out;
    int rc = HR_FMT_OK;
    std::string json;
    char err[256] = {0};
    napi_deferred deferred = nullptr;
};

/* Archive counterpart of FailQueuedJob (no progress channel). */
static void FailArchiveJob(napi_env env, ArchiveJob *job, const char *code)
{
    napi_value errVal = nullptr;
    napi_create_string_utf8(env, code, NAPI_AUTO_LENGTH, &errVal);
    if (job->deferred != nullptr) {
        napi_reject_deferred(env, job->deferred, errVal);
        job->deferred = nullptr;
    }
    delete job;
}

static void ArchiveExecute(napi_env /*env*/, void *data)
{
    auto *job = static_cast<ArchiveJob *>(data);
    job->err[0] = '\0';
    if (job->op == 0) {
        char *json = nullptr;
        job->rc = hr_archive_list(job->in.c_str(), &json, job->err, sizeof(job->err));
        if (job->rc == HR_FMT_OK && json != nullptr) {
            job->json.assign(json);
            hr_free(json);
        } else if (json != nullptr) {
            hr_free(json);
        }
    } else {
        job->rc = hr_archive_extract(job->in.c_str(), job->entry.c_str(), job->out.c_str(),
                                     job->err, sizeof(job->err));
    }
}

static void ArchiveComplete(napi_env env, napi_status status, void *data)
{
    auto *job = static_cast<ArchiveJob *>(data);
    if (job->deferred != nullptr) {
        if (status == napi_cancelled) {
            napi_value e = nullptr;
            napi_create_string_utf8(env, "CANCELLED", NAPI_AUTO_LENGTH, &e);
            napi_reject_deferred(env, job->deferred, e);
        } else if (job->op == 0 && job->rc == HR_FMT_OK) {
            napi_value jsonVal = nullptr;
            napi_create_string_utf8(env, job->json.c_str(), job->json.size(), &jsonVal);
            napi_resolve_deferred(env, job->deferred, jsonVal);
        } else {
            napi_value obj = nullptr;
            napi_value rcVal = nullptr;
            napi_value msgVal = nullptr;
            napi_create_object(env, &obj);
            napi_create_int32(env, job->rc, &rcVal);
            napi_create_string_utf8(env, job->err, NAPI_AUTO_LENGTH, &msgVal);
            napi_set_named_property(env, obj, "code", rcVal);
            napi_set_named_property(env, obj, "message", msgVal);
            napi_resolve_deferred(env, job->deferred, obj);
        }
    }
    delete job;
}

static napi_value StartArchiveJob(napi_env env, ArchiveJob *job, const char *workName)
{
    napi_value deferredVal = nullptr;
    if (napi_create_promise(env, &job->deferred, &deferredVal) != napi_ok || job->deferred == nullptr) {
        delete job;
        napi_throw_error(env, "PROMISE_FAILED", "cannot create promise");
        return nullptr;
    }
    napi_async_work work = nullptr;
    napi_value nameVal = nullptr;
    napi_create_string_utf8(env, workName, NAPI_AUTO_LENGTH, &nameVal);
    if (napi_create_async_work(env, nullptr, nameVal, ArchiveExecute, ArchiveComplete, job, &work) != napi_ok ||
        work == nullptr) {
        FailArchiveJob(env, job, "WORK_FAILED");
        return deferredVal;
    }
    if (napi_queue_async_work(env, work) != napi_ok) {
        napi_delete_async_work(env, work);
        FailArchiveJob(env, job, "QUEUE_FAILED");
        return deferredVal;
    }
    return deferredVal;
}

/* archiveListAsync(path) -> Promise<string JSON> */
static napi_value ArchiveListAsync(napi_env env, napi_callback_info info)
{
    size_t argc = 1;
    napi_value args[1];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 1) {
        napi_throw_type_error(env, nullptr, "archiveListAsync(path) required");
        return nullptr;
    }
    auto *job = new ArchiveJob();
    job->op = 0;
    job->in = GetStrArg(env, args[0]);
    if (job->in.empty()) {
        delete job;
        napi_throw_type_error(env, nullptr, "path is required");
        return nullptr;
    }
    return StartArchiveJob(env, job, "hr_archive_list");
}

/* archiveExtractAsync(path, entry, out) -> Promise<{code,message}> */
static napi_value ArchiveExtractAsync(napi_env env, napi_callback_info info)
{
    size_t argc = 3;
    napi_value args[3];
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc < 3) {
        napi_throw_type_error(env, nullptr, "archiveExtractAsync(path, entry, out) required");
        return nullptr;
    }
    auto *job = new ArchiveJob();
    job->op = 1;
    job->in = GetStrArg(env, args[0]);
    job->entry = GetStrArg(env, args[1]);
    job->out = GetStrArg(env, args[2]);
    if (job->in.empty() || job->entry.empty() || job->out.empty()) {
        delete job;
        napi_throw_type_error(env, nullptr, "path, entry and out are required");
        return nullptr;
    }
    return StartArchiveJob(env, job, "hr_archive_extract");
}

} // namespace

/* Called from mupdf_napi.cpp Init() to register the converter exports. */
napi_value RegisterFormatConvert(napi_env env, napi_value exports)
{
    napi_property_descriptor desc[] = {
        {"convertFormatAsync", nullptr, ConvertFormatAsync, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"archiveListAsync", nullptr, ArchiveListAsync, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"archiveExtractAsync", nullptr, ArchiveExtractAsync, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}
