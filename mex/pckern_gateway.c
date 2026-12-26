/* pckern: the MEX gateway between MATLAB and the pckern engine library.
 * SPDX-License-Identifier: Apache-2.0
 *
 * Internal. The callers are phasecont.Model, phasecont.internal.Run and the
 * tests. The library is loaded at run time from the folder of this MEX file
 * (pckern.dll, libpckern.so or libpckern.dylib), and every command calls one
 * member of the table that pc_api_v1() returns (crates/pc-ffi/include/pckern.h).
 *
 * Build: mex -R2018a -I<repo>/crates/pc-ffi/include -output pckern pckern_gateway.c
 * (add -ldl on Linux). buildtool mex does this.
 *
 * Commands (indexes are 0-based, as in the C ABI; the MATLAB classes convert):
 *   [v, lib] = pckern("version")
 *   pckern("panic")                       always raises phasecont:engine:panic
 *   r = pckern("panic_in_worker")         run_poll on r raises the panic
 *   [m, diag, msg] = pckern("model_from_ode", text)   msg: last_error on a model error
 *   pckern("model_compile", m [, opts])
 *   info = pckern("model_info", m)
 *   f = pckern("model_rhs", m, x, p)       a model that uses t raises nonAutonomous
 *   f = pckern("model_rhs", m, x, p, t)    f(x, p, t); t is a real double scalar
 *   F = pckern("model_rhs_batch", m, X, p [, t])   X is n-by-k, one point per column; F is n-by-k
 *   [u, ev] = pckern("model_equilibrium", m, u0, p, opts)
 *   [U, E, res, status] = pckern("model_equilibrium_many", m, U0, p, opts)   U0 n-by-K;
 *                                          U n-by-K, E n-by-K complex, res and status 1-by-K
 *   J = pckern("model_jacobian", m, u, p, opts)   n-by-n; opts "" or {"iterate":k}
 *   [J, bad] = pckern("model_jacobian_batch", m, U, p, opts)   U n-by-k; J n-by-n-by-k;
 *                                          bad: 1-based column of a numeric refusal, or 0
 *   r = pckern("run_start", m, problem, u0, p)
 *   status = pckern("run_poll", r)
 *   rows = pckern("run_copy", r, branch, what, start, count, stride)
 *   pckern("run_cancel", r)
 *   json = pckern("import", format, text [, optsJson])   format "sbml" or "matlab"; json
 *                                          holds the result or the error
 *   json = pckern("ens_devices")           backends and devices as JSON
 *   e = pckern("ens_start", m, job, x0, p) x0 and p are vectors, member after member
 *   status = pckern("ens_poll", e)         JSON; a run that failed raises its error
 *   v = pckern("ens_copy", e, what, count) count-by-1 double, what is PC_ENS_*
 *   pckern("ens_cancel", e)
 *   json = pckern("latex", kind, doc)      kind "pgfplots" or "table", doc is JSON text;
 *                                          json holds ok, tex and data_files, or the error
 *   pckern("free", h)                      also frees an ensemble handle
 *   b = pckern("codec", "encode", A)       A real double matrix; b a uint8 row (xor1, SPEC 8af-4)
 *   A = pckern("codec", "decode", b, r, c) b uint8; A an r-by-c double; bad bytes raise
 *                                          phasecont:engine:badArg with "xor1:" text
 *   old = pckern("debug_struct_size", n)   test only: treat the table as n bytes long
 *                                          (0 restores the library's struct_size)
 *
 * The three test commands (panic, panic_in_worker and debug_struct_size) are
 * built only with -DPC_TEST_HOOKS. Without it they are unknown commands.
 * Only the test fixture builds an instrumented gateway.
 *
 * Only this thread (the MATLAB thread) calls mx* and mex* functions. The
 * library returns error codes, and the gateway raises phasecont:engine:<kind>.
 */
#if !defined(_WIN32) && !defined(_GNU_SOURCE)
#define _GNU_SOURCE 1
#endif

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <dlfcn.h>
#include <limits.h>
#include <stdlib.h>
#endif

#if defined(__linux__) && defined(__x86_64__)
/* glibc 2.34 moved the dl* functions into libc.so.6 under the version
 * GLIBC_2.34, so a MEX file built on a current distro would not load on glibc
 * 2.28 (RHEL 8). Bind them to the GLIBC_2.2.5 versions, which every glibc
 * since 2.2.5 provides. scripts/check-glibc checks the result. */
__asm__(".symver dlopen,dlopen@GLIBC_2.2.5");
__asm__(".symver dlsym,dlsym@GLIBC_2.2.5");
__asm__(".symver dlerror,dlerror@GLIBC_2.2.5");
__asm__(".symver dladdr,dladdr@GLIBC_2.2.5");
#endif

#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "mex.h"
#include "pckern.h"

#ifdef _WIN32
#define PC_LIB_NAME "pckern.dll"
#elif defined(__APPLE__)
#define PC_LIB_NAME "libpckern.dylib"
#else
#define PC_LIB_NAME "libpckern.so"
#endif

#ifdef _WIN32
#define PC_PATH_MAX 32768
#elif defined(PATH_MAX)
#define PC_PATH_MAX (PATH_MAX + 64)
#else
#define PC_PATH_MAX 4160
#endif

static const pc_api_v1_t *g_api = NULL;
/* The table length the gateway trusts: the library's struct_size, or a
 * smaller value that debug_struct_size set to test the checks below. */
static uint32_t g_struct_size = 0;
static char g_lib_path[3 * PC_PATH_MAX]; /* UTF-8 path of the loaded library */

/* Formats the message first and passes it as an argument, so a "%" in it
 * is never read as a format directive. Does not return. */
static void fail(const char *id, const char *fmt, ...)
{
    char buf[4096];
    int n;
    va_list ap;
    va_start(ap, fmt);
    n = vsnprintf(buf, sizeof buf, fmt, ap);
    va_end(ap);
    if (n >= (int)sizeof buf) {
        /* Truncated: drop a UTF-8 sequence that was cut in the middle. */
        size_t i = sizeof buf - 1;
        while (i > 0 && ((unsigned char)buf[i - 1] & 0xC0) == 0x80)
            i--;
        if (i > 0) {
            unsigned char lead = (unsigned char)buf[i - 1];
            size_t need = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC0 ? 2 : 1;
            if (need > 1 && sizeof buf - 1 - (i - 1) < need)
                buf[i - 1] = '\0';
        }
    }
    mexErrMsgIdAndTxt(id, "%s", buf);
}

static void bad_arg(const char *fmt, const char *what)
{
    fail("phasecont:engine:badArg", fmt, what);
}

