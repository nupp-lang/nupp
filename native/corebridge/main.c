/**
 * @file
 * @brief Loads a native core bundle and invokes its generated entry.
 *
 * The native core's startup transport. It reads a core bundle, maps the
 * bundle's code, data and scratch regions, and enters the Nupp code the
 * bundle carries. That code is Nupp; this file knows no value, frame, task,
 * collector, instruction or optimizer layout.
 *
 * scripts/core-bridge builds it as nupp-core. guard.c and
 * tests/core/bridgecontracts.c include it whole, with main renamed, so they
 * can reach its static functions; guard.c also defines NUPP_CORE_GUARD, which
 * fences scratch and checks that the entry preserves the C ABI.
 */

#ifndef _WIN32

/* MAP_ANONYMOUS, realpath and the rest of POSIX the bridge uses. */
#define _DARWIN_C_SOURCE 1
#define _GNU_SOURCE 1
#endif

#include "reactor.h"
#include "transport.h"
#include "worker.h"
#include "netbridge.h"
#include "entrypacket.h"
#include "../httpcurl/uriidna.h"

#include <errno.h>
#include <limits.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>

#ifdef _WIN32
#include <uv.h>

#include "hostwin64.h"
#else
#include <dlfcn.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <unistd.h>

#include "hostposix.h"
#endif

#ifdef NUPP_CORE_HTTP
#include "../httpcurl/transport.h"
#include <curl/curl.h>
#include <uv.h>
#endif

#ifdef __APPLE__
#include <libkern/OSCacheControl.h>
#endif

/* The runtime a C compiler built is the one stitched code calls. The owned
 * backend's functions keep registers by its own convention. */
#if defined(NUPP_CORE_CATALOG_RUNTIME) && !defined(NUPP_CORE_OWNED_RUNTIME)
#define NUPP_CORE_STITCHES
#include "../corec/stencilcalls.h"
#endif

/* The number of elements in an array the compiler can see the size of. */
#define ARRAY_LENGTH(array) (sizeof(array) / sizeof(*(array)))

/* The bundle's instruction set and C ABI. ARM64 code calls C by the base
 * AAPCS64, makes no variadic call and leaves x18 alone, so one bundle runs on
 * macOS, Linux and Windows ARM64. The two x64 ABIs have distinct bundles. */
enum {
  BUNDLE_ARM64 = 1,
  BUNDLE_WIN64 = 2,
  BUNDLE_SYSV64 = 3,
  BUNDLE_CATALOG = 4
};

#if defined(_WIN32) && (defined(_M_X64) || defined(__x86_64__))
#define HOST_SUPPORTED 1
#define HOST_WIN64_UNWIND 1

enum { HOST_ARCH = BUNDLE_WIN64, INSTRUCTION_BYTES = 1 };
#elif defined(__aarch64__) || defined(__arm64__) || defined(_M_ARM64)
#define HOST_SUPPORTED 1

enum { HOST_ARCH = BUNDLE_ARM64, INSTRUCTION_BYTES = 4 };
#elif defined(__linux__) && defined(__x86_64__)
#define HOST_SUPPORTED 1

enum { HOST_ARCH = BUNDLE_SYSV64, INSTRUCTION_BYTES = 1 };
#else
#define HOST_SUPPORTED 0

enum { HOST_ARCH = 0, INSTRUCTION_BYTES = 1 };
#endif

/* Every word the transport reads or writes is a little-endian uint64. */
enum { WORD_BYTES = 8 };

/* A bundle is BUNDLE_MAGIC, then BUNDLE_FIELDS header words, then the code
 * and data regions and, on Win64 format 2, the function table. Scratch is
 * not stored: it is mapped zeroed. */
#define BUNDLE_MAGIC "NUPPCORE"

enum { MAGIC_BYTES = 8 };

enum bundlefield {
  BUNDLE_VERSION, /* BUNDLE_FORMAT */
  BUNDLE_ARCHITECTURE, /* Host-specific instruction set and ABI. */
  BUNDLE_ENTRY, /* the entry's byte offset within code */
  BUNDLE_CODE_BYTES,
  BUNDLE_DATA_BYTES,
  BUNDLE_SCRATCH_BYTES,
  BUNDLE_OUTPUT_WORDS, /* how many words the entry answers */
  BUNDLE_UNWIND_BYTES, /* zero in format 1 */
  BUNDLE_FIELDS
};

enum {
  BUNDLE_FORMAT = 1,
  BUNDLE_WIN64_UNWIND = 2,
  UNWIND_ENTRY_BYTES = 12,
  HEADER_BYTES = MAGIC_BYTES + BUNDLE_FIELDS * WORD_BYTES,
};

/* Each region is at most REGION bytes and all three together at most twice
 * that. Input and output are each at most MAX_WORDS words. */
static const uint64_t REGION = UINT64_C(1024) * 1024 * 1024;
static const uint64_t MAX_WORDS = UINT64_C(1024) * 1024;

/* The packet's import table: the addresses of the C the Nupp code calls. The
 * I/O pool's six (reactor.h) come first, then the OS loader, then the
 * symbol table guestforeign.nupp fills as it resolves foreign symbols. */
enum import {
  IMPORT_IO_START,
  IMPORT_IO_SUBMIT,
  IMPORT_IO_TAKE,
  IMPORT_IO_FINISH,
  IMPORT_IO_CANCEL,
  IMPORT_IO_SETTLE,
  IMPORT_DLOPEN,
  IMPORT_DLSYM,
  IMPORT_DLCLOSE,
  IMPORT_SYMBOLS,
  IMPORT_COUNT
};

enum { SYMBOL_TABLE_WORDS = 1024 };

/* The entry's status when the guest has already reported, on standard
 * error, an error it did not catch (GUEST_ERROR_STATUS in context.nupp). */
enum { GUEST_ERROR_STATUS = 6 };

/* The bundle the process was started with, which a worker enters again
 * (nupp_core_run_instance). Set once, before any worker can start. */
static const char *instancebundle;

/* The input words the process was entered with, which a worker's instance
 * is entered with too, so it runs in the same collection mode (word 2: a
 * collection at every allocation, or interleaved incremental collection).
 * Set with the bundle; the process frees them only after its workers end. */
static const uint64_t *instancewords;
static size_t instancecount;

/* The directory the bundle was loaded from. The Nupp loader finds it by name
 * through the import table and resolves artifact-relative paths against it. */
#ifdef _WIN32
__declspec(dllexport)
#endif
const char *nupp_core_artifact_directory;
static _Thread_local int retain_guest_backing;
static uint64_t processargumentcount;
static char **processarguments;

/** Returns a UTF-8 argument from the bridge's command line. */
#ifdef _WIN32
__declspec(dllexport)
#endif
const char *nupp_core_argument_at (uint64_t index) {
  return index < processargumentcount ? processarguments[index] : NULL;
}

/** The error number left by the calling thread's last failed C call. */
#ifdef _WIN32
__declspec(dllexport)
#endif
int32_t nupp_core_errno (void) {
  return errno;
}

/* A growable byte buffer C writes into on Nupp's behalf, as a write handler
 * whose data pointer it is: its bytes, how many are used and how many fit,
 * and nonzero `failed` once an append could not be kept. Nupp allocates it
 * in C memory, reads it once the call that wrote it has returned, and
 * releases it (nupp.runtime.core.yamlcodec). */
typedef struct {
  unsigned char *data;
  uint64_t used;
  uint64_t capacity;
  uint64_t failed;
} ByteSink;

/* The capacity a sink's first append allocates, at least. */
enum { SINK_FIRST_BYTES = 256 };

/* The capacity that holds `needed` bytes: `capacity` doubled until it does,
 * or 0 when no size_t can hold it. */
