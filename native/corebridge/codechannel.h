/**
 * @file
 * @brief The state behind nupp_core_code (main.c): which pages it mapped and
 * may still be written, and the channel between a running program and the
 * compiler it carries.
 */
#ifndef NUPP_CORE_CODE_CHANNEL_H
#define NUPP_CORE_CODE_CHANNEL_H

#include <stdatomic.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#ifdef NUPP_CORE_CATALOG_RUNTIME
#include "../corec/stencilcalls.h"

/* Code an image carries calls the runtime a C compiler built. */
#ifndef NUPP_CORE_OWNED_RUNTIME
#define NUPP_CORE_STITCHES
#include "../corec/nativecode.h"
#endif

#endif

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
  CODE_HANDLER,
  CODE_ADD,
  CODE_COUNT,
  CODE_IMAGE,
  CODE_SHARE
};

/* The sites CODE_HANDLER answers for without the JIT, since the program that
 * asks compiles nothing: the store that marks snapshot cards, the
 * interpreter's own handler of each opcode, and from SITE_ALONE on those of
 * the sites from 0, for a program that records what it does or runs the code
 * its image carries (nupp.runtime.core.stitching). */
enum { SITE_STORE = 4, SITE_INTERPRETER = 256, SITE_ALONE = 512 };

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
 * whether CODE_PROTECT has sealed them, and the words CODE_SHARE shares. Any
 * thread may map, seal, free, share or store, so they are read and changed
 * under a lock. */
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

/* Whether the `width` bytes at `low` lie wholly in pages CODE_MAP answered
 * that CODE_PROTECT has sealed, or in ones it has not, as `sealed` says. The
 * caller holds the lock. */
static int keptspan (uintptr_t low, size_t width, int sealed) {
  for (size_t at = 0; at < codepagecount; at++) {
    if (codepages[at].sealed == sealed &&
        spanwithin(low, width, codepages[at].start, codepages[at].bytes)) {
      return 1;
    }
  }

  return 0;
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
  allowed = allowed || keptspan(low, width, 0);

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

/* Lets stores reach the word at `code`, for `bytes` of it, or no more for 0:
 * whether it did. */
static uint64_t shareword (void *code, uint64_t bytes) {
  if (!code || ((uintptr_t)code & (sizeof(uint64_t) - 1)) ||
      (bytes && bytes != sizeof(uint64_t))) {
    return 0;
  }

  if (bytes) {
    return !keepcodepages(code, sizeof(uint64_t));
  }

  dropcodepages(code, sizeof(uint64_t));

  return 1;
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
    case CODE_SHARE:
      return shareword(code, bytes);
#ifdef NUPP_CORE_CATALOG_RUNTIME
    case CODE_CALL:
      return code ? nuppstencilcall(code, bytes) : 0;
    case CODE_HANDLER:
      return nuppstitchhandler(bytes % SITE_ALONE);
    case CODE_COUNT:
      return nuppstitchcount(bytes);
#endif
    default:
      return 0;
  }
}

#endif