static const char *kind_id(int32_t rc)
{
    switch (rc) {
    case PC_ERR_PANIC: return "phasecont:engine:panic";
    case PC_ERR_BAD_ARG: return "phasecont:engine:badArg";
    case PC_ERR_BAD_HANDLE: return "phasecont:engine:badHandle";
    case PC_ERR_INTERNAL: return "phasecont:engine:internal";
    case PC_ERR_MODEL: return "phasecont:engine:model";
    case PC_ERR_BAD_PROBLEM: return "phasecont:engine:badProblem";
    case PC_ERR_NON_AUTONOMOUS: return "phasecont:engine:nonAutonomous";
    case PC_ERR_NUMERIC: return "phasecont:engine:numeric";
    case PC_ERR_GPU_UNAVAILABLE: return "phasecont:engine:gpuUnavailable";
    case PC_ERR_GPU_COMPILE: return "phasecont:engine:gpuCompile";
    case PC_ERR_GPU_LAUNCH: return "phasecont:engine:gpuLaunch";
    case PC_ERR_GPU_TIMEOUT: return "phasecont:engine:gpuTimeout";
    case PC_ERR_UNSUPPORTED_MODEL: return "phasecont:engine:unsupportedModel";
    default: return NULL;
    }
}

/* Raises the error for a nonzero code. Free Rust strings before calling,
 * since mexErrMsgIdAndTxt does not return. */
static void check(int32_t rc)
{
    const char *msg, *id;
    if (rc == PC_OK)
        return;
    msg = g_api->last_error();
    if (!msg || !msg[0])
        msg = "(no message)";
    id = kind_id(rc);
    if (!id)
        fail("phasecont:engine:unknown", "unknown error code %d: %s", (int)rc, msg);
    fail(id, "%s", msg);
}

/* check() for a request of many columns. A numeric refusal of column done+1 (done < k)
 * gets that column added to its text. */
static void check_column(int32_t rc, size_t done, size_t k)
{
    const char *msg;
    if (rc == PC_ERR_NUMERIC && done < k) {
        msg = g_api->last_error();
        if (msg && msg[0])
            fail(kind_id(rc), "%s, column %zu", msg, done + 1);
    }
    check(rc);
}

/* ---- Loader ------------------------------------------------------------ */

#ifdef _WIN32

static void to_utf8(const wchar_t *w, char *out, int out_size)
{
    if (WideCharToMultiByte(CP_UTF8, 0, w, -1, out, out_size, NULL, NULL) == 0)
        out[0] = '\0';
}

static void fail_win32(const char *what, DWORD err)
{
    wchar_t sysw[1024];
    char sys[3 * 1024];
    const char *insert;
    DWORD n = FormatMessageW(FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS, NULL,
                             err, 0, sysw, ARRAYSIZE(sysw), NULL);
    while (n > 0 && (sysw[n - 1] == L'\r' || sysw[n - 1] == L'\n' || sysw[n - 1] == L' '))
        sysw[--n] = L'\0';
    sys[0] = '\0';
    if (n > 0)
        to_utf8(sysw, sys, (int)sizeof sys);
    if (sys[0] == '\0')
        strcpy_s(sys, sizeof sys, "unknown error");
    /* The inserts are not filled in. In these calls %1 is the library. */
    insert = strstr(sys, "%1");
    fail("phasecont:engine:load", "%s: %.*s%s%s (Windows error %lu). Reinstall the toolbox.",
         what, insert ? (int)(insert - sys) : (int)strlen(sys), sys, insert ? "pckern.dll" : "",
         insert ? insert + 2 : "", (unsigned long)err);
}

/* Loads pckern.dll from the folder of this MEX file. */
static const pc_api_v1_t *open_library(void)
{
    static wchar_t path[PC_PATH_MAX];
    static char what[3 * PC_PATH_MAX + 64];
    static char p8[3 * PC_PATH_MAX];
    const wchar_t *dll = L"pckern.dll";
    HMODULE self = NULL, lib;
    DWORD len;
    wchar_t *slash;
    FARPROC sym;
    pc_api_v1_fn entry;

    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                                GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            (LPCWSTR)(void *)&open_library, &self))
        fail_win32("cannot find the MEX file's own module", GetLastError());
    len = GetModuleFileNameW(self, path, ARRAYSIZE(path));
    if (len == 0 || len >= ARRAYSIZE(path))
        fail_win32("cannot read the MEX file's path", GetLastError());
    slash = wcsrchr(path, L'\\');
    if (!slash || (size_t)(slash + 1 - path) + wcslen(dll) + 1 > ARRAYSIZE(path))
        fail("phasecont:engine:load", "unexpected MEX file path");
    wcscpy_s(slash + 1, ARRAYSIZE(path) - (size_t)(slash + 1 - path), dll);
#ifdef PC_TEST_HOOKS
    /* Reuse the tested DLL; Windows keeps it mapped until MATLAB exits. */
    len = GetEnvironmentVariableW(L"PHASECONT_TEST_LIBRARY", path, ARRAYSIZE(path));
    if (!len || len >= ARRAYSIZE(path))
        fail("phasecont:engine:load", "the test fixture must name its engine library");
#endif
    to_utf8(path, p8, (int)sizeof p8);

    lib = LoadLibraryExW(path, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
    if (!lib) {
        DWORD err = GetLastError();
        snprintf(what, sizeof what, "cannot load %s", p8);
        fail_win32(what, err);
    }
    sym = GetProcAddress(lib, PC_API_V1_SYMBOL);
    if (!sym)
        fail_win32("pckern.dll has no pc_api_v1 export", GetLastError());
    memcpy(&entry, &sym, sizeof entry);
    strcpy_s(g_lib_path, sizeof g_lib_path, p8);
    return entry();
}

#else /* POSIX */

static const pc_api_v1_t *open_library(void)
{
    static char path[PC_PATH_MAX];
    Dl_info info;
    void *self, *lib, *sym;
    void (*fn)(int, mxArray **, int, const mxArray **) = mexFunction;
    const char *name = PC_LIB_NAME;
    static char resolved[PC_PATH_MAX];
    const char *self_path, *slash, *err;
    size_t dir_len;
    pc_api_v1_fn entry;

    memcpy(&self, &fn, sizeof self);
    if (!dladdr(self, &info) || !info.dli_fname)
        fail("phasecont:engine:load", "cannot find the MEX file's own path");
    /* Resolve symlinks and relative names so the sibling library is found
     * next to the real file. */
    self_path = realpath(info.dli_fname, resolved) ? resolved : info.dli_fname;
    slash = strrchr(self_path, '/');
    if (!slash)
        fail("phasecont:engine:load", "the MEX file's path \"%s\" has no folder", self_path);
    dir_len = (size_t)(slash + 1 - self_path);
    if (dir_len + strlen(name) + 1 > sizeof path)
        fail("phasecont:engine:load", "the MEX file's path is too long");
    memcpy(path, self_path, dir_len);
    strcpy(path + dir_len, name);

    lib = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!lib) {
        err = dlerror();
        fail("phasecont:engine:load", "cannot load %s: %s", path, err ? err : "unknown error");
    }
    sym = dlsym(lib, PC_API_V1_SYMBOL);
    if (!sym) {
        err = dlerror();
        fail("phasecont:engine:load", "%s has no pc_api_v1 export: %s", path,
             err ? err : "unknown error");
    }
    memcpy(&entry, &sym, sizeof entry);
    memcpy(g_lib_path, path, strlen(path) + 1);
    return entry();
}