static uint64_t sinkcapacity (uint64_t capacity, uint64_t needed) {
  uint64_t grown = capacity < SINK_FIRST_BYTES ? SINK_FIRST_BYTES : capacity;

  while (grown < needed) {
    if (grown > SIZE_MAX / 2) {
      grown = needed;
      break;
    }

    grown *= 2;
  }

  return grown > SIZE_MAX ? 0 : grown;
}

/* Appends `size` bytes to `sink`, growing it by doubling with realloc. Its
 * signature is libyaml's yaml_write_handler_t, so a C library that can only
 * write through a callback writes here, and no managed code runs. Answers 1,
 * or 0 with `failed` set when the bytes cannot be kept: an allocation or a
 * size that fails, or an earlier failure. */
#ifdef _WIN32
__declspec(dllexport)
#endif
int nuppappendbytes (void *sink, unsigned char *bytes, size_t size) {
  ByteSink *buffer = sink;

  if (!buffer) {
    return 0;
  }

  if (buffer->failed) {
    return 0;
  }

  if (!size) {
    return 1;
  }

  if (!bytes || size > UINT64_MAX - buffer->used) {
    buffer->failed = 1;

    return 0;
  }

  uint64_t needed = buffer->used + size;

  if (needed > buffer->capacity) {
    uint64_t capacity = sinkcapacity(buffer->capacity, needed);
    unsigned char *grown =
        capacity ? realloc(buffer->data, (size_t)capacity) : NULL;

    if (!grown) {
      buffer->failed = 1;

      return 0;
    }

    buffer->data = grown;
    buffer->capacity = capacity;
  }

  memcpy(buffer->data + buffer->used, bytes, size);
  buffer->used = needed;

  return 1;
}

/* Frees what `sink` holds and leaves it empty, ready for another use. */
#ifdef _WIN32
__declspec(dllexport)
#endif
void nuppreleasebytes (void *sink) {
  ByteSink *buffer = sink;

  if (!buffer) {
    return;
  }

  free(buffer->data);
  buffer->data = NULL;
  buffer->used = 0;
  buffer->capacity = 0;
  buffer->failed = 0;
}

/* snprintf at fixed arities: one double, or an int then a double. The
 * runtime's number text calls these rather than snprintf itself, because
 * generated calls place variadic arguments by one ABI, and Apple, AAPCS64
 * and Windows ARM64 each place them differently. */
int32_t nuppsnprintf1 (char *out, uint64_t room, const char *format,
                       double value) {
  return snprintf(out, room > SIZE_MAX ? SIZE_MAX : (size_t)room, format,
                  value);
}

int32_t nuppsnprintf2 (char *out, uint64_t room, const char *format,
                       int64_t count, double value) {
  return snprintf(out, room > SIZE_MAX ? SIZE_MAX : (size_t)room, format,
                  count > INT_MAX ? INT_MAX : (int)count, value);
}

/* A text a C callback is lent as a pair passed by value: its bytes and their
 * length, SIZE_MAX for bytes a NUL ends. WebGPU's WGPUStringView. */
typedef struct {
  const char *data;
  size_t length;
} LentText;

/* A record's words (`nupp.runtime.provider.wgpu`): how many calls it was
 * offered, how many entry bytes it keeps, how many fit and how many calls
 * found no room. Its entries follow. */
enum { KEPT_CALLS, KEPT_USED, KEPT_CAPACITY, KEPT_DROPPED, KEPT_HEADER };

/* An entry's words before its text: the call's two leading arguments and the
 * text's length. The text follows, padded to a word. */
enum { KEPT_ENTRY_WORDS = 3 };

/* Keeps one call in `record`, when there is room for it. */
static void keepcall (uint64_t *record, uint64_t first, uint64_t second,
                      LentText text) {
  if (!record) {
    return;
  }

  size_t length = 0;

  if (text.data) {
    length = text.length == SIZE_MAX ? strlen(text.data) : text.length;
  }

  uint64_t words[KEPT_ENTRY_WORDS] = {first, second, (uint64_t)length};
  uint64_t padded = ((uint64_t)length + 7) / 8 * 8;
  uint64_t bytes = sizeof words + padded;
  uint64_t used = record[KEPT_USED];
  uint64_t capacity = record[KEPT_CAPACITY];

  record[KEPT_CALLS] += 1;

  if (padded < length || used > capacity || bytes > capacity - used) {
    record[KEPT_DROPPED] += 1;

    return;
  }

  unsigned char *entry = (unsigned char *)(record + KEPT_HEADER) + used;

  memcpy(entry, words, sizeof words);

  if (length) {
    memcpy(entry + sizeof words, text.data, length);
  }

  record[KEPT_USED] = used + bytes;
}

/* C callbacks Nupp cannot be entered from, as WebGPU calls them: each keeps
 * the call in the record its first userdata names, which Nupp reads once the
 * call that ran it has returned. Nothing managed runs. A leading argument
 * narrower than a word arrives as the platform passes it, its upper bits
 * unspecified, so the reader masks it. */
#ifdef _WIN32
__declspec(dllexport)
#endif
void nupp_core_keep_pair_text (uint64_t first, uint64_t second, LentText text,
                               void *record, void *unused) {
  (void)unused;
  keepcall(record, first, second, text);
}

#ifdef _WIN32
__declspec(dllexport)
#endif
void nupp_core_keep_text (uint64_t first, LentText text, void *record,
                          void *unused) {
  (void)unused;
  keepcall(record, first, 0, text);
}

/* SDL3's lifecycle events (`SDL_EVENT_TERMINATING`, `SDL_EVENT_LOW_MEMORY`
 * and `SDL_EVENT_WILL_ENTER_BACKGROUND`), whose types are consecutive. SDL3
 * delivers them to an event watch, which may run on another thread, so each
 * sets its own flag and nothing managed runs. */
enum { LIFECYCLE_FIRST = 0x101, LIFECYCLE_EVENTS = 3 };

static atomic_int lifecycleflags[LIFECYCLE_EVENTS];

/* The SDL runtime module's event watch, with SDL3's `SDL_EventFilter`
 * signature: it sets the flag of a lifecycle event and keeps every event. An
 * event starts with its 32-bit type. */
#ifdef _WIN32
__declspec(dllexport)
#endif
bool nupp_core_keep_lifecycle (void *userdata, void *event) {
  (void)userdata;
  uint32_t type = 0;

  if (event) {
    memcpy(&type, event, sizeof type);
  }

  if (type >= LIFECYCLE_FIRST && type - LIFECYCLE_FIRST < LIFECYCLE_EVENTS) {
    atomic_store_explicit(&lifecycleflags[type - LIFECYCLE_FIRST], 1,
                          memory_order_release);
  }

  return true;
}

/* Clears the lifecycle flags and answers which were set, bit N for the
 * event of type LIFECYCLE_FIRST + N. */
#ifdef _WIN32
__declspec(dllexport)
#endif
uint32_t nupp_core_take_lifecycle (void) {
  uint32_t set = 0;

  for (int index = 0; index < LIFECYCLE_EVENTS; index++) {
    if (atomic_exchange_explicit(&lifecycleflags[index], 0,
                                 memory_order_acquire)) {
      set |= UINT32_C(1) << index;
    }
  }

  return set;
}

#ifndef _WIN32

/** The native monotonic clock in nanoseconds. */
uint64_t nupp_core_monotonic_nanos (void) {
#ifdef __APPLE__
  const clockid_t clock = CLOCK_UPTIME_RAW;
#else
  const clockid_t clock = CLOCK_MONOTONIC;
#endif
  struct timespec now;

  if (clock_gettime(clock, &now)) {
    return 0;
  }

  return (uint64_t)now.tv_sec * UINT64_C(1000000000) + (uint64_t)now.tv_nsec;
}
#endif

void nupp_core_retain_guest_backing (void) {
  retain_guest_backing = 1;
}

