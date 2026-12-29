/**
 * @file
 * @brief Exercises the core bundle loader and its startup contracts.
 *
 * Native contract tests for the startup transport, built and run by
 * `scripts/core-bridge --test`. They check what a Nupp guest cannot easily
 * reach: that malformed bundles are refused, that loaded code is not
 * writable, that the ABI probe the guard relies on detects clobbering, and
 * the I/O pool's cancellation, settling and completion order. They
 * complement, rather than replace, running actual Nupp guests.
 */

/* The transport itself, with its main renamed so this file can have one.
 * It is included rather than linked so the contracts reach its static
 * functions. */
#define main bootstrapmain
#include "../../native/corebridge/main.c" /* NOLINT(bugprone-suspicious-include) */
#undef main

#include "mappingcontract.h"
#include <assert.h>
#include <signal.h>
#include <sys/wait.h>

/* The ABI probe reports the entry's status and a mask of the callee-saved
 * registers it clobbered. Its calibration entry answers 7 and clobbers
 * two registers. */
extern void nuppabiprobe (Entry entry, const uint64_t *packet, uint64_t *output,
                          uint64_t *report);
extern uint64_t nuppabiclobber (const uint64_t *packet, uint64_t *output);

enum { ENTRY_STATUS = 7 };

#if defined(__linux__) && defined(__x86_64__)
enum { CLOBBER_MASK = (1 << 0) | (1 << 2) }; /* rbx and r12 */

/* mov eax, 7; ret */
static const unsigned char samplecode[] = {0xb8, 7, 0, 0, 0, 0xc3};
#else
enum { CLOBBER_MASK = (1 << 0) | (1 << 11) }; /* x19 and d8 */

/* mov w0, #7; ret */
static const unsigned char samplecode[] = {0xe0, 0,    0x80, 0x52,
                                           0xc0, 0x03, 0x5f, 0xd6};
#endif

enum { SAMPLE_BYTES = HEADER_BYTES + sizeof(samplecode) };

static void putfield (unsigned char *bundle, enum bundlefield field,
                      uint64_t value) {
  storele64(bundle + headeroffset(field), value);
}

static void writefile (const char *path, const unsigned char *bytes,
                       size_t size) {
  FILE *file = fopen(path, "wb");
  assert(file);
  assert(fwrite(bytes, 1, size, file) == size);
  assert(!fclose(file));
}

static void assertrefused (const char *path) {
  uint64_t *answer = NULL, status = 0;
  size_t length = 0;
  assert(execute(path, NULL, 0, &answer, &length, &status) != 0 && !answer);
}

/* The valid bundle runs through the same loader that refuses malformed
 * fields and truncated headers. */
static void bundleheaders (void) {
  unsigned char sample[SAMPLE_BYTES] = {0};
  const uint64_t architecture = HOST_ARCH;
  memcpy(sample, BUNDLE_MAGIC, MAGIC_BYTES);
  putfield(sample, BUNDLE_VERSION, BUNDLE_FORMAT);
  putfield(sample, BUNDLE_ARCHITECTURE, architecture);
  putfield(sample, BUNDLE_CODE_BYTES, sizeof(samplecode));
  memcpy(sample + HEADER_BYTES, samplecode, sizeof(samplecode));

  const struct {
    enum bundlefield field;
    uint64_t value;
  } faults[] = {
      {BUNDLE_VERSION, BUNDLE_FORMAT + 1},
      {BUNDLE_ARCHITECTURE,
       architecture == BUNDLE_ARM64 ? BUNDLE_WIN64 : BUNDLE_ARM64},
      {BUNDLE_ENTRY, sizeof(samplecode)},
      {BUNDLE_CODE_BYTES, 0},
      {BUNDLE_CODE_BYTES, UINT64_MAX},
      {BUNDLE_DATA_BYTES, UINT64_MAX},
      {BUNDLE_SCRATCH_BYTES, UINT64_MAX},
      {BUNDLE_OUTPUT_WORDS, UINT64_MAX},
      {BUNDLE_UNWIND_BYTES, 1},
  };

  char path[] = "/tmp/nupp-core-contract-XXXXXX";
  int descriptor = mkstemp(path);
  assert(descriptor >= 0);
  close(descriptor);

  writefile(path, sample, sizeof(sample));
  uint64_t *answer = NULL, status = 0;
  size_t length = 0;
  assert(!execute(path, NULL, 0, &answer, &length, &status));
  assert(answer && !length && status == ENTRY_STATUS);
  free(answer);

  if (INSTRUCTION_BYTES > 1) {
    putfield(sample, BUNDLE_ENTRY, 1);
    writefile(path, sample, sizeof(sample));
    assertrefused(path);
    putfield(sample, BUNDLE_ENTRY, 0);
  }

  for (size_t i = 0; i < ARRAY_LENGTH(faults); ++i) {
    unsigned char faulty[SAMPLE_BYTES];
    memcpy(faulty, sample, sizeof(faulty));
    putfield(faulty, faults[i].field, faults[i].value);
    writefile(path, faulty, sizeof(faulty));
    assertrefused(path);
  }

  for (size_t size = 0; size < HEADER_BYTES; ++size) {
    writefile(path, sample, size);
    assertrefused(path);
  }

  unlink(path);
}