#endif

/* Loads the library on first use. The library is never unloaded (no
 * FreeLibrary, no dlclose): run worker threads and rayon threads may still
 * run its code, so it stays loaded until MATLAB exits. A failure leaves
 * g_api NULL, so the next call tries again. */
static void load_api(void)
{
    const pc_api_v1_t *api;
    if (g_api)
        return;
    api = open_library();
    /* pc_api_v1 returns NULL only when its panic barrier caught a panic.
     * There is no table yet, so last_error cannot be read here. */
    if (!api)
        fail("phasecont:engine:load",
             "%s: pc_api_v1 returned NULL (a panic inside it was caught)", PC_LIB_NAME);
    /* Members appended after model_jacobian (codec, model_rhs_many,
     * model_jacobian_many and model_equilibrium_many) may be missing from an
     * older library; the command that uses one checks has_member first. */
    if (api->abi_version != (uint32_t)PC_ABI_VERSION ||
        api->struct_size < (uint32_t)offsetof(pc_api_v1_t, codec))
        fail("phasecont:engine:load",
             "%s ABI mismatch: abi_version %u, struct_size %u, gateway expects %u and at least %u",
             PC_LIB_NAME, (unsigned)api->abi_version, (unsigned)api->struct_size,
             (unsigned)PC_ABI_VERSION, (unsigned)offsetof(pc_api_v1_t, codec));
    g_api = api;
    g_struct_size = api->struct_size;
}

/* True when the table is long enough to hold the member that ends at
 * offset `end`. Read a later member only after this check. */
static int has_member(size_t end)
{
    return (size_t)g_struct_size >= end;
}

/* ---- Argument helpers --------------------------------------------------- */

static int is_char_row(const mxArray *a)
{
    return mxIsChar(a) && mxGetNumberOfDimensions(a) == 2 && mxGetM(a) <= 1;
}

/* Returns a UTF-8 copy of a char row vector or string scalar. Free with mxFree.
 * The C Matrix API shows every string array as 1x1, even string.empty, so a
 * string goes through convertStringsToChars, which returns a char row only
 * for a string scalar. U+0000 in the text is badArg, since it would cut the
 * C string short. */
static char *get_text(const mxArray *a, const char *what)
{
    mxArray *c = NULL;
    char *s;
    const mxChar *chars;
    size_t k, n;
    if (mxIsClass(a, "string")) {
        mxArray *in = (mxArray *)a;
        mxArray *err = mexCallMATLABWithTrap(1, &c, 1, &in, "convertStringsToChars");
        if (err || !c || !is_char_row(c))
            bad_arg("%s must be a string scalar", what);
        a = c;
    } else if (!is_char_row(a)) {
        bad_arg("%s must be a character vector or string scalar", what);
    }
    chars = mxGetChars(a);
    n = mxGetNumberOfElements(a);
    for (k = 0; k < n; k++) {
        if (chars[k] == 0)
            bad_arg("%s contains U+0000, which text arguments cannot hold", what);
    }
    s = mxArrayToUTF8String(a);
    if (c)
        mxDestroyArray(c);
    if (!s)
        bad_arg("%s could not be converted to UTF-8", what);
    return s;
}

/* A real, full double vector in any orientation (empty allowed). Never NULL. */
static const double *get_vec(const mxArray *a, const char *what, size_t *len)
{
    static const double none = 0.0;
    const double *d;
    if (!mxIsDouble(a) || mxIsComplex(a) || mxIsSparse(a) || mxGetNumberOfDimensions(a) != 2)
        bad_arg("%s must be a real, full double vector", what);
    if (mxGetNumberOfElements(a) > 0 && mxGetM(a) != 1 && mxGetN(a) != 1)
        bad_arg("%s must be a vector, not a matrix", what);
    *len = mxGetNumberOfElements(a);
    d = mxGetDoubles(a);
    return d ? d : &none;
}

/* A real, full double matrix of rows-by-cols (either may be 0). Never NULL. */
static const double *get_mat(const mxArray *a, const char *what, size_t *rows, size_t *cols)
{
    static const double none = 0.0;
    const double *d;
    if (!mxIsDouble(a) || mxIsComplex(a) || mxIsSparse(a) || mxGetNumberOfDimensions(a) != 2)
        bad_arg("%s must be a real, full double matrix", what);
    *rows = mxGetM(a);
    *cols = mxGetN(a);
    d = mxGetDoubles(a);
    return d ? d : &none;
}

static double get_real_scalar(const mxArray *a, const char *what)
{
    if (!mxIsDouble(a) || mxIsComplex(a) || mxIsSparse(a) || mxGetNumberOfElements(a) != 1)
        bad_arg("%s must be a real double scalar", what);
    return *mxGetDoubles(a);
}

static size_t get_size(const mxArray *a, const char *what)
{
    double v = get_real_scalar(a, what);
    if (!(v >= 0.0 && v <= 9007199254740992.0) || v != (double)(size_t)v)
        bad_arg("%s must be a non-negative integer", what);
    return (size_t)v;
}

static uint32_t get_u32(const mxArray *a, const char *what)
{
    size_t v = get_size(a, what);
    if (v > UINT32_MAX)
        bad_arg("%s is too large", what);
    return (uint32_t)v;
}

static uint64_t get_handle(const mxArray *a)
{
    if (!mxIsUint64(a) || mxIsComplex(a) || mxGetNumberOfElements(a) != 1)
        fail("phasecont:engine:badArg", "a handle must be a real uint64 scalar");
    return *mxGetUint64s(a);
}

static mxArray *uint64_scalar(uint64_t v)
{
    mxArray *a = mxCreateNumericMatrix(1, 1, mxUINT64_CLASS, mxREAL);
    *mxGetUint64s(a) = v;
    return a;
}

/* Decodes one code point from UTF-8 and advances *p. Invalid, overlong,
 * surrogate, out-of-range and truncated sequences give U+FFFD and consume
 * the bytes that cannot belong to a valid sequence. */