#ifndef NUPP_CORE_NET
int64_t nuppnetcall (void *scope, uint64_t op, uint64_t key, void *bytes,
                     uint64_t size, uint64_t option) {
  (void)scope;
  (void)op;
  (void)key;
  (void)bytes;
  (void)size;
  (void)option;

  return -ENOSYS;
}

void nuppnetdetach (void *scope) {
  (void)scope;
}
#endif

#ifdef NUPP_CORE_HTTP
static _Thread_local void *http_scope;

/* libcurl's global state is the process's: initialized once, by whichever
 * instance first needs it, and cleaned up when the process's own instance
 * ends (run), after every worker has. */
static uv_once_t curl_once = UV_ONCE_INIT;
static int curl_initialized;

static void initialize_curl (void) {
  curl_initialized = curl_global_init(CURL_GLOBAL_DEFAULT) == CURLE_OK;
}

_Static_assert((int)NUPP_UV_OWNER_ACTIVE == (int)NUPP_HTTP_ACTIVE &&
                   (int)NUPP_UV_OWNER_NATIVE_READY ==
                       (int)NUPP_HTTP_NATIVE_READY &&
                   (int)NUPP_UV_OWNER_MANAGED_READY ==
                       (int)NUPP_HTTP_MANAGED_READY,
               "HTTP owner flags must match the reactor");

int nupp_http_scope_attach (void *scope) {
  if (!scope) {
    return -EINVAL;
  }

  if (http_scope) {
    return http_scope == scope ? 0 : -EBUSY;
  }

  uv_once(&curl_once, initialize_curl);

  if (!curl_initialized) {
    return -EIO;
  }

  int status = nupp_uv_set_owner_driver(nupp_http_owner_step,
                                        nupp_http_owner_ready, scope);

  if (!status) {
    http_scope = scope;
  }

  return status;
}

int nupp_http_scope_detach (void *scope) {
  if (!scope || scope != http_scope) {
    return 0;
  }

  nupp_curl_close_scope((uintptr_t)scope);
  int status = nupp_uv_set_owner_driver(NULL, NULL, NULL);

  if (!status) {
    http_scope = NULL;
  }

  return status;
}
#else
int nupp_http_scope_attach (void *scope) {
  (void)scope;

  return -ENOSYS;
}

int nupp_http_scope_detach (void *scope) {
  (void)scope;

  return 0;
}

/* shortcut: refuse IDNA until the Linux bridge links a converter. */
int32_t nupp_uri_idna_ascii (const char *domain, size_t count, char *out,
                             size_t room) {
  (void)domain;
  (void)count;
  (void)out;
  (void)room;

  return -2;
}
#endif

typedef uint64_t (*Entry)(const uint64_t *packet, uint64_t *output);

#ifdef NUPP_CORE_CATALOG_RUNTIME

/* Entry into the runtime linked into the bridge. */
uint64_t nupp_catalog_entry (const uint64_t *packet, uint64_t *output);
#endif

/* A bundle's header fields, once read and checked. */
struct bundle {
  uint64_t entry, codebytes, databytes, scratchbytes, outputwords, unwindbytes;
  int catalog;
};

/* Where a bundle's regions are mapped. scratch lies within scratchmap,
 * which under the guard is larger than the region the bundle declares. */
struct regions {
  unsigned char *code, *data, *scratchmap, *scratch, *unwind;
  size_t scratchmapbytes;
};

static uint64_t loadle64 (const unsigned char *bytes) {
  uint64_t value = 0;

  for (unsigned i = 0; i < WORD_BYTES; ++i) {
    value |= (uint64_t)bytes[i] << (i * 8);
  }

  return value;
}

static void storele64 (unsigned char *bytes, uint64_t value) {
  for (unsigned i = 0; i < WORD_BYTES; ++i) {
    bytes[i] = (unsigned char)(value >> (i * 8));
  }
}

/* Where a header field lies within a bundle. */
static size_t headeroffset (enum bundlefield field) {
  return MAGIC_BYTES + (size_t)field * WORD_BYTES;
}

static int error (const char *message) {
  fprintf(stderr, "nupp-core: %s\n", message);

  return 1;
}

#ifndef _WIN32

/** The host page size, or zero when the platform cannot provide it. */
uint64_t nupp_core_page_size (void) {
  long size = sysconf(_SC_PAGESIZE);

  return size > 0 ? (uint64_t)size : 0;
}

/** Releases one exact page mapping, returning the host error code. */
uint64_t nupp_core_release_pages (void *region, size_t bytes) {
  return munmap(region, bytes) ? (uint64_t)errno : 0;
}

/** Makes whole mapped pages inaccessible and gives their memory back, as a
 * fresh mapping over them does. Returns the host error code. */
uint64_t nupp_core_guard_pages (void *region, size_t bytes) {
  void *guarded = mmap(region, bytes, PROT_NONE,
                       MAP_PRIVATE | MAP_ANONYMOUS | MAP_FIXED, -1, 0);

  return guarded == MAP_FAILED ? (uint64_t)errno : 0;
}

/** Makes guarded pages readable and writable again; the host commits each
 * as it is first touched. Returns the host error code. */
uint64_t nupp_core_commit_pages (void *region, size_t bytes) {
  return mprotect(region, bytes, PROT_READ | PROT_WRITE) ? (uint64_t)errno : 0;
}
#endif

static void *mapregion (size_t bytes) {
  if (!bytes) {
    return NULL;
  }

#ifdef _WIN32

  return win64_map_pages(bytes);
#else
  void *region = mmap(NULL, bytes, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);

  return region == MAP_FAILED ? NULL : region;
#endif
}

#ifndef _WIN32

/** Maps zeroed pages through the host's anonymous mapping ABI. */
void *nupp_core_map_pages (size_t bytes) {
  return mapregion(bytes);
}
#endif

static void unmap_region (void *region, size_t bytes) {
#ifdef _WIN32
  (void)bytes;
  win64_release_pages(region);
#else
  nupp_core_release_pages(region, bytes);
#endif
}

static FILE *open_path (const char *path, const char *mode) {
#ifdef _WIN32

  /* Launchers pass /dev/null for no input or output, as on POSIX. */
  if (!strcmp(path, "/dev/null")) {
    return _wfopen(L"NUL", mode[0] == 'r' ? L"rb" : L"wb");
  }

  wchar_t *wide = wide_path(path);
  FILE *file = wide ? _wfopen(wide, mode[0] == 'r' ? L"rb" : L"wb") : NULL;
  free(wide);

  return file;
#else
  FILE *file = fopen(path, mode);

  /* What the runtime opens is no child's to inherit: the bundle stays open
   * while its program runs and starts children of its own. */
  if (file) {
    fcntl(fileno(file), F_SETFD, FD_CLOEXEC);
  }

  return file;
#endif
}

static int64_t file_size (FILE *file) {
#ifdef _WIN32
  struct _stat64 info;

  return _fstat64(_fileno(file), &info) ? -1 : info.st_size;
#else
  struct stat info;

  return fstat(fileno(file), &info) ? -1 : info.st_size;
#endif
}

/** Reads a file of whole words into a new array, which the caller frees. */
static int readwords (const char *path, uint64_t **words, size_t *count) {
  FILE *file = open_path(path, "rb");

  if (!file) {
    return error("input cannot be opened");
  }

  int64_t size = file_size(file);

  if (size < 0 || size % WORD_BYTES ||
      (uint64_t)size / WORD_BYTES > MAX_WORDS) {
    fclose(file);

    return error("input must contain bounded complete words");
  }

  size_t bytes = (size_t)size;
  unsigned char *raw = malloc(bytes ? bytes : 1);

  if (!raw) {
    fclose(file);

    return error("input allocation failed");
  }

  int complete = fread(raw, 1, bytes, file) == bytes && fgetc(file) == EOF &&
                 !ferror(file);
  fclose(file);

  if (!complete) {
    free(raw);

    return error("input changed while reading");
  }

  /* Decode in place: each word is read before it is overwritten. */
  *count = bytes / WORD_BYTES;
  *words = (uint64_t *)raw;

  for (size_t i = 0; i < *count; ++i) {
    (*words)[i] = loadle64(raw + i * WORD_BYTES);
  }

  return 0;
}