/* Sealed code faults when written. */
static void codereadonly (void) {
  size_t page = (size_t)sysconf(_SC_PAGESIZE);
  unsigned char *code = mapregion(page);
  assert(code);
  assert(!mprotect(code, page, PROT_READ | PROT_EXEC));
  pid_t child = fork();
  assert(child >= 0);

  if (!child) {
    code[0] = 1;
    _exit(0);
  }

  int status;
  assert(waitpid(child, &status, 0) == child);
  assert(WIFSIGNALED(status) &&
         (WTERMSIG(status) == SIGSEGV || WTERMSIG(status) == SIGBUS));
  assert(!munmap(code, page));
}

/* A guarded page refuses a read: a write to a pipe from it fails with
 * EFAULT, in this process, while one from the byte before it succeeds.
 * Committing the page makes it readable and writable again. Guarding a written
 * page gives its memory back, so it reads zero once committed. */
static void guardgap (void) {
  size_t page = (size_t)nupp_core_page_size();
  unsigned char *pages = nupp_core_map_pages(page * 2);
  int pipefd[2];
  assert(pages);
  assert(!pipe(pipefd));
  assert(nupp_core_guard_pages(pages + page, page) == 0);
  pages[page - 1] = 1;
  errno = 0;
  assert(write(pipefd[1], pages + page, 1) == -1 && errno == EFAULT);
  assert(write(pipefd[1], pages + page - 1, 1) == 1);
  assert(nupp_core_commit_pages(pages + page, page) == 0);
  pages[page] = 2;
  assert(write(pipefd[1], pages + page, 1) == 1);
  unsigned char read_back[2];
  assert(read(pipefd[0], read_back, 2) == 2);
  assert(read_back[0] == 1 && read_back[1] == 2);
  assert(nupp_core_guard_pages(pages + page, page) == 0);
  assert(nupp_core_commit_pages(pages + page, page) == 0);
  assert(pages[page] == 0 && pages[page - 1] == 1);
  assert(!close(pipefd[0]) && !close(pipefd[1]));
  assert(nupp_core_release_pages(pages, page * 2) == 0);
}

/* The tier-up channel, with the JIT on: requests come back oldest first,
 * the ones in an extent about to be unmapped are forgotten, a full queue
 * refuses, and a word is read at an address. */