static uint32_t next_code_point(const unsigned char **p, const unsigned char *end)
{
    const unsigned char *q = *p;
    unsigned char c = *q++;
    uint32_t cp, min;
    int extra, k;
    if (c < 0x80) {
        *p = q;
        return c;
    }
    if (c >= 0xC2 && c <= 0xDF) { extra = 1; cp = c & 0x1F; min = 0x80; }
    else if (c >= 0xE0 && c <= 0xEF) { extra = 2; cp = c & 0x0F; min = 0x800; }
    else if (c >= 0xF0 && c <= 0xF4) { extra = 3; cp = c & 0x07; min = 0x10000; }
    else { *p = q; return 0xFFFD; }
    for (k = 0; k < extra; k++) {
        if (q >= end || (*q & 0xC0) != 0x80) {
            *p = q;
            return 0xFFFD;
        }
        cp = (cp << 6) | (*q++ & 0x3F);
    }
    *p = q;
    if (cp < min || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF))
        return 0xFFFD;
    return cp;
}

/* Builds a 1-by-N char row from UTF-8 text. Code points above U+FFFF become
 * surrogate pairs. mxCreateString would read each byte as one character. */
static mxArray *utf8_to_char(const char *s)
{
    const unsigned char *b = (const unsigned char *)s, *end = b + strlen(s), *q;
    size_t units = 0;
    mwSize dims[2];
    mxArray *a;
    mxChar *out;
    for (q = b; q < end;)
        units += next_code_point(&q, end) > 0xFFFF ? 2 : 1;
    dims[0] = 1;
    dims[1] = (mwSize)units;
    a = mxCreateCharArray(2, dims);
    out = mxGetChars(a);
    for (q = b; q < end;) {
        uint32_t cp = next_code_point(&q, end);
        if (cp > 0xFFFF) {
            cp -= 0x10000;
            *out++ = (mxChar)(0xD800 + (cp >> 10));
            *out++ = (mxChar)(0xDC00 + (cp & 0x3FF));
        } else {
            *out++ = (mxChar)cp;
        }
    }
    return a;
}

/* What the engine handed out and MATLAB does not hold yet. A failed mx allocation
 * leaves the MEX call at once, so the next call frees what is still here. */
static char *g_pending_str;
static uint64_t g_pending_handle;

static void release_pending(void)
{
    if (g_pending_str)
        g_api->free_string(g_pending_str);
    g_pending_str = NULL;
    if (g_pending_handle)
        (void)g_api->free_handle(g_pending_handle);
    g_pending_handle = 0;
}

/* Copies a Rust string into a MATLAB char array and frees the Rust copy. */
static mxArray *take_rust_string(char *s)
{
    mxArray *a;
    g_pending_str = s;
    a = utf8_to_char(s ? s : "");
    g_api->free_string(s);
    g_pending_str = NULL;
    return a;
}

static void need_args(int nrhs, int lo, int hi, const char *cmd)
{
    if (nrhs < lo || nrhs > hi) {
        if (lo == hi)
            fail("phasecont:engine:badArg",
                 "pckern(\"%s\", ...) takes %d input(s) after the command", cmd, lo - 1);
        fail("phasecont:engine:badArg",
             "pckern(\"%s\", ...) takes %d to %d inputs after the command", cmd, lo - 1,
             hi - 1);
    }
}

static void need_outs(int nlhs, int max, const char *cmd)
{
    if (nlhs > max)
        fail("phasecont:engine:badArg", "pckern(\"%s\", ...) returns at most %d output(s)", cmd,
             max);
}

/* ---- Commands ----------------------------------------------------------- */

static void cmd_version(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    const char *v;
    (void)prhs;
    need_args(nrhs, 1, 1, "version");
    need_outs(nlhs, 2, "version");
    v = g_api->version();
    if (!v)
        fail("phasecont:engine:internal", "version() returned NULL");
    plhs[0] = utf8_to_char(v);
    if (nlhs > 1)
        plhs[1] = utf8_to_char(g_lib_path);
}

#ifdef PC_TEST_HOOKS
static void cmd_panic(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    uint64_t run = 0;
    (void)plhs; (void)prhs;
    need_args(nrhs, 1, 1, "panic");
    need_outs(nlhs, 0, "panic");
    check(g_api->debug_panic(0, &run));
    fail("phasecont:engine:internal", "debug_panic(0) did not panic");
}

static void cmd_panic_in_worker(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    uint64_t run = 0;
    (void)prhs;
    need_args(nrhs, 1, 1, "panic_in_worker");
    need_outs(nlhs, 1, "panic_in_worker");
    check(g_api->debug_panic(1, &run));
    plhs[0] = uint64_scalar(run);
}
#endif /* PC_TEST_HOOKS */

static void cmd_model_from_ode(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    char *text, *diag = NULL;
    uint64_t m = 0;
    char *msg_copy = NULL;
    int32_t rc;
    need_args(nrhs, 2, 2, "model_from_ode");
    need_outs(nlhs, 3, "model_from_ode");
    text = get_text(prhs[1], "the model text");
    rc = g_api->model_from_ode(text, strlen(text), &m, &diag);
    mxFree(text);
    if (rc != PC_OK && rc != PC_ERR_MODEL) {
        g_api->free_string(diag);
        check(rc);
    }
    g_pending_str = diag;
    g_pending_handle = rc == PC_OK ? m : 0;
    /* Read last_error before any other library call. A lowering failure
     * has no error entry in the diagnostics, only this text. */
    if (rc == PC_ERR_MODEL && nlhs > 2) {
        const char *e = g_api->last_error();
        size_t n = e ? strlen(e) : 0;
        msg_copy = (char *)mxMalloc(n + 1);
        memcpy(msg_copy, e ? e : "", n + 1);
    }
    /* A model error is not raised: phasecont.Model formats the diagnostics. */
    plhs[0] = uint64_scalar(rc == PC_OK ? m : 0);
    if (nlhs > 1)
        plhs[1] = take_rust_string(diag);
    else
        g_api->free_string(diag);
    g_pending_str = NULL; /* freed by both branches above */
    if (nlhs > 2) {
        plhs[2] = utf8_to_char(msg_copy ? msg_copy : "");
        if (msg_copy)
            mxFree(msg_copy);
    }
    g_pending_handle = 0;
}

/* pckern("import", "sbml"|"matlab", text [, optionsJson]) -> resultJson.
 * An import the library refuses (PC_ERR_MODEL) is not raised here. The JSON
 * holds the error id, kind, message and position, and the MATLAB caller raises
 * phasecont:import:<kind> from it. Any other failure is raised here. */