/** Reads and checks the header of an open bundle filebytes long, leaving the
 * file at the code region. */
static int readheader (FILE *file, int64_t filebytes, struct bundle *bundle) {
  unsigned char header[HEADER_BYTES];

  if (filebytes < HEADER_BYTES ||
      fread(header, 1, HEADER_BYTES, file) != HEADER_BYTES ||
      memcmp(header, BUNDLE_MAGIC, MAGIC_BYTES) != 0) {
    return error("invalid bundle header");
  }

  uint64_t fields[BUNDLE_FIELDS];

  for (unsigned field = 0; field < BUNDLE_FIELDS; ++field) {
    fields[field] = loadle64(header + headeroffset(field));
  }

  bundle->entry = fields[BUNDLE_ENTRY];
  bundle->codebytes = fields[BUNDLE_CODE_BYTES];
  bundle->databytes = fields[BUNDLE_DATA_BYTES];
  bundle->scratchbytes = fields[BUNDLE_SCRATCH_BYTES];
  bundle->outputwords = fields[BUNDLE_OUTPUT_WORDS];
  bundle->unwindbytes = fields[BUNDLE_UNWIND_BYTES];

  uint64_t version = fields[BUNDLE_VERSION];
  int plain = version == BUNDLE_FORMAT && !bundle->unwindbytes;
  int unwind = fields[BUNDLE_ARCHITECTURE] == BUNDLE_WIN64 &&
               version == BUNDLE_WIN64_UNWIND && bundle->unwindbytes &&
               bundle->unwindbytes % UNWIND_ENTRY_BYTES == 0;

  bundle->catalog = 0;

#ifdef NUPP_CORE_CATALOG_RUNTIME
  bundle->catalog = fields[BUNDLE_ARCHITECTURE] == BUNDLE_CATALOG && plain;
#endif

  if (!bundle->catalog &&
      (fields[BUNDLE_ARCHITECTURE] != HOST_ARCH || (!plain && !unwind))) {
    return error("unsupported bundle version, architecture or unwind extent");
  }

  if (bundle->catalog) {
    if (bundle->codebytes != WORD_BYTES || bundle->entry != 0 ||
        !bundle->databytes || !bundle->outputwords) {
      return error("invalid catalog extent");
    }
  }
  else if (!bundle->codebytes || bundle->codebytes % INSTRUCTION_BYTES ||
           bundle->entry % INSTRUCTION_BYTES ||
           bundle->entry >= bundle->codebytes) {
    return error("invalid code extent or entry alignment");
  }

  if (bundle->codebytes > REGION || bundle->databytes > REGION ||
      bundle->scratchbytes > REGION || bundle->outputwords > MAX_WORDS ||
      bundle->unwindbytes > REGION) {
    return error("bundle region exceeds transport limit");
  }

  /* Each region is bounded by now, so neither sum can overflow. */
  uint64_t storedbytes =
      bundle->codebytes + bundle->databytes + bundle->unwindbytes;
  uint64_t mappedbytes = storedbytes + bundle->scratchbytes;

  if (mappedbytes > REGION * 2 ||
      HEADER_BYTES + storedbytes != (uint64_t)filebytes) {
    return error("bundle extent differs from file or exceeds total limit");
  }

  return 0;
}

static int pagesize (size_t *page) {
#ifdef _WIN32
  size_t size = win64_page_size();
#else
  size_t size = (size_t)nupp_core_page_size();
#endif

  if (!size || (size & (size - 1))) {
    return error("invalid host page size");
  }

  *page = size;

  return 0;
}

/** Makes written code executable, and so no longer writable. */
static int protectcode (unsigned char *code, size_t bytes) {
#ifdef _WIN32
  DWORD prior;

  if (!VirtualProtect(code, bytes, PAGE_EXECUTE_READ, &prior)) {
    return error("seal failed");
  }

#else

  if (mprotect(code, bytes, PROT_READ | PROT_EXEC)) {
    return error("seal failed");
  }

#endif

  return 0;
}

/** Makes the instruction cache see code written through the data cache. */
static int flushcode (unsigned char *code, size_t bytes) {
#ifdef _WIN32

  if (!FlushInstructionCache(GetCurrentProcess(), code, bytes)) {
    return error("seal failed");
  }

#elif defined(__APPLE__)
  sys_icache_invalidate(code, bytes);
#else
  __builtin___clear_cache((char *)code, (char *)code + bytes);
#endif

  return 0;
}

/** Makes loaded code executable, and so no longer writable. */
static int sealcode (unsigned char *code, size_t bytes) {
  if (protectcode(code, bytes)) {
    return 1;
  }

  return flushcode(code, bytes);
}

/* What nupp_core_code does. */
enum codeoperation {
  CODE_MAP,
  CODE_PROTECT,
  CODE_FLUSH,
  CODE_FREE,
  CODE_REQUEST,
  CODE_TAKE,
  CODE_FORGET,
  CODE_LOAD,
  CODE_STORE32,
  CODE_STORE64,
  CODE_CALL,
  CODE_HANDLER
};

/* The compile requests a thread's running program has made and its compiler
 * has not taken: each a record Nupp owns (nupp.runtime.core.tiering) and its
 * bytes. A thread's compiler takes only what that thread's program asked
 * for. */
enum { CODE_REQUESTS = 64, CODE_RECORD_BYTES = 256 };

struct coderecord {
  uintptr_t at;
  size_t bytes;
};

static _Thread_local struct coderecord coderequests[CODE_REQUESTS];
static _Thread_local size_t coderequested;

/* The records this thread's compiler took, which it may answer: the newest
 * CODE_REQUESTS of them, as many as one queue holds. */
static _Thread_local struct coderecord codetaken[CODE_REQUESTS];
static _Thread_local size_t codetakencount;

/* Whether the record `record` lies in the `bytes` at `low`. */
static int recordwithin (struct coderecord record, uintptr_t low,
                         uint64_t bytes) {
  return record.at >= low && record.at - low < bytes;
}

/* Drops the records in the `bytes` at `low` from the first `*count` of
 * `records`. */
static void droprecords (struct coderecord *records, size_t *count,
                         uintptr_t low, uint64_t bytes) {
  size_t kept = 0;

  for (size_t at = 0; at < *count; at++) {
    if (!recordwithin(records[at], low, bytes)) {
      records[kept++] = records[at];
    }
  }

  *count = kept;
}

/* The pages CODE_MAP answered and CODE_FREE has not unmapped, each with
 * whether CODE_PROTECT has sealed them. Any thread may map, seal, free or
 * store, so they are read and changed under a lock. */
struct codepages {
  uintptr_t start;
  size_t bytes;
  int sealed;
};

static struct codepages *codepages;
static size_t codepagecount;
static size_t codepagecapacity;
static atomic_flag codepagelock = ATOMIC_FLAG_INIT;

static void lockcodepages (void) {
  while (
      atomic_flag_test_and_set_explicit(&codepagelock, memory_order_acquire)) {
  }
}

static void unlockcodepages (void) {
  atomic_flag_clear_explicit(&codepagelock, memory_order_release);
}

/* Keeps the `bytes` of pages at `start`, which CODE_MAP mapped: 0, or 1
 * when there is no room to. */