static void codechannelcontract (void) {
  uint64_t records[4] = {0, 0, 0, 0};

  assert(!nupp_core_code(CODE_TAKE, NULL, 1));
  assert(!nupp_core_code(CODE_REQUEST, NULL, 1));
  assert(!nupp_core_code(CODE_REQUEST, &records[0], 0));
  assert(!nupp_core_code(CODE_REQUEST, &records[0], CODE_RECORD_BYTES + 1));

  for (size_t at = 0; at < 4; at++) {
    assert(nupp_core_code(CODE_REQUEST, &records[at], 1) == 1);
  }

  assert(nupp_core_code(CODE_FORGET, &records[1], 2 * sizeof(records[0])) == 1);
  assert(nupp_core_code(CODE_TAKE, NULL, 1) ==
         (uint64_t)(uintptr_t)&records[0]);
  assert(nupp_core_code(CODE_TAKE, NULL, 1) ==
         (uint64_t)(uintptr_t)&records[3]);
  assert(!nupp_core_code(CODE_TAKE, NULL, 1));

  size_t queued = 0;

  while (nupp_core_code(CODE_REQUEST, &records[0], 1)) {
    queued++;
  }

  assert(queued == 64);
  assert(nupp_core_code(CODE_FORGET, &records[0], sizeof(records[0])) == 1);
  assert(!nupp_core_code(CODE_TAKE, NULL, 1));
  records[2] = 0x1122334455667788;
  assert(nupp_core_code(CODE_LOAD, &records[2], 8) == 0x1122334455667788);
  assert(!nupp_core_code(CODE_LOAD, NULL, 8));
  assert(nupp_core_code(CODE_FORGET, records, sizeof(records)) == 1);
}

/* With the JIT on, a store reaches only pages CODE_MAP answered that
 * neither CODE_PROTECT nor CODE_FREE has reached since, and a record this
 * thread's compiler took until it is forgotten: one anywhere else, past the
 * end of either, or at null is refused and writes nothing. */
static void codestorecontract (void) {
  size_t page = (size_t)nupp_core_page_size();
  uint64_t records[4] = {0, 0, 0, 0};
  unsigned char *code =
      (unsigned char *)(uintptr_t)nupp_core_code(CODE_MAP, NULL, 16);

  assert(code);

  /* Before the second mapping, which may sit just below the first. */
  assert(!nupp_core_code(CODE_STORE64, code - 8, 7));

  unsigned char *other =
      (unsigned char *)(uintptr_t)nupp_core_code(CODE_MAP, NULL, 16);

  assert(other);
  assert(nupp_core_code(CODE_STORE64, code, 0x1122334455667788) == 1);
  assert(nupp_core_code(CODE_LOAD, code, 8) == 0x1122334455667788);
  assert(nupp_core_code(CODE_STORE32, code, 0xaabbccdd) == 1);
  assert(nupp_core_code(CODE_LOAD, code, 8) == 0x11223344aabbccdd);

  /* The pages run to the end of the page, past the bytes asked for. */
  assert(nupp_core_code(CODE_STORE64, code + page - 8, 7) == 1);
  assert(nupp_core_code(CODE_STORE32, code + page - 4, 7) == 1);
  assert(!nupp_core_code(CODE_STORE64, code + page - 4, 7));
  assert(!nupp_core_code(CODE_STORE32, NULL, 1));
  assert(!nupp_core_code(CODE_STORE64, NULL, 1));
  assert(!nupp_core_code(CODE_STORE64, &records[0], 7));
  assert(!nupp_core_code(CODE_STORE32, &records[0], 7));
  assert(records[0] == 0);

  /* A queued record is not yet taken; a taken one is, to its end. */
  assert(nupp_core_code(CODE_REQUEST, &records[1], 2 * sizeof(records[0])) ==
         1);
  assert(!nupp_core_code(CODE_STORE64, &records[1], 7));
  assert(nupp_core_code(CODE_TAKE, NULL, 1) ==
         (uint64_t)(uintptr_t)&records[1]);
  assert(nupp_core_code(CODE_STORE64, &records[1], 7) == 1);
  assert(nupp_core_code(CODE_STORE32, &records[2], 9) == 1);
  assert(records[1] == 7 && records[2] == 9);
  assert(!nupp_core_code(CODE_STORE64, &records[3], 7));
  assert(!nupp_core_code(CODE_STORE64, (unsigned char *)&records[2] + 4, 7));
  assert(nupp_core_code(CODE_FORGET, &records[1], sizeof(records[1])) == 1);
  assert(!nupp_core_code(CODE_STORE64, &records[1], 8));
  assert(records[1] == 7 && records[3] == 0);

  /* Sealed pages take no store, and freed ones none either; the other
   * mapping still does. */
  assert(nupp_core_code(CODE_PROTECT, code, 16) == 1);
  assert(!nupp_core_code(CODE_STORE64, code, 7));
  assert(nupp_core_code(CODE_LOAD, code, 8) == 0x11223344aabbccdd);
  assert(nupp_core_code(CODE_FREE, code, 16) == 1);
  assert(!nupp_core_code(CODE_STORE64, code, 7));
  assert(nupp_core_code(CODE_STORE64, other, 5) == 1);
  assert(nupp_core_code(CODE_FREE, other, 16) == 1);
  assert(!nupp_core_code(CODE_STORE64, other, 5));

  /* A shared word takes stores until it no longer is, and none beside it. */
  assert(!nupp_core_code(CODE_SHARE, NULL, 8));
  assert(!nupp_core_code(CODE_SHARE, &records[1], 16));
  assert(!nupp_core_code(CODE_SHARE, (unsigned char *)&records[1] + 4, 8));
  assert(nupp_core_code(CODE_SHARE, &records[1], 8) == 1);
  assert(nupp_core_code(CODE_STORE64, &records[1], 1) == 1);
  assert(!nupp_core_code(CODE_STORE64, &records[2], 1));
  assert(!nupp_core_code(CODE_STORE64, (unsigned char *)&records[1] + 4, 1));
  assert(nupp_core_code(CODE_SHARE, &records[1], 0) == 1);
  assert(!nupp_core_code(CODE_STORE64, &records[1], 5));
  assert(records[1] == 1 && records[2] == 9);
}