static void cmd_import(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    char *fmt, *text, *opts = NULL, *json = NULL;
    uint32_t format = 0;
    int32_t rc;
    need_args(nrhs, 3, 4, "import");
    need_outs(nlhs, 1, "import");
    fmt = get_text(prhs[1], "the import format");
    if (strcmp(fmt, "sbml") == 0)
        format = PC_IMPORT_SBML;
    else if (strcmp(fmt, "matlab") == 0)
        format = PC_IMPORT_MATLAB;
    else
        fail("phasecont:engine:badArg", "import format must be \"sbml\" or \"matlab\", got \"%s\"",
             fmt);
    mxFree(fmt);
    text = get_text(prhs[2], "the text to import");
    if (nrhs == 4)
        opts = get_text(prhs[3], "the import options");
    rc = g_api->import(format, text, strlen(text), opts && opts[0] ? opts : NULL, &json);
    mxFree(text);
    if (opts)
        mxFree(opts);
    if (rc != PC_OK && rc != PC_ERR_MODEL) {
        g_api->free_string(json);
        check(rc);
    }
    plhs[0] = take_rust_string(json);
}

/* pckern("latex", "pgfplots"|"table", docJson) -> resultJson.
 * A document the renderer rejects (PC_ERR_BAD_PROBLEM) is not raised here. The
 * JSON holds ok=false and the error id, kind and message, and the MATLAB caller
 * raises phasecont:latex:<kind> from it. Any other failure is raised here. */
static void cmd_latex(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    char *kind_name, *doc, *json = NULL;
    uint32_t kind = 0;
    int32_t rc;
    need_args(nrhs, 3, 3, "latex");
    need_outs(nlhs, 1, "latex");
    kind_name = get_text(prhs[1], "the latex kind");
    if (strcmp(kind_name, "pgfplots") == 0)
        kind = PC_LATEX_PGFPLOTS;
    else if (strcmp(kind_name, "table") == 0)
        kind = PC_LATEX_TABLE;
    else
        fail("phasecont:engine:badArg", "latex kind must be \"pgfplots\" or \"table\", got \"%s\"",
             kind_name);
    mxFree(kind_name);
    doc = get_text(prhs[2], "the latex document");
    rc = g_api->latex_render(kind, doc, &json);
    mxFree(doc);
    if (rc != PC_OK && rc != PC_ERR_BAD_PROBLEM) {
        g_api->free_string(json);
        check(rc);
    }
    plhs[0] = take_rust_string(json);
}

static void cmd_model_compile(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    uint64_t m;
    char *opts = NULL;
    int32_t rc;
    (void)plhs;
    need_args(nrhs, 2, 3, "model_compile");
    need_outs(nlhs, 0, "model_compile");
    m = get_handle(prhs[1]);
    if (nrhs == 3)
        opts = get_text(prhs[2], "opts");
    rc = g_api->model_compile(m, opts && opts[0] ? opts : NULL);
    if (opts)
        mxFree(opts);
    check(rc);
}

static void cmd_model_info(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    char *json = NULL;
    int32_t rc;
    need_args(nrhs, 2, 2, "model_info");
    need_outs(nlhs, 1, "model_info");
    rc = g_api->model_info(get_handle(prhs[1]), &json);
    if (rc != PC_OK) {
        g_api->free_string(json);
        check(rc);
    }
    plhs[0] = take_rust_string(json);
}

static void cmd_model_rhs(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    uint64_t m;
    const double *x, *p;
    size_t nx, np;
    double t = 0.0;
    mxArray *f;
    need_args(nrhs, 4, 5, "model_rhs");
    need_outs(nlhs, 1, "model_rhs");
    m = get_handle(prhs[1]);
    x = get_vec(prhs[2], "x", &nx);
    p = get_vec(prhs[3], "p", &np);
    if (nrhs == 5)
        t = get_real_scalar(prhs[4], "t");
    f = mxCreateDoubleMatrix(nx, 1, mxREAL);
    if (nrhs == 5)
        check(g_api->model_rhs_t(m, t, x, nx, p, np, mxGetDoubles(f), nx));
    else
        check(g_api->model_rhs(m, x, nx, p, np, mxGetDoubles(f), nx));
    plhs[0] = f;
}

/* The right-hand side at every column of X, in one MEX call. With a pckern that has
 * model_rhs_many (SPEC 8ai-1b) all columns go to the model thread in one request;
 * otherwise the loop runs here over model_rhs or model_rhs_t. Both paths give the
 * bits of the single call at each column and raise the first refused column's error,
 * which rhsGaps relies on. The columns are contiguous, so each call reads and writes
 * in place. */
static void cmd_model_rhs_batch(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    uint64_t m;
    const double *x, *p;
    double *out;
    size_t n, k, np, j, done = 0;
    double t = 0.0;
    mxArray *f;
    int32_t rc;
    need_args(nrhs, 4, 5, "model_rhs_batch");
    need_outs(nlhs, 1, "model_rhs_batch");
    m = get_handle(prhs[1]);
    x = get_mat(prhs[2], "X", &n, &k);
    p = get_vec(prhs[3], "p", &np);
    if (nrhs == 5)
        t = get_real_scalar(prhs[4], "t");
    /* K = 0 is the empty result on both paths, with no handle, row or length error. */
    if (k == 0) {
        plhs[0] = mxCreateDoubleMatrix(n, 0, mxREAL);
        return;
    }
    if (n == 0)
        bad_arg("%s", "X needs at least one row");
    f = mxCreateDoubleMatrix(n, k, mxREAL);
    out = mxGetDoubles(f);
    if (has_member(offsetof(pc_api_v1_t, model_rhs_many) + sizeof g_api->model_rhs_many) &&
        g_api->model_rhs_many) {
        rc = g_api->model_rhs_many(m, nrhs == 5 ? &t : NULL, x, n, k, p, np, out, n, &done);
        if (rc != 0)
            mxDestroyArray(f);
        check_column(rc, done, k);
    } else {
        for (j = 0; j < k; j++) {
            if (nrhs == 5)
                rc = g_api->model_rhs_t(m, t, x + j * n, n, p, np, out + j * n, n);
            else
                rc = g_api->model_rhs(m, x + j * n, n, p, np, out + j * n, n);
            if (rc != 0)
                mxDestroyArray(f);
            check_column(rc, j, k);
        }
    }
    plhs[0] = f;
}