static int keepcodepages (void *start, size_t bytes) {
  int failed = 0;

  lockcodepages();

  if (codepagecount == codepagecapacity) {
    size_t capacity = codepagecapacity ? codepagecapacity * 2 : 16;
    struct codepages *grown = realloc(codepages, capacity * sizeof(*grown));

    if (grown) {
      codepages = grown;
      codepagecapacity = capacity;
    }
    else {
      failed = 1;
    }
  }

  if (!failed) {
    codepages[codepagecount++] = (struct codepages){(uintptr_t)start, bytes, 0};
  }

  unlockcodepages();

  return failed;
}

/* Whether the kept pages `pages` overlap the `bytes` at `low`. */
static int pagesoverlap (struct codepages pages, uintptr_t low, size_t bytes) {
  return pages.start < low + bytes && low < pages.start + pages.bytes;
}

/* Seals the kept pages that overlap the `bytes` at `start`, so no store
 * reaches them again. */
static void sealcodepages (const void *start, size_t bytes) {
  lockcodepages();

  for (size_t at = 0; at < codepagecount; at++) {
    if (pagesoverlap(codepages[at], (uintptr_t)start, bytes)) {
      codepages[at].sealed = 1;
    }
  }

  unlockcodepages();
}

/* Forgets the kept pages that overlap the `bytes` at `start`, which are
 * about to be unmapped. */
static void dropcodepages (const void *start, size_t bytes) {
  size_t kept = 0;

  lockcodepages();

  for (size_t at = 0; at < codepagecount; at++) {
    if (!pagesoverlap(codepages[at], (uintptr_t)start, bytes)) {
      codepages[kept++] = codepages[at];
    }
  }

  codepagecount = kept;
  unlockcodepages();
}

/* Whether the `width` bytes at `low` lie in `bytes` that start at `start`. */
static int spanwithin (uintptr_t low, size_t width, uintptr_t start,
                       size_t bytes) {
  return low >= start && bytes >= width && low - start <= bytes - width;
}

/* Stores the low `width` bytes of `word` at `code`: 1, or 0 when they do
 * not lie wholly in pages CODE_MAP answered and CODE_PROTECT has not
 * sealed, nor in a record this thread's compiler took. The store is made
 * under the lock, so no other thread unmaps or seals the pages meanwhile. */
static uint64_t storecode (void *code, uint64_t word, size_t width) {
  uintptr_t low = (uintptr_t)code;
  int allowed = 0;

  if (!code) {
    return 0;
  }

  for (size_t at = 0; at < codetakencount && !allowed; at++) {
    allowed = spanwithin(low, width, codetaken[at].at, codetaken[at].bytes);
  }

  lockcodepages();

  for (size_t at = 0; at < codepagecount && !allowed; at++) {
    allowed = !codepages[at].sealed &&
              spanwithin(low, width, codepages[at].start, codepages[at].bytes);
  }

  if (allowed) {
    if (width == sizeof(uint32_t)) {
      uint32_t narrow = (uint32_t)word;

      memcpy(code, &narrow, sizeof(narrow));
    }
    else {
      memcpy(code, &word, sizeof(word));
    }
  }

  unlockcodepages();

  return allowed;
}

/* The tier-up channel's half of nupp_core_code: nothing here maps, protects
 * or frees. */
static uint64_t codechannel (uint64_t operation, void *code, uint64_t bytes) {
  switch (operation) {
    case CODE_REQUEST:

      if (!code || !bytes || bytes > CODE_RECORD_BYTES ||
          coderequested == CODE_REQUESTS) {
        return 0;
      }

      coderequests[coderequested++] =
          (struct coderecord){(uintptr_t)code, (size_t)bytes};

      return 1;
    case CODE_TAKE: {
      if (!coderequested) {
        return 0;
      }

      struct coderecord first = coderequests[0];

      coderequested--;
      memmove(coderequests, coderequests + 1,
              coderequested * sizeof(coderequests[0]));

      if (codetakencount == CODE_REQUESTS) {
        codetakencount--;
        memmove(codetaken, codetaken + 1,
                codetakencount * sizeof(codetaken[0]));
      }

      codetaken[codetakencount++] = first;

      return (uint64_t)first.at;
    }
    case CODE_FORGET:
      droprecords(coderequests, &coderequested, (uintptr_t)code, bytes);
      droprecords(codetaken, &codetakencount, (uintptr_t)code, bytes);

      return 1;
    case CODE_LOAD: {
      uint64_t word;

      if (!code) {
        return 0;
      }

      memcpy(&word, code, sizeof(word));

      return word;
    }
    case CODE_STORE32:
      return storecode(code, bytes, sizeof(uint32_t));
    case CODE_STORE64:
      return storecode(code, bytes, sizeof(uint64_t));
#ifdef NUPP_CORE_STITCHES
    case CODE_CALL:
      return code ? nuppstencilcall(code, bytes) : 0;
    case CODE_HANDLER:
      return nuppstitchhandler(bytes);
#endif
    default:
      return 0;
  }
}

/* Code is published only in a process started with NUPP_CORE_JIT=1: the
 * no-JIT gate, under which nothing past the bundle becomes executable, is
 * the default. */
static int jitallowed (void) {
  const char *setting = getenv("NUPP_CORE_JIT");

  return setting && !strcmp(setting, "1");
}

/** Publishes code compiled at run time (partial-evaluation compiler,
 * Decision 12): CODE_MAP maps `bytes` of zeroed writable pages and answers
 * their address; CODE_PROTECT makes the pages at `code` executable and no
 * longer writable, CODE_FLUSH synchronizes the instruction cache over them
 * and CODE_FREE unmaps them, each answering 1. Every operation answers 0
 * when refused: under the no-JIT gate, for no bytes or more than a region,
 * or for code that is not at a page boundary. The extent is rounded up to
 * whole pages the same way for every operation on one mapping. Nupp owns
 * what goes in the pages and who holds them (nupp.runtime.core.compiledcode).
 *
 * The rest are the channel between a running program and the compiler it
 * carries, refused under the no-JIT gate like the others. CODE_REQUEST
 * queues the request record of `bytes` (at most CODE_RECORD_BYTES) at `code`
 * for this thread and answers 1, or 0 when the queue is full; CODE_TAKE
 * answers the oldest queued record, or 0 for none; CODE_FORGET drops every
 * queued or taken record in the `bytes` at `code`, which are about to be
 * unmapped. CODE_LOAD answers the word at `code`, and CODE_STORE32 and
 * CODE_STORE64 store `bytes` there as a word of that width and answer 1:
 * how a compiler, which is guest code, reads a request and the bytecode it
 * names, fills the pages it mapped and answers the request. A load checks
 * only that `code` is not null. A store is refused, answering 0, unless its
 * word lies wholly in pages CODE_MAP answered and neither CODE_PROTECT nor
 * CODE_FREE has reached since, or in one of the newest CODE_REQUESTS
 * records this thread's CODE_TAKE answered. CODE_CALL answers the address
 * stitched code reaches what its stencils name by the `bytes` at `code`
 * (native/corec/stencilcalls.h), and CODE_HANDLER that of the interpreter's
 * handler that goes into it at site `bytes`. Both answer 0 when this runtime
 * runs none. */
#ifdef _WIN32
__declspec(dllexport)
#endif
uint64_t nupp_core_code (uint64_t operation, void *code, uint64_t bytes) {
  size_t page;

  if (!jitallowed()) {
    return 0;
  }

  if (operation >= CODE_REQUEST) {
    return codechannel(operation, code, bytes);
  }

  if (!bytes || bytes > REGION || pagesize(&page)) {
    return 0;
  }

  size_t mapped = ((size_t)bytes + page - 1) & ~(page - 1);

  if (operation == CODE_MAP) {
    void *region = mapregion(mapped);

    if (region && keepcodepages(region, mapped)) {
      unmap_region(region, mapped);

      return 0;
    }

    return (uint64_t)(uintptr_t)region;
  }

  unsigned char *pages = code;

  if (!pages || ((uintptr_t)pages & (page - 1))) {
    return 0;
  }

  switch (operation) {
    case CODE_PROTECT:
      sealcodepages(pages, mapped);

      return !protectcode(pages, mapped);
    case CODE_FLUSH:
      return !flushcode(pages, mapped);
    case CODE_FREE:
      dropcodepages(pages, mapped);
      unmap_region(pages, mapped);

      return 1;
    default:
      return 0;
  }
}