/* With the JIT on, code is added to sealed pages: what is there already stays
 * and still runs, and an addition from nowhere, to anywhere else or past the
 * end is refused and writes nothing. */
static void codeaddcontract (void) {
  size_t page = (size_t)nupp_core_page_size();
  uint64_t outside[2] = {0, 7};
  uint64_t staged[1 + (sizeof(samplecode) + 7) / 8] = {0};
  size_t bytes = sizeof(staged);
  unsigned char *shared =
      (unsigned char *)(uintptr_t)nupp_core_code(CODE_MAP, NULL, page * 2);

  assert(shared);

  /* Across the boundary between the two pages. */
  unsigned char *target = shared + page - 4;
  uint64_t at = (uint64_t)(uintptr_t)target;

  assert(nupp_core_code(CODE_STORE64, shared, 0x1122334455667788) == 1);
  staged[0] = at;
  memcpy(staged + 1, samplecode, sizeof(samplecode));

  /* Nothing is added to pages that take stores. */
  assert(!nupp_core_code(CODE_ADD, staged, bytes));
  assert(nupp_core_code(CODE_PROTECT, shared, page * 2) == 1);
  assert(nupp_core_code(CODE_LOAD, target, 8) == 0);
  assert(nupp_core_code(CODE_ADD, staged, bytes) == 1);
  assert(nupp_core_code(CODE_LOAD, shared, 8) == 0x1122334455667788);
  assert(!nupp_core_code(CODE_STORE64, target, 7));

  Entry entry;
  memcpy((void *)&entry, (const void *)&target, sizeof(entry));
  assert(entry(NULL, NULL) == ENTRY_STATUS);

  assert(!nupp_core_code(CODE_ADD, NULL, bytes));
  assert(!nupp_core_code(CODE_ADD, staged, 8));
  assert(!nupp_core_code(CODE_ADD, staged, page * 2));
  staged[0] = (uint64_t)(uintptr_t)(shared + page * 2 - 8);
  assert(!nupp_core_code(CODE_ADD, staged, 24));
  staged[0] = (uint64_t)(uintptr_t)&outside[1];
  assert(!nupp_core_code(CODE_ADD, staged, 16));
  assert(outside[1] == 7);
  assert(nupp_core_code(CODE_FREE, shared, page * 2) == 1);
  staged[0] = at;
  assert(!nupp_core_code(CODE_ADD, staged, bytes));
}