static void cmd_model_equilibrium(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    uint64_t m;
    const double *u0, *p;
    size_t n, np, k;
    char *opts;
    mxArray *u, *ev;
    double *eig;
    mxComplexDouble *z;
    int32_t rc;
    need_args(nrhs, 5, 5, "model_equilibrium");
    need_outs(nlhs, 2, "model_equilibrium");
    m = get_handle(prhs[1]);
    u0 = get_vec(prhs[2], "u0", &n);
    p = get_vec(prhs[3], "p", &np);
    opts = get_text(prhs[4], "opts");
    u = mxCreateDoubleMatrix(n, 1, mxREAL);
    eig = (double *)mxCalloc(2 * n + 1, sizeof(double));
    rc = g_api->model_equilibrium(m, u0, n, p, np, opts[0] ? opts : NULL, mxGetDoubles(u), n,
                                  eig, 2 * n);
    mxFree(opts);
    check(rc);
    ev = mxCreateDoubleMatrix(n, 1, mxCOMPLEX);
    z = mxGetComplexDoubles(ev);
    for (k = 0; k < n; k++) {
        z[k].real = eig[k];
        z[k].imag = eig[n + k];
    }
    mxFree(eig);
    plhs[0] = u;
    if (nlhs > 1)
        plhs[1] = ev;
    else
        mxDestroyArray(ev);
}

/* Gives the caller the first nlhs of the count arrays of out, and at least one, and
 * destroys the rest: plhs has no room past them. */
static void give_outs(int nlhs, mxArray *plhs[], mxArray *const out[], int count)
{
    int i;
    plhs[0] = out[0];
    for (i = 1; i < count; i++) {
        if (i < nlhs)
            plhs[i] = out[i];
        else
            mxDestroyArray(out[i]);
    }
}

/* model_equilibrium from every column of U0 in one request (SPEC 8ai-2). U and E hold
 * the point and its eigenvalues (or multipliers) per start, res the residual and status
 * 0 or PC_ERR_NUMERIC. A failed start has NaN columns. It needs model_equilibrium_many,
 * since model_equilibrium gives no residual. K = 0 returns empty outputs before any call. */
static void cmd_model_equilibrium_many(int nlhs, mxArray *plhs[], int nrhs,
                                       const mxArray *prhs[])
{
    uint64_t m;
    const double *u0, *p;
    size_t n, k, np, i, j;
    char *opts;
    mxArray *u, *ev, *res, *status;
    mxArray *out[4];
    double *eig;
    mxComplexDouble *z;
    int32_t rc;
    need_args(nrhs, 5, 5, "model_equilibrium_many");
    need_outs(nlhs, 4, "model_equilibrium_many");
    if (!has_member(offsetof(pc_api_v1_t, model_equilibrium_many) +
                    sizeof g_api->model_equilibrium_many) ||
        !g_api->model_equilibrium_many)
        fail("phasecont:engine:load",
             "%s has no model_equilibrium_many entry (struct_size %u): the engine library is "
             "older than this gateway, so reinstall PhaseCont",
             PC_LIB_NAME, (unsigned)g_struct_size);
    m = get_handle(prhs[1]);
    u0 = get_mat(prhs[2], "U0", &n, &k);
    p = get_vec(prhs[3], "p", &np);
    opts = get_text(prhs[4], "opts");
    u = mxCreateDoubleMatrix(n, k, mxREAL);
    ev = mxCreateDoubleMatrix(n, k, mxCOMPLEX);
    res = mxCreateDoubleMatrix(1, k, mxREAL);
    status = mxCreateNumericMatrix(1, k, mxINT32_CLASS, mxREAL);
    out[0] = u;
    out[1] = ev;
    out[2] = res;
    out[3] = status;
    if (k == 0) {
        mxFree(opts);
        give_outs(nlhs, plhs, out, 4);
        return;
    }
    eig = (double *)mxCalloc(2 * n * k + 1, sizeof(double));
    rc = g_api->model_equilibrium_many(m, u0, n, k, p, np, opts[0] ? opts : NULL,
                                       mxGetDoubles(u), n, eig, 2 * n, mxGetDoubles(res), 1,
                                       mxGetInt32s(status), 1);
    mxFree(opts);
    if (rc != 0) {
        mxFree(eig);
        mxDestroyArray(u);
        mxDestroyArray(ev);
        mxDestroyArray(res);
        mxDestroyArray(status);
    }
    check(rc);
    z = mxGetComplexDoubles(ev);
    for (j = 0; j < k; j++) {
        for (i = 0; i < n; i++) {
            z[j * n + i].real = eig[2 * n * j + i];
            z[j * n + i].imag = eig[2 * n * j + n + i];
        }
    }
    mxFree(eig);
    give_outs(nlhs, plhs, out, 4);
}

static void cmd_model_jacobian(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    uint64_t m;
    const double *u, *p;
    size_t n, np;
    char *opts;
    mxArray *jac;
    int32_t rc;
    need_args(nrhs, 5, 5, "model_jacobian");
    need_outs(nlhs, 1, "model_jacobian");
    m = get_handle(prhs[1]);
    u = get_vec(prhs[2], "u", &n);
    p = get_vec(prhs[3], "p", &np);
    opts = get_text(prhs[4], "opts");
    /* Column-major, as MATLAB stores an n-by-n matrix. */
    jac = mxCreateDoubleMatrix(n, n, mxREAL);
    rc = g_api->model_jacobian(m, u, n, p, np, opts[0] ? opts : NULL, mxGetDoubles(jac), n * n);
    mxFree(opts);
    if (rc != 0)
        mxDestroyArray(jac);
    check(rc);
    plhs[0] = jac;
}

/* The Jacobian at every column of U, as an n-by-n-by-k array (SPEC 8ai-1). With a
 * pckern that has model_jacobian_many (SPEC 8ai-1b) all columns go to the model thread
 * in one request; otherwise the loop runs here over model_jacobian. Both paths give the
 * bits of model_jacobian at each slice. With two outputs, a numeric refusal stops at
 * that column, its slice is 0 and bad is its 1-based column. */