#ifdef NUPP_CORE_GUARD

/* The guard maps scratch with an inaccessible page on each side and fills it
 * above a high-water mark with CANARY, which must survive the entry, so an
 * entry that strays outside the scratch it declared fails. The mark comes
 * from CORE_TEST_HIGH_WATER and defaults to the whole region. */
enum { CANARY = 0xa5 };

/* The platform's ABI probe calls the entry with its callee-saved registers
 * set to known values and reports the status and any clobbered registers. */
enum abireport { ABI_REPORT_STATUS, ABI_REPORT_CLOBBERED, ABI_REPORT_WORDS };

extern void nuppabiprobe (Entry entry, const uint64_t *packet, uint64_t *output,
                          uint64_t *report);

static int readhighwater (size_t scratchbytes, size_t *highwater) {
  *highwater = scratchbytes;
  const char *limit = getenv("CORE_TEST_HIGH_WATER");

  if (!limit) {
    return 0;
  }

  char *end;
  errno = 0;
  unsigned long long parsed = strtoull(limit, &end, 10);

  if (errno || !*limit || *end || parsed > scratchbytes) {
    return error("invalid scratch high-water");
  }

  *highwater = (size_t)parsed;

  return 0;
}

/* Scratch rounded up to whole pages, and a guard page on each side. */
static size_t scratchmapbytes (size_t scratchbytes, size_t page) {
  if (!scratchbytes) {
    return 0;
  }

  return ((scratchbytes + page - 1) & ~(page - 1)) + page * 2;
}

/* The scratch the entry may use: everything between the guard pages. */
static size_t usablebytes (size_t mapbytes, size_t page) {
  return mapbytes - page * 2;
}

/* Protects the guard pages, places the entry's scratch between them, and
 * plants the canary. */