/* Code published at run time: refused under the default no-JIT gate; with
 * NUPP_CORE_JIT=1 mapped writable, then executable, not writable and run,
 * then freed, which needs no JIT. */
static void codepublication (void) {
  assert(!unsetenv("NUPP_CORE_JIT"));
  assert(!nupp_core_code(CODE_MAP, NULL, sizeof(samplecode)));
  assert(!setenv("NUPP_CORE_JIT", "0", 1));
  assert(!nupp_core_code(CODE_MAP, NULL, sizeof(samplecode)));
  assert(!setenv("NUPP_CORE_JIT", "1", 1));
  assert(!nupp_core_code(CODE_MAP, NULL, 0));
  assert(!nupp_core_code(CODE_MAP, NULL, REGION + 1));
  unsigned char *code = (unsigned char *)(uintptr_t)nupp_core_code(
      CODE_MAP, NULL, sizeof(samplecode));
  assert(code);
  assert(!nupp_core_code(CODE_PROTECT, code + 1, sizeof(samplecode)));
  assert(!nupp_core_code(CODE_PROTECT, NULL, sizeof(samplecode)));
  assert(!nupp_core_code(CODE_STORE64 + 1, code, sizeof(samplecode)));
  memcpy(code, samplecode, sizeof(samplecode));
  assert(nupp_core_code(CODE_PROTECT, code, sizeof(samplecode)) == 1);
  assert(nupp_core_code(CODE_FLUSH, code, sizeof(samplecode)) == 1);
  Entry entry;
  memcpy((void *)&entry, (const void *)&code, sizeof(entry));
  assert(entry(NULL, NULL) == ENTRY_STATUS);
  pid_t child = fork();
  assert(child >= 0);

  if (!child) {
    code[0] = 1;
    _exit(0);
  }

  int status;
  assert(waitpid(child, &status, 0) == child);
  assert(WIFSIGNALED(status) &&
         (WTERMSIG(status) == SIGSEGV || WTERMSIG(status) == SIGBUS));
  assert(nupp_core_code(CODE_FREE, code, sizeof(samplecode)) == 1);
  codechannelcontract();
  codestorecontract();
  codeaddcontract();
  code = (unsigned char *)(uintptr_t)nupp_core_code(CODE_MAP, NULL,
                                                    sizeof(samplecode));
  assert(code);
  assert(!unsetenv("NUPP_CORE_JIT"));
  assert(!nupp_core_code(CODE_PROTECT, code, sizeof(samplecode)));
  assert(nupp_core_code(CODE_FREE, code, sizeof(samplecode)) == 1);
  assert(!nupp_core_code(CODE_TAKE, NULL, 1));
}

static void abiprobe (void) {
  uint64_t report[2] = {0, 0};
  nuppabiprobe(nuppabiclobber, NULL, NULL, report);
  assert(report[0] == ENTRY_STATUS && report[1] == CLOBBER_MASK);
}

/* How many appends the growth contract makes, and how many bytes each. */
enum { SINK_APPENDS = 1000, SINK_CHUNK = 37 };

/* The byte sink: an empty append keeps nothing, many appends grow it by
 * doubling and keep every byte in order, a size the buffer cannot count is
 * refused without aborting and stays refused, and release empties it. */