static void cmd_model_jacobian_batch(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    uint64_t m;
    const double *u, *p;
    size_t n, k, np, j = 0;
    mwSize dims[3];
    char *opts;
    mxArray *jac;
    double *out;
    double bad = 0.0;
    int32_t rc = 0;
    need_args(nrhs, 5, 5, "model_jacobian_batch");
    need_outs(nlhs, 2, "model_jacobian_batch");
    m = get_handle(prhs[1]);
    u = get_mat(prhs[2], "U", &n, &k);
    p = get_vec(prhs[3], "p", &np);
    opts = get_text(prhs[4], "opts");
    dims[0] = n;
    dims[1] = n;
    dims[2] = k;
    /* K = 0 is the empty result on both paths, with no handle, row or length error. */
    if (k == 0) {
        mxFree(opts);
        plhs[0] = mxCreateNumericArray(3, dims, mxDOUBLE_CLASS, mxREAL);
        if (nlhs > 1)
            plhs[1] = mxCreateDoubleScalar(0.0);
        return;
    }
    if (n == 0) {
        mxFree(opts);
        bad_arg("%s", "U needs at least one row");
    }
    jac = mxCreateNumericArray(3, dims, mxDOUBLE_CLASS, mxREAL);
    out = mxGetDoubles(jac);
    if (has_member(offsetof(pc_api_v1_t, model_jacobian_many) +
                   sizeof g_api->model_jacobian_many) &&
        g_api->model_jacobian_many) {
        size_t done = 0;
        rc = g_api->model_jacobian_many(m, u, n, k, p, np, opts[0] ? opts : NULL, out, n * n,
                                        &done);
        j = done;
    } else {
        for (j = 0; j < k; j++) {
            rc = g_api->model_jacobian(m, u + j * n, n, p, np, opts[0] ? opts : NULL,
                                       out + j * n * n, n * n);
            if (rc != 0)
                break;
        }
    }
    mxFree(opts);
    if (rc != 0) {
        /* The pre-checks return the single call's code, so a refusal before any
         * column gives the same result on both paths. done < k whenever rc != 0. */
        if (rc != PC_ERR_NUMERIC || nlhs < 2 || j >= k) {
            mxDestroyArray(jac);
            check(rc);
        }
        /* The refused slice may hold part of a result; the SPEC says it is 0. */
        memset(out + j * n * n, 0, n * n * sizeof(double));
        bad = (double)(j + 1);
    }
    plhs[0] = jac;
    if (nlhs > 1)
        plhs[1] = mxCreateDoubleScalar(bad);
}

static void cmd_run_start(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    mxArray *out;
    uint64_t m, run = 0;
    char *problem;
    const double *u0, *p;
    size_t nu, np;
    int32_t rc;
    need_args(nrhs, 5, 5, "run_start");
    need_outs(nlhs, 1, "run_start");
    m = get_handle(prhs[1]);
    problem = get_text(prhs[2], "the problem");
    u0 = get_vec(prhs[3], "u0", &nu);
    p = get_vec(prhs[4], "p", &np);
    /* Made first: an allocation that fails after the start would lose the run. */
    out = uint64_scalar(0);
    rc = g_api->run_start(m, problem, u0, nu, p, np, &run);
    mxFree(problem);
    check(rc);
    *mxGetUint64s(out) = run;
    plhs[0] = out;
}

static void cmd_run_poll(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    char *json = NULL;
    int32_t rc;
    need_args(nrhs, 2, 2, "run_poll");
    need_outs(nlhs, 1, "run_poll");
    rc = g_api->run_poll(get_handle(prhs[1]), &json);
    if (rc != PC_OK) {
        g_api->free_string(json);
        check(rc);
    }
    plhs[0] = take_rust_string(json);
}

static void cmd_run_copy(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    uint64_t r;
    uint32_t branch, what;
    size_t start, count, stride, rows = 0, total;
    mxArray *out;
    need_args(nrhs, 7, 7, "run_copy");
    need_outs(nlhs, 1, "run_copy");
    r = get_handle(prhs[1]);
    branch = get_u32(prhs[2], "branch");
    what = get_u32(prhs[3], "what");
    start = get_size(prhs[4], "start");
    count = get_size(prhs[5], "count");
    stride = get_size(prhs[6], "stride");
    if (stride == 0)
        bad_arg("%s must be positive", "stride");
    if (count > SIZE_MAX / stride)
        bad_arg("%s * stride overflows", "count");
    total = count * stride;
    /* Callers clamp count to the point count from the status JSON. A huge
     * count raises MATLAB's out-of-memory error, not a phasecont ID. */
    /* Each column is one C row: MATLAB is column-major and the rows are
     * contiguous. Shrink to the rows written after the call. The call runs
     * for count = 0 too, so the handle and branch are always checked; the
     * engine accepts a NULL buffer of length 0. The engine needs total to
     * equal count times the run's stride, so a wrong stride is badArg. */
    out = mxCreateDoubleMatrix(stride, count, mxREAL);
    check(g_api->run_copy(r, branch, what, start, count, total > 0 ? mxGetDoubles(out) : NULL,
                          total, &rows));
    if (rows > count)
        fail("phasecont:engine:internal", "run_copy reported %zu rows for %zu requested", rows,
             count);
    mxSetN(out, rows);
    plhs[0] = out;
}

static void cmd_run_cancel(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    (void)plhs;
    need_args(nrhs, 2, 2, "run_cancel");
    need_outs(nlhs, 0, "run_cancel");
    check(g_api->run_cancel(get_handle(prhs[1])));
}

static void cmd_ens_devices(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    char *json = NULL;
    int32_t rc;
    (void)prhs;
    need_args(nrhs, 1, 1, "ens_devices");
    need_outs(nlhs, 1, "ens_devices");
    rc = g_api->ens_devices(&json);
    if (rc != PC_OK) {
        g_api->free_string(json);
        check(rc);
    }
    plhs[0] = take_rust_string(json);
}

static void cmd_ens_start(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    mxArray *out;
    uint64_t m, ens = 0;
    char *job;
    const double *x0, *p;
    size_t nx, np;
    int32_t rc;
    need_args(nrhs, 5, 5, "ens_start");
    need_outs(nlhs, 1, "ens_start");
    m = get_handle(prhs[1]);
    job = get_text(prhs[2], "the ensemble job");
    x0 = get_vec(prhs[3], "x0", &nx);
    p = get_vec(prhs[4], "p", &np);
    out = uint64_scalar(0); /* made first, as in run_start */
    rc = g_api->ens_start(m, job, x0, nx, p, np, &ens);
    mxFree(job);
    check(rc);
    *mxGetUint64s(out) = ens;
    plhs[0] = out;
}

static void cmd_ens_poll(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    char *json = NULL;
    int32_t rc;
    need_args(nrhs, 2, 2, "ens_poll");
    need_outs(nlhs, 1, "ens_poll");
    rc = g_api->ens_poll(get_handle(prhs[1]), &json);
    if (rc != PC_OK) {
        g_api->free_string(json);
        check(rc);
    }
    plhs[0] = take_rust_string(json);
}

static void cmd_ens_copy(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    uint64_t e;
    uint32_t what;
    size_t count;
    mxArray *out;
    need_args(nrhs, 4, 4, "ens_copy");
    need_outs(nlhs, 1, "ens_copy");
    e = get_handle(prhs[1]);
    what = get_u32(prhs[2], "what");
    count = get_size(prhs[3], "count");
    /* The library wants the exact length for the array, so the caller takes it
     * from the status JSON. A wrong count is badArg. The call runs for count = 0
     * too, so the handle and the selector are always checked. */
    out = mxCreateDoubleMatrix(count, 1, mxREAL);
    check(g_api->ens_copy(e, what, count > 0 ? mxGetDoubles(out) : NULL, count));
    plhs[0] = out;
}