static int fencescratch (struct regions *regions, size_t page,
                         size_t highwater) {
  size_t mapbytes = regions->scratchmapbytes;
  unsigned char *mapping = regions->scratchmap;

  if (!mapbytes) {
    return 0;
  }

  regions->scratch = mapping + page;

#ifdef _WIN32
  DWORD prior;

  if (!VirtualProtect(mapping, page, PAGE_NOACCESS, &prior) ||
      !VirtualProtect(mapping + mapbytes - page, page, PAGE_NOACCESS, &prior)) {
#else

  if (mprotect(mapping, page, PROT_NONE) ||
      mprotect(mapping + mapbytes - page, page, PROT_NONE)) {
#endif

    return error("test guard protection failed");
  }

  memset(regions->scratch + highwater, CANARY,
         usablebytes(mapbytes, page) - highwater);

  return 0;
}

static int scratchuntouched (const struct regions *regions, size_t page,
                             size_t highwater) {
  size_t mapbytes = regions->scratchmapbytes;

  if (!mapbytes) {
    return 0;
  }

  for (size_t i = highwater; i < usablebytes(mapbytes, page); ++i) {
    if (regions->scratch[i] != CANARY) {
      return error("scratch high-water canary changed");
    }
  }

  return 0;
}

static int callentry (Entry entry, const uint64_t *packet, uint64_t *output,
                      uint64_t *status) {
  uint64_t report[ABI_REPORT_WORDS] = {0, 0};
  nuppabiprobe(entry, packet, output, report);

  if (report[ABI_REPORT_CLOBBERED]) {
    return error("C ABI preservation failed");
  }

  *status = report[ABI_REPORT_STATUS];

  return 0;
}

#else

/* Without the guard, scratch is exactly the region the bundle declares. */
static int readhighwater (size_t scratchbytes, size_t *highwater) {
  *highwater = scratchbytes;

  return 0;
}

static size_t scratchmapbytes (size_t scratchbytes, size_t page) {
  (void)page;

  return scratchbytes;
}

static int fencescratch (struct regions *regions, size_t page,
                         size_t highwater) {
  (void)page;
  (void)highwater;
  regions->scratch = regions->scratchmap;

  return 0;
}

static int scratchuntouched (const struct regions *regions, size_t page,
                             size_t highwater) {
  (void)regions;
  (void)page;
  (void)highwater;

  return 0;
}

/* The generated entry has no Clang function type descriptor before its code. */
#if defined(__clang__)
__attribute__((no_sanitize("function")))
#endif

static int callentry (Entry entry, const uint64_t *packet, uint64_t *output,
                      uint64_t *status) {
  *status = entry(packet, output);

  return 0;
}

#endif

/** Reads the stored regions, which must end the file. */
static int readregions (FILE *file, const struct bundle *bundle,
                        const struct regions *regions) {
  size_t codebytes = (size_t)bundle->codebytes;
  size_t databytes = (size_t)bundle->databytes;
  size_t unwindbytes = (size_t)bundle->unwindbytes;

  if (fread(regions->code, 1, codebytes, file) != codebytes ||
      (databytes && fread(regions->data, 1, databytes, file) != databytes) ||
      (unwindbytes &&
       fread(regions->unwind, 1, unwindbytes, file) != unwindbytes) ||
      fgetc(file) != EOF || ferror(file)) {
    return error("bundle changed while reading");
  }

  return 0;
}

#ifdef HOST_WIN64_UNWIND

/** The linked table has sorted nonoverlapping code ranges. Its unwind records
 * describe compiler frames and carry no exception handler or chained entry. */
static int registerunwind (const struct bundle *bundle,
                           const struct regions *regions) {
  _Static_assert(sizeof(RUNTIME_FUNCTION) == UNWIND_ENTRY_BYTES,
                 "the stored table uses Win64 RUNTIME_FUNCTION records");
  RUNTIME_FUNCTION *table = (RUNTIME_FUNCTION *)regions->unwind;
  DWORD entries = (DWORD)(bundle->unwindbytes / UNWIND_ENTRY_BYTES);
  DWORD previous = 0;

  for (DWORD index = 0; index < entries; ++index) {
    RUNTIME_FUNCTION function = table[index];
    DWORD offset = function.UnwindData;

    if (function.BeginAddress < previous ||
        function.EndAddress <= function.BeginAddress ||
        function.EndAddress > bundle->codebytes || offset % 4 ||
        offset > bundle->codebytes || bundle->codebytes - offset < 4) {
      return error("invalid Win64 function table");
    }

    const unsigned char *info = regions->code + offset;
    unsigned slots = info[2];
    unsigned bytes = 4 + (slots + slots % 2) * 2;

    if (info[0] != 1 || info[1] > function.EndAddress - function.BeginAddress ||
        bytes > bundle->codebytes - offset) {
      return error("invalid Win64 unwind record");
    }

    previous = function.EndAddress;
  }

  if (!RtlAddFunctionTable(table, entries, (DWORD64)(uintptr_t)regions->code)) {
    return error("could not register Win64 function table");
  }

  return 0;
}

#endif

/** Builds the packet for a loaded bundle and calls its entry. */
static int enter (const struct bundle *bundle, const struct regions *regions,
                  const uint64_t *words, size_t count, uint64_t *symbols,
                  uint64_t *output, uint64_t *status) {
  uint64_t imports[IMPORT_COUNT] = {
      [IMPORT_IO_START] = (uintptr_t)nuppiostart,
      [IMPORT_IO_SUBMIT] = (uintptr_t)nuppiosubmit,
      [IMPORT_IO_TAKE] = (uintptr_t)nuppiotake,
      [IMPORT_IO_FINISH] = (uintptr_t)nuppiofinish,
      [IMPORT_IO_CANCEL] = (uintptr_t)nuppiocancel,
      [IMPORT_IO_SETTLE] = (uintptr_t)nuppiosettle,
#ifdef _WIN32
      [IMPORT_DLOPEN] = (uintptr_t)open_library,
      [IMPORT_DLSYM] = (uintptr_t)find_symbol,
      [IMPORT_DLCLOSE] = (uintptr_t)close_library,
#else
      [IMPORT_DLOPEN] = (uintptr_t)dlopen,
      [IMPORT_DLSYM] = (uintptr_t)dlsym,
      [IMPORT_DLCLOSE] = (uintptr_t)dlclose,
#endif
      [IMPORT_SYMBOLS] = (uintptr_t)symbols,
  };
  uint64_t packet[PACKET_FIELDS] = {
      [PACKET_VERSION] = PACKET_FORMAT,
      [PACKET_CODE] = (uintptr_t)regions->code,
      [PACKET_CODE_BYTES] = bundle->codebytes,
      [PACKET_DATA] = (uintptr_t)regions->data,
      [PACKET_DATA_BYTES] = bundle->databytes,
      [PACKET_SCRATCH] = (uintptr_t)regions->scratch,
      [PACKET_SCRATCH_BYTES] = bundle->scratchbytes,
      [PACKET_IMPORTS] = (uintptr_t)imports,
      [PACKET_IMPORT_COUNT] = IMPORT_COUNT,
      [PACKET_INPUT] = (uintptr_t)words,
      [PACKET_INPUT_WORDS] = count,
      [PACKET_OUTPUT_WORDS] = bundle->outputwords,
      [PACKET_WORKER] = nupp_worker_request_bytes() >= 0,
      [PACKET_CATALOG] = bundle->catalog,
  };
  Entry entry = (Entry)(regions->code + bundle->entry);

#ifdef NUPP_CORE_CATALOG_RUNTIME

  if (bundle->catalog) {
    entry = nupp_catalog_entry;
  }

#endif

  return callentry(entry, packet, output, status);
}

/** Loads the bundle at path, enters it with the input words, and answers the
 * entry's status and output words, which the caller frees. */
static int execute (const char *path, const uint64_t *words, size_t count,
                    uint64_t **answer, size_t *length, uint64_t *status) {
  if (!HOST_SUPPORTED) {
    return error("standalone bridge requires ARM64 macOS, Linux or Windows, or "
                 "x64 Linux or Windows");
  }

  int result = 1;
  struct bundle bundle = {0};
  struct regions regions = {0};
  size_t page = 0, highwater = 0;
  uint64_t *output = NULL;

#ifdef HOST_WIN64_UNWIND
  int unwindregistered = 0;
#endif

  /* Each instance resolves foreign symbols into a table of its own, so
   * instances running on other threads never write one another's. */
  uint64_t *symbols = calloc(SYMBOL_TABLE_WORDS, sizeof(uint64_t));

  if (!symbols) {
    return error("cannot allocate the symbol table");
  }

  FILE *file = open_path(path, "rb");

  if (!file) {
    free(symbols);

    return error("bundle cannot be opened");
  }

  int64_t size = file_size(file);

  if (size < 0) {
    error("invalid bundle header");
    goto out;
  }

  if (readheader(file, size, &bundle) || pagesize(&page) ||
      readhighwater((size_t)bundle.scratchbytes, &highwater)) {
    goto out;
  }

  regions.scratchmapbytes = scratchmapbytes((size_t)bundle.scratchbytes, page);
  regions.code = mapregion((size_t)bundle.codebytes);
  regions.data = mapregion((size_t)bundle.databytes);
  regions.scratchmap = mapregion(regions.scratchmapbytes);
  regions.unwind = mapregion((size_t)bundle.unwindbytes);
  output = calloc(bundle.outputwords ? (size_t)bundle.outputwords : 1,
                  sizeof(uint64_t));

  if (!regions.code || (bundle.databytes && !regions.data) ||
      (regions.scratchmapbytes && !regions.scratchmap) ||
      (bundle.unwindbytes && !regions.unwind) || !output) {
    error("map failed");
    goto out;
  }

  if (readregions(file, &bundle, &regions) ||
      (!bundle.catalog && sealcode(regions.code, (size_t)bundle.codebytes)) ||
      fencescratch(&regions, page, highwater)) {
    goto out;
  }

#ifdef HOST_WIN64_UNWIND

  if (bundle.unwindbytes) {
    if (registerunwind(&bundle, &regions)) {
      goto out;
    }

    unwindregistered = 1;
  }

#endif

  if (enter(&bundle, &regions, words, count, symbols, output, status) ||
      scratchuntouched(&regions, page, highwater)) {
    goto out;
  }

  *answer = output;
  *length = (size_t)bundle.outputwords;
  output = NULL;
  result = 0;
out:

  /* Native callbacks must finish before the executing artifact is unmapped. */
  if (nupp_uv_begin_shutdown()
#ifdef NUPP_CORE_HTTP
      || nupp_http_scope_detach(http_scope)
#endif
      || nupp_uv_shutdown()) {
    error("native completion drain failed");
    _exit(1); /* Retain the entry and callback backing until process exit. */
  }

  if (retain_guest_backing) {
    error("guest backing retained after cleanup refusal");
    _exit(1);
  }

  fclose(file);

#ifdef HOST_WIN64_UNWIND

  if (unwindregistered &&
      !RtlDeleteFunctionTable((RUNTIME_FUNCTION *)regions.unwind)) {
    error("could not unregister Win64 function table");
    _exit(1); /* The registered table still names the code mapping. */
  }

#endif

  if (regions.unwind) {
    unmap_region(regions.unwind, (size_t)bundle.unwindbytes);
  }

  if (regions.code) {
    unmap_region(regions.code, (size_t)bundle.codebytes);
  }

  if (regions.data) {
    unmap_region(regions.data, (size_t)bundle.databytes);
  }

  if (regions.scratchmap) {
    unmap_region(regions.scratchmap, regions.scratchmapbytes);
  }

  free(output);
  free(symbols);

  return result;
}

/* Publishes the directory holding the bundle at path as
 * nupp_core_artifact_directory, answering it for the caller to free once the
 * entry has returned. */
static char *publishdirectory (const char *path) {
#ifdef _WIN32
  char *directory = canonical_path(path);
#else
  char *directory = realpath(path, NULL);
#endif

  if (!directory) {
    error("bundle cannot be resolved");

    return NULL;
  }

  char *slash = strrchr(directory, '/');

  if (!slash) {
    free(directory);
    error("bundle has no parent directory");

    return NULL;
  }

  /* Keep the slash at a filesystem root. */
  int root = slash == directory;

#ifdef _WIN32
  root = root || slash[-1] == ':';
#endif

  if (root) {
    slash[1] = 0;
  }
  else {
    *slash = 0;
  }

  nupp_core_artifact_directory = directory;

  return directory;
}

static int writewords (const char *path, const uint64_t *words, size_t count) {
  FILE *file = open_path(path, "wb");

  if (!file) {
    return error("output cannot be opened");
  }

  int result = 0;

  for (size_t i = 0; i < count; ++i) {
    unsigned char bytes[WORD_BYTES];
    storele64(bytes, words[i]);

    if (fwrite(bytes, 1, WORD_BYTES, file) != WORD_BYTES) {
      result = error("output cannot be written");
      break;
    }
  }

  if (fclose(file)) {
    result = error("output cannot be closed");
  }

  return result;
}

/* Any status but zero fails the run. A guest error has been reported
 * already; any other status is the entry refusing, and is reported here. */
static int checkstatus (uint64_t status) {
  if (!status) {
    return 0;
  }

  if (status != GUEST_ERROR_STATUS) {
    fprintf(stderr,
            "nupp-core: Nupp entry refused with transport status %llu\n",
            (unsigned long long)status);
  }

  return 1;
}

/* A worker's instance (worker.h): the bundle the process was started with,
 * entered again with the process's input words and its packet's worker
 * field set, by which an entry that carries the worker entry module runs it
 * instead. */
static int runinstance (void) {
  uint64_t *answer = NULL, status = 0;
  size_t length = 0;
  int result = !instancebundle ||
               execute(instancebundle, instancewords, instancecount, &answer,
                       &length, &status) ||
               checkstatus(status);
  free(answer);

  return result;
}

static int run (const char *bundle, const char *input, const char *output) {
  char *directory = publishdirectory(bundle);

  if (!directory) {
    return 1;
  }

  instancebundle = bundle;
  nupp_worker_set_runner(runinstance);

  uint64_t *words = NULL, *answer = NULL, status = 0;
  size_t count = 0, length = 0;
  int result = readwords(input, &words, &count);

  if (!result) {
    instancewords = words;
    instancecount = count;
    result = execute(bundle, words, count, &answer, &length, &status) ||
             checkstatus(status);
    nupp_worker_instance_end();
    result = result || writewords(output, answer, length);
  }

  free(answer);
  free(words);
  free(directory);
#ifdef NUPP_CORE_HTTP

  if (curl_initialized) {
    curl_global_cleanup();
  }

#endif

  return result;
}

#ifdef _WIN32

/* The package selects a generation by its content digest. Read it relative to
 * the running executable so a moved package carries everything it needs. */
static int packagebundle (char **bundle) {
  enum { WINDOWS_PATH_CHARS = 32768, GENERATION_CHARS = 32 };

  wchar_t executable[WINDOWS_PATH_CHARS];
  DWORD length = GetModuleFileNameW(NULL, executable, ARRAY_LENGTH(executable));

  if (!length || length >= ARRAY_LENGTH(executable)) {
    return error("cannot locate this executable");
  }

  char *path = utf8_path(executable);

  if (!path) {
    return error("invalid executable path");
  }

  const char *name = path;

  for (const char *at = path; *at; ++at) {
    if (*at == '\\' || *at == '/') {
      name = at + 1;
    }
  }

  size_t capacity = strlen(path) + GENERATION_CHARS + strlen(name) +
                    sizeof(".core\\\\.bundle");
  char *artifact = malloc(capacity);

  if (!artifact) {
    free(path);

    return error("cannot allocate the package path");
  }

  snprintf(artifact, capacity, "%s.core\\current", path);
  FILE *selector = open_path(artifact, "rb");

  if (!selector) {
    int missing = errno == ENOENT || errno == ENOTDIR;
    free(artifact);
    free(path);

    return missing ? 0 : error("cannot open the package selector");
  }

  char generation[GENERATION_CHARS + 1];
  size_t count = fread(generation, 1, sizeof(generation), selector);
  int valid = count == sizeof(generation) &&
              generation[GENERATION_CHARS] == '\n' && fgetc(selector) == EOF &&
              !ferror(selector);
  fclose(selector);
  generation[GENERATION_CHARS] = '\0';

  if (!valid || strspn(generation, "0123456789abcdef") != GENERATION_CHARS) {
    free(artifact);
    free(path);

    return error("invalid package generation");
  }

  snprintf(artifact, capacity, "%s.core\\%s\\%s.bundle", path, generation,
           name);
  free(path);
  *bundle = artifact;

  return 0;
}

/* The core reads the CRT's narrow copy. Child processes inherit Windows'
 * wide environment, which libuv writes from the same UTF-8 path. */
static int compilerpackageenv (const char *name, const char *value) {
  return _putenv_s(name, value) || uv_os_setenv(name, value);
}

/**
 * @brief Selects the compiler package's source tree and execution pair.
 * @param bundle The package path produced by packagebundle().
 * @return Zero for an ordinary program or a configured compiler package.
 */
static int compilerpackage (const char *bundle) {
  static const char marker[] = "\\sources\\nupp.lua";
  size_t directory = (size_t)(strrchr(bundle, '\\') - bundle);
  char *path = malloc(directory + sizeof(marker));

  if (!path) {
    return error("cannot allocate the compiler package path");
  }

  memcpy(path, bundle, directory);
  memcpy(path + directory, marker, sizeof(marker));
  FILE *source = open_path(path, "rb");

  if (!source) {
    free(path);

    return 0;
  }

  fclose(source);
  memcpy(path + directory, "\\sources", sizeof("\\sources"));
  int failed = compilerpackageenv("NUPP_COMPILER_ROOT", path);
  memcpy(path + directory, "\\runtime.exe", sizeof("\\runtime.exe"));
  failed = failed || compilerpackageenv("NUPP_CORE_RUNTIME", path) ||
           compilerpackageenv("NUPP_CORE_COMPILER", bundle);
  free(path);

  return failed ? error("cannot select the compiler package") : 0;
}

int wmain (int argc, wchar_t **argv) {
#ifdef NUPP_CORE_CATALOG_RUNTIME

  if (argc == 2 && wcscmp(argv[1], L"--catalog-runtime") == 0) {
    return 0;
  }

  if (getenv("NUPP_CORE_CATALOG") == NULL &&
      _putenv_s("NUPP_CORE_CATALOG", "1") != 0) {
    return error("cannot select the checked catalog format");
  }

#endif

  /* The guest writes bytes, as it does on POSIX: no CRT translates its line
   * endings on the way in or out. */
  _setmode(0, _O_BINARY);
  _setmode(1, _O_BINARY);
  _setmode(2, _O_BINARY);

  char *bundle = NULL;

  if (packagebundle(&bundle)) {
    return 1;
  }

  if (bundle && compilerpackage(bundle)) {
    free(bundle);

    return 1;
  }

  enum { TRANSPORT_ARGUMENTS = 3 };

  if (argc < 1 || argc > INT_MAX - TRANSPORT_ARGUMENTS ||
      (!bundle && argc < 4)) {
    free(bundle);

    return error("usage: nupp-core BUNDLE INPUT OUTPUT [ARGUMENT...]");
  }

  int prefix = bundle ? TRANSPORT_ARGUMENTS : 0;
  int count = argc + prefix;
  char **arguments = calloc((size_t)count, sizeof(*arguments));

  if (!arguments) {
    free(bundle);

    return error("cannot allocate arguments");
  }

  if (bundle) {
    arguments[1] = bundle;
    arguments[2] = "/dev/null";
    arguments[3] = "/dev/null";
  }

  int converted = 0;

  while (converted < argc) {
    int at = converted ? converted + prefix : 0;
    arguments[at] = utf8_path(argv[converted]);

    if (!arguments[at]) {
      break;
    }

    ++converted;
  }

  processargumentcount = (uint64_t)count;
  processarguments = arguments;
  int result = converted == argc ? run(arguments[1], arguments[2], arguments[3])
                                 : error("invalid argument");
  processargumentcount = 0;
  processarguments = NULL;

  for (int at = 0; at < converted; ++at) {
    free(arguments[at ? at + prefix : 0]);
  }

  free(bundle);
  free(arguments);

  return result;
}
#else
int main (int argc, char **argv) {
#ifdef NUPP_CORE_CATALOG_RUNTIME

  if (argc == 2 && strcmp(argv[1], "--catalog-runtime") == 0) {
    return 0;
  }

  if (setenv("NUPP_CORE_CATALOG", "1", 0) != 0) {
    return error("cannot select the checked catalog format");
  }

#endif

  if (argc < 4) {
    return error("usage: nupp-core BUNDLE INPUT OUTPUT [ARGUMENT...]");
  }

  processargumentcount = (uint64_t)argc;
  processarguments = argv;

  return run(argv[1], argv[2], argv[3]);
}
#endif