static void bytesink (void) {
  ByteSink sink = {NULL, 0, 0, 0};
  unsigned char chunk[SINK_CHUNK];

  for (size_t i = 0; i < sizeof(chunk); ++i) {
    chunk[i] = (unsigned char)i;
  }

  assert(nuppappendbytes(&sink, chunk, 0) == 1);
  assert(nuppappendbytes(&sink, NULL, 0) == 1);
  assert(sink.used == 0 && sink.capacity == 0 && !sink.data && !sink.failed);
  assert(nuppappendbytes(NULL, chunk, sizeof(chunk)) == 0);
  uint64_t capacity = 0;
  unsigned grew = 0;

  for (unsigned i = 0; i < SINK_APPENDS; ++i) {
    chunk[0] = (unsigned char)i;
    assert(nuppappendbytes(&sink, chunk, sizeof(chunk)) == 1);

    if (sink.capacity != capacity) {
      assert(!capacity || sink.capacity == capacity * 2);
      capacity = sink.capacity;
      grew += 1;
    }
  }

  assert(sink.used == (uint64_t)SINK_APPENDS * SINK_CHUNK && !sink.failed);
  assert(sink.capacity >= sink.used && grew < SINK_APPENDS / 10);

  for (unsigned i = 0; i < SINK_APPENDS; ++i) {
    const unsigned char *at = sink.data + (size_t)i * SINK_CHUNK;
    assert(at[0] == (unsigned char)i);
    assert(memcmp(at + 1, chunk + 1, SINK_CHUNK - 1) == 0);
  }

  uint64_t used = sink.used;
  assert(nuppappendbytes(&sink, chunk, SIZE_MAX) == 0);
  assert(sink.failed && sink.used == used);
  assert(nuppappendbytes(&sink, chunk, 1) == 0 && sink.used == used);
  nuppreleasebytes(&sink);
  assert(!sink.data && !sink.used && !sink.capacity && !sink.failed);
  assert(nuppappendbytes(&sink, NULL, 1) == 0 && sink.failed);
  nuppreleasebytes(&sink);
  assert(nuppappendbytes(&sink, chunk, sizeof(chunk)) == 1);
  assert(sink.used == sizeof(chunk) && sink.capacity == SINK_FIRST_BYTES);
  nuppreleasebytes(&sink);
  nuppreleasebytes(NULL);
}

static void filemapping (void) {
  char directory[] = "/tmp/nupp-mapping-XXXXXX";
  char path[sizeof(directory) + 8], beside[sizeof(directory) + 8];

  assert(mkdtemp(directory));
  snprintf(path, sizeof(path), "%s/file", directory);
  snprintf(beside, sizeof(beside), "%s/new", directory);
  mappingcontract(path, beside, directory);
  assert(!rmdir(directory));
}

void nupp_test_uv (void);
void nupp_process_contracts (void);

int main (void) {
  abiprobe();
  bundleheaders();
  codereadonly();
  guardgap();
  codepublication();
  bytesink();
  filemapping();
  nupp_test_uv();
  nupp_process_contracts();
#if defined(NUPP_CORE_HTTP) || defined(__linux__)
  assert(dlsym(RTLD_DEFAULT, "nupp_uri_idna_ascii"));

  const char unicode_domain[] = "caf\xc3\xa9.example";
  const char ace_domain[] = "xn--caf-dma.example";
#ifdef NUPP_CORE_HTTP
  const int32_t length = sizeof(ace_domain) - 1;
  char mapped[sizeof(ace_domain)];

  assert(nupp_uri_idna_ascii(unicode_domain, sizeof(unicode_domain) - 1, NULL,
                             0) == length);
  assert(nupp_uri_idna_ascii(unicode_domain, sizeof(unicode_domain) - 1, mapped,
                             sizeof(mapped)) == length);
  assert(memcmp(mapped, ace_domain, (size_t)length) == 0);
  assert(nupp_uri_idna_ascii(ace_domain, sizeof(ace_domain) - 1, mapped,
                             sizeof(mapped)) == length);
  assert(memcmp(mapped, ace_domain, (size_t)length) == 0);
#else

  assert(nupp_uri_idna_ascii(unicode_domain, sizeof(unicode_domain) - 1, NULL,
                             0) == -2);
  assert(nupp_uri_idna_ascii(ace_domain, sizeof(ace_domain) - 1, NULL, 0) ==
         -2);
#endif
#endif

  puts("native transport contracts passed");

  return 0;
}