static void cmd_ens_cancel(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    (void)plhs;
    need_args(nrhs, 2, 2, "ens_cancel");
    need_outs(nlhs, 0, "ens_cancel");
    check(g_api->ens_cancel(get_handle(prhs[1])));
}

static void cmd_free(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    (void)plhs;
    need_args(nrhs, 2, 2, "free");
    need_outs(nlhs, 0, "free");
    check(g_api->free_handle(get_handle(prhs[1])));
}

typedef void (*cmd_fn)(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[]);

static void cmd_codec(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    char *op;
    int encode;
    size_t rows, cols, n, nb, used = 0;
    int32_t rc;
    need_args(nrhs, 3, 5, "codec");
    need_outs(nlhs, 1, "codec");
    if (!has_member(offsetof(pc_api_v1_t, codec) + sizeof g_api->codec) || !g_api->codec)
        fail("phasecont:engine:load",
             "%s has no codec entry (struct_size %u): the engine library is older than this "
             "gateway, so reinstall PhaseCont",
             PC_LIB_NAME, (unsigned)g_struct_size);
    op = get_text(prhs[1], "the codec op");
    encode = strcmp(op, "encode") == 0;
    if (!encode && strcmp(op, "decode") != 0) {
        mxFree(op);
        fail("phasecont:engine:badArg", "the codec op must be \"encode\" or \"decode\"");
    }
    mxFree(op);
    if (encode) {
        const double *a;
        uint8_t *buf;
        mxArray *out;
        need_args(nrhs, 3, 3, "codec encode");
        a = get_mat(prhs[2], "the block", &rows, &cols);
        n = rows * cols;
        if (n > SIZE_MAX / 9)
            fail("phasecont:engine:badArg", "the block is too large to encode");
        /* 9 bytes per value always fit; shrink to what was written. */
        buf = (uint8_t *)mxMalloc(n ? 9 * n : 1);
        rc = g_api->codec(PC_CODEC_ENCODE, rows, cols, (double *)a, n, buf, 9 * n, &used);
        if (rc != PC_OK) {
            mxFree(buf);
            check(rc);
        }
        buf = (uint8_t *)mxRealloc(buf, used ? used : 1);
        out = mxCreateNumericMatrix(1, 0, mxUINT8_CLASS, mxREAL);
        mxFree(mxGetUint8s(out));
        mxSetUint8s(out, buf);
        mxSetN(out, used);
        plhs[0] = out;
    } else {
        const mxArray *b;
        mxArray *out;
        need_args(nrhs, 5, 5, "codec decode");
        b = prhs[2];
        if (!mxIsUint8(b) || mxIsComplex(b) || mxIsSparse(b))
            bad_arg("%s must be a real uint8 array", "the bytes");
        nb = mxGetNumberOfElements(b);
        rows = get_size(prhs[3], "rows");
        cols = get_size(prhs[4], "cols");
        if (rows != 0 && cols > SIZE_MAX / rows)
            fail("phasecont:engine:badArg", "xor1: the shape has more values than memory can hold");
        n = rows * cols;
        /* Every value takes at least one byte: refuse before allocating. */
        if (n > nb)
            fail("phasecont:engine:badArg", "xor1: %llu bytes cannot code %llu values",
                 (unsigned long long)nb, (unsigned long long)n);
        out = mxCreateDoubleMatrix(rows, cols, mxREAL);
        rc = g_api->codec(PC_CODEC_DECODE, rows, cols, mxGetDoubles(out), n,
                          (uint8_t *)mxGetUint8s(b), nb, NULL);
        if (rc != PC_OK) {
            mxDestroyArray(out);
            check(rc);
        }
        plhs[0] = out;
    }
}

#ifdef PC_TEST_HOOKS
static void cmd_debug_struct_size(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    uint32_t n, old = g_struct_size;
    need_args(nrhs, 2, 2, "debug_struct_size");
    need_outs(nlhs, 1, "debug_struct_size");
    n = get_u32(prhs[1], "the size");
    if (n > g_api->struct_size)
        fail("phasecont:engine:badArg", "the size is larger than the library's struct_size %u",
             (unsigned)g_api->struct_size);
    g_struct_size = n ? n : g_api->struct_size;
    plhs[0] = mxCreateDoubleScalar((double)old);
}
#endif /* PC_TEST_HOOKS */

static const struct {
    const char *name;
    cmd_fn fn;
} k_cmds[] = {
    {"version", cmd_version},
#ifdef PC_TEST_HOOKS
    {"panic", cmd_panic},
    {"panic_in_worker", cmd_panic_in_worker},
#endif
    {"model_from_ode", cmd_model_from_ode},
    {"model_compile", cmd_model_compile},
    {"model_info", cmd_model_info},
    {"model_rhs", cmd_model_rhs},
    {"model_rhs_batch", cmd_model_rhs_batch},
    {"model_equilibrium", cmd_model_equilibrium},
    {"model_jacobian", cmd_model_jacobian},
    {"model_jacobian_batch", cmd_model_jacobian_batch},
    {"model_equilibrium_many", cmd_model_equilibrium_many},
    {"import", cmd_import},
    {"latex", cmd_latex},
    {"run_start", cmd_run_start},
    {"run_poll", cmd_run_poll},
    {"run_copy", cmd_run_copy},
    {"run_cancel", cmd_run_cancel},
    {"ens_devices", cmd_ens_devices},
    {"ens_start", cmd_ens_start},
    {"ens_poll", cmd_ens_poll},
    {"ens_copy", cmd_ens_copy},
    {"ens_cancel", cmd_ens_cancel},
    {"free", cmd_free},
    {"codec", cmd_codec},
#ifdef PC_TEST_HOOKS
    {"debug_struct_size", cmd_debug_struct_size},
#endif
};

void mexFunction(int nlhs, mxArray *plhs[], int nrhs, const mxArray *prhs[])
{
    char *cmd;
    size_t k;
    if (nrhs < 1)
        fail("phasecont:engine:badArg", "usage: pckern(command, ...)");
    cmd = get_text(prhs[0], "the command");
    for (k = 0; k < sizeof k_cmds / sizeof k_cmds[0]; k++) {
        if (strcmp(cmd, k_cmds[k].name) == 0) {
            mxFree(cmd);
            load_api();
            release_pending();
            k_cmds[k].fn(nlhs, plhs, nrhs, prhs);
            return;
        }
    }
    fail("phasecont:engine:badArg", "unknown pckern command \"%s\"", cmd);
}
