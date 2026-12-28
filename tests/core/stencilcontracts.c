/**
 * @file
 * @brief Runs stitched code against a stand-in runtime.
 *
 * The code is what the stitcher makes of a function that allocates, calls and
 * fails (tests/core/stitchedcalls.h, which stitchtest holds to it). Each
 * runtime function here notes what it was called with, so the contract sees
 * that the arguments cross from the stencils' convention to the platform's,
 * and that entering and leaving stitched code keep the caller's registers. An
 * image's own code (native/corec/nativecode.h) is checked and copied too.
 */
#define NUPP_RUNTIME_DIGEST 77

#include "../../native/corec/nativecode.c" /* NOLINT(bugprone-suspicious-include) */
#include "../../native/corec/stencilcalls.c" /* NOLINT(bugprone-suspicious-include) */

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

#ifdef _WIN32
#include <windows.h>
#else
#include <sys/mman.h>
#endif

#ifdef __APPLE__
#include <libkern/OSCacheControl.h>
#endif

#include "stitchedcalls.h"

enum { CODE_BYTES = 65536, STORAGE_WORDS = 1024, SLOTS = 4, NOTES = 1024 };

/* The word of the context that holds its service scope
 * (nupp.runtime.core.context). */
enum { SERVICE_SCOPE = 15 };

/* The stand-in runtime's memory: a context, its service scope, a state, and the
 * frames of the caller and of the function it calls, with the window of each.
 */
static uint64_t context[STORAGE_WORDS];
static uint64_t services[STORAGE_WORDS];
static uint64_t state[STORAGE_WORDS];
static uint64_t frames[2][STORAGE_WORDS];
static uint64_t windows[2][SLOTS];
static uint64_t callee[1];

/* What was called, in order. */
static char notes[NOTES];

static void note (const char *name) {
  size_t used = strlen(notes);
  int written = snprintf(notes + used, sizeof(notes) - used, "%s ", name);

  assert(written > 0 && (size_t)written < sizeof(notes) - used);
}

/* The address of the instruction `index` counts from 1 (stitchtest). */
static void *instruction (uintptr_t index) {
  return (void *)(0x100000 + (index - 1) * 16);
}

static uint64_t word (const void *pointer) {
  return (uint64_t)(uintptr_t)pointer;
}

uint64_t guestscope_integer (void *ctx, uint64_t bits, void *scope) {
  note("integer");
  assert(ctx == context && scope == services);
  assert(bits == INT64_MAX);

  return 77;
}

uint64_t guestops_charge (void *ctx, void *frame, void *pc, void *scope) {
  note("charge");
  assert(ctx == context && scope == services);
  assert(frame == frames[0]);
  assert(pc == instruction(3));

  return 1;
}

uint64_t guestops_callValue (void *ctx, void *frame, void *pc, uint64_t base,
                             uint64_t nargs, uint64_t wanted, uint64_t hint,
                             void *scope) {
  note("callValue");
  assert(ctx == context && scope == services);
  assert(frame == frames[0]);
  assert(pc == instruction(3));
  assert(base == 0 && nargs == 1 && wanted == 1 && hint == 0);
  assert(windows[0][1] == 77);

  return 1;
}

uint64_t guestops_state (void *ctx) {
  assert(ctx == context);

  return word(state);
}

uint64_t frameaccess_active (void *at) {
  assert(at == state);

  return word(frames[1]);
}

uint64_t frameaccess_values (void *at, void *frame) {
  assert(at == state && frame == frames[1]);

  return word(windows[1]);
}

uint64_t frameaccess_integers (void *at, void *frame) {
  assert(at == state && frame == frames[1]);

  return word(windows[1] + 1);
}

uint64_t frameaccess_floats (void *at, void *frame) {
  assert(at == state && frame == frames[1]);

  return word(windows[1] + 2);
}

uint64_t frameaccess_pc (void *at, void *frame) {
  assert(at == state && frame == frames[1]);

  return word(callee);
}

void frameaccess_refresh (void *at, void *frame, void *ctx) {
  note("refresh");
  assert(at == state && frame == frames[1] && ctx == context);
}

void guesterrors_fault (void *ctx, uint64_t kind, uint64_t culprit,
                        uint64_t other) {
  (void)kind;
  (void)culprit;
  (void)other;
  note("fault");
  assert(ctx == context);
}

void guestops_fail (void *ctx, void *frame, void *pc, uint64_t status,
                    void *scope) {
  note("fail");
  assert(ctx == context && scope == services);
  assert(frame == frames[0]);
  assert(pc == instruction(4));
  assert(status != 0);
}

/* The functions this code does not call. */
#define ABSENT(result, name, parameters)                                       \
  result name parameters {                                                     \
    abort();                                                                   \
  }

/* NOLINTBEGIN(misc-unused-parameters): each has its declaration's. */
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-parameter"

ABSENT(uint64_t, coreintegers_bitsOf, (uint64_t value))
ABSENT(uint64_t, coreintegers_floatToBits, (uint64_t fbits))
ABSENT(bool, coreintegers_integralFloat, (uint64_t fbits))
ABSENT(bool, coreintegers_isInteger, (uint64_t value))
ABSENT(bool, frames_istyped, (void *frame))
ABSENT(uint64_t, frames_publish,
       (void *at, void *caller, void *child, uint64_t resumed))
ABSENT(uint64_t, frames_returnTyped,
       (void *at, void *from, uint64_t value, uint64_t integer, uint64_t number,
        uint64_t vector))
ABSENT(uint64_t, frames_returnValues,
       (void *at, void *from, void *source, uint64_t count))
ABSENT(uint64_t, guestfinalizers_quiet, (void *ctx))
ABSENT(uint64_t, guestarith_equal, (uint64_t left, uint64_t right))
ABSENT(uint64_t, guestindex_direct,
       (void *ctx, void *pc, uint64_t subject, uint64_t key, void *scope))
ABSENT(uint64_t, guestindex_equal,
       (void *ctx, void *frame, void *pc, uint64_t left, uint64_t right,
        uint64_t into, void *scope))
ABSENT(uint64_t, guestindex_read,
       (void *ctx, void *frame, void *pc, uint64_t subject, uint64_t key,
        uint64_t into, void *scope))
ABSENT(uint64_t, guestindex_write,
       (void *ctx, void *frame, void *pc, uint64_t subject, uint64_t key,
        uint64_t value, void *scope))
ABSENT(uint64_t, guestops_assume,
       (void *ctx, void *frame, void *pc, uint64_t value, void *scope))
ABSENT(uint64_t, guestindex_count, (uint64_t subject))
ABSENT(bool, guestindex_storeWord,
       (void *ctx, uint64_t subject, uint64_t kind, uint64_t index,
        uint64_t bits))
ABSENT(uint64_t, guestindex_fieldAddress,
       (uint64_t subject, uint64_t index, uint64_t place))
ABSENT(uint64_t, guestindex_fieldBits, (uint64_t kind, uint64_t address))
ABSENT(bool, guestindex_storeField,
       (void *ctx, uint64_t subject, uint64_t index, uint64_t place,
        uint64_t bits))
ABSENT(bool, guestindex_storeElement,
       (void *ctx, uint64_t subject, uint64_t index, uint64_t value,
        void *scope))
ABSENT(uint64_t, guestops_capture, (void *frame, uint64_t index))
ABSENT(uint64_t, guestops_captureOf, (uint64_t closure, uint64_t index))
ABSENT(uint64_t, guestops_cellHeader, (uint64_t value))
ABSENT(void, guestops_checkpoint, (void *ctx, void *frame, void *pc))
ABSENT(void, guestops_failure, (void *ctx, uint64_t status))
ABSENT(uint64_t, guestops_inlines,
       (void *ctx, uint64_t callee, uint64_t target, uint64_t body,
        uint64_t count, uint64_t bytes))
ABSENT(uint64_t, guestops_pooledString,
       (void *ctx, void *frame, uint64_t index, void *scope))
ABSENT(uint64_t, guestops_prepareTyped,
       (void *ctx, void *frame, void *pc, uint64_t closure, uint64_t target,
        void *scope))
ABSENT(uint64_t, guestops_resume, (void *ctx, void *frame, void *pc))
ABSENT(void, guestops_typedRefused,
       (void *ctx, void *frame, void *pc, uint64_t closure, void *scope))
ABSENT(uint64_t, guestscope_packValues,
       (void *ctx, void *source, uint64_t count, uint64_t extra, void *scope))
ABSENT(void, guestscope_raise, (void *ctx, uint64_t value, uint64_t level))
ABSENT(void, guestscope_store,
       (void *ctx, uint64_t header, uint64_t index, uint64_t value,
        void *scope))
ABSENT(uint64_t, threads_park,
       (void *ctx, void *frame, void *pc, uint64_t slot, void *scope))
ABSENT(uint64_t, threads_yieldValue,
       (void *ctx, void *frame, void *pc, uint64_t slot, uint64_t value,
        void *scope))
ABSENT(uint64_t, typedstorage_closeRegion, (void *ctx, uint64_t start))
ABSENT(uint64_t, typedstorage_collectedObject,
       (void *ctx, uint64_t refs, uint64_t raws, void *scope))
ABSENT(uint64_t, typedstorage_frameObject,
       (void *ctx, uint64_t refs, uint64_t raws, void *scope))
ABSENT(uint64_t, framedtables_frameTable,
       (void *ctx, uint64_t form, uint64_t sequence, uint64_t entries,
        void *scope))
ABSENT(void, typedstorage_markStored, (uint64_t object))
ABSENT(uint64_t, typedstorage_objectFor,
       (void *ctx, uint64_t destination, uint64_t refs, uint64_t raws,
        void *scope))
ABSENT(uint64_t, typedstorage_laterObject,
       (void *ctx, uint64_t refs, uint64_t raws, void *scope))
ABSENT(void, typedstorage_pay, (void *ctx, void *scope))
ABSENT(uint64_t, typedstorage_heldObject,
       (uint64_t named, uint64_t refs, uint64_t raws, void *scope))
ABSENT(uint64_t, typedstorage_framedCell,
       (void *ctx, uint64_t value, uint64_t region, void *scope))
ABSENT(uint64_t, typedstorage_framedClosure,
       (void *ctx, uint64_t base, uint64_t count, uint64_t region,
        uint64_t target, void *scope))
ABSENT(uint64_t, typedstorage_openRegion, (void *ctx))
ABSENT(uint64_t, typedstorage_ownedObject, (void *ctx, uint64_t raws))
ABSENT(uint64_t, typedstorage_regionObject,
       (void *ctx, uint64_t refs, uint64_t raws, void *scope))
ABSENT(uint64_t, framedtables_regionTable,
       (void *ctx, uint64_t form, uint64_t sequence, uint64_t entries,
        void *scope))
ABSENT(void, typedstorage_releaseOwned,
       (void *ctx, uint64_t object, void *scope))
ABSENT(uint64_t, typedstorage_resultObject,
       (void *ctx, uint64_t refs, uint64_t raws, void *scope))
ABSENT(void, typedstorage_storeReference,
       (void *ctx, uint64_t object, uint64_t word, uint64_t value, void *scope))

const struct stitchedmove *nuppstitchonward (void *ctx, void *at, void *pc,
                                             const void *from) {
  static struct stitchedmove move;

  (void)ctx;
  assert(from);
  assert(at == frames[1]);
  move = (struct stitchedmove){
      {pc, at, windows[1], windows[1] + 1, windows[1] + 2, 0},
      (uint64_t)(uintptr_t)nuppstitchedleave};

  return &move;
}

ABSENT(const struct stitchedmove *, nuppstitchstep,
       (void *ctx, void *at, void *pc))
ABSENT(const struct stitchedmove *, nuppstitchgetkey,
       (void *ctx, void *at, void *pc))
ABSENT(const struct stitchedmove *, nuppstitchsetkey,
       (void *ctx, void *at, void *pc))
ABSENT(const struct stitchedmove *, nuppstitchgetidx,
       (void *ctx, void *at, void *pc))
ABSENT(const struct stitchedmove *, nuppstitchsetidx,
       (void *ctx, void *at, void *pc))
ABSENT(const struct stitchedmove *, nuppstitchconstant,
       (void *ctx, void *at, void *pc))
ABSENT(const struct stitchedmove *, nuppstitchlibrary,
       (void *ctx, void *at, void *pc))
ABSENT(const struct stitchedmove *, nuppstitcheq,
       (void *ctx, void *at, void *pc))
ABSENT(uint64_t, step_boxedType, (uint64_t value))
ABSENT(uint64_t, guestforeign_staged,
       (void *ctx, void *frame, void *pc, uint64_t index, uint64_t base,
        uint64_t count, void *scope))

#pragma GCC diagnostic pop

/* NOLINTEND(misc-unused-parameters) */

/* Loads the code into executable pages, each function outside where the
 * stitcher left room for its address. */
static unsigned char *load (void) {
#ifdef _WIN32
  unsigned char *code =
      VirtualAlloc(NULL, CODE_BYTES, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
#else
  unsigned char *code = mmap(NULL, CODE_BYTES, PROT_READ | PROT_WRITE,
                             MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  assert(code != MAP_FAILED);
#endif

  assert(code);
  _Static_assert(sizeof(stitchedcode) <= CODE_BYTES, "the code fits");
  memcpy(code, stitchedcode, sizeof(stitchedcode));

  for (size_t at = 0; at < sizeof(stitchedcalls) / sizeof(stitchedcalls[0]);
       at++) {
    const char *name = stitchedcalls[at].name;
    uint64_t address = nuppstencilcall(name, strlen(name));

    assert(address);
    memcpy(code + stitchedcalls[at].offset, &address, sizeof(address));
  }

#ifdef _WIN32

  DWORD before;

  assert(VirtualProtect(code, CODE_BYTES, PAGE_EXECUTE_READ, &before));
  assert(FlushInstructionCache(GetCurrentProcess(), code, CODE_BYTES));
#else

  assert(!mprotect(code, CODE_BYTES, PROT_READ | PROT_EXEC));

#ifdef __APPLE__

  sys_icache_invalidate(code, CODE_BYTES);
#else

  __builtin___clear_cache((char *)code, (char *)code + CODE_BYTES);
#endif
#endif

  return code;
}

/* The platform's ABI probe (tests/core/bridgeabi.S and its siblings): it calls
 * `entry` with known values in the registers a function must keep, and
 * reports what it answered and a mask of those it changed. */
typedef uint64_t (*Entry)(const uint64_t *packet, uint64_t *output);

extern void nuppabiprobe (Entry entry, const uint64_t *packet, uint64_t *output,
                          uint64_t *report);

/* Enters the code at `packet`, which leaves at `output`. */
static uint64_t enter (const uint64_t *packet, uint64_t *output) {
  return nuppstitchedenter(packet, frames[0], windows[0], context,
                           (struct stitchedexit *)output);
}

/* Enters the code at `entry` and answers what it did, with the caller's
 * registers kept. */
static uint64_t run (const unsigned char *entry, struct stitchedexit *left) {
  uint64_t report[2] = {0, 0};

  notes[0] = 0;
  nuppabiprobe(enter, (const uint64_t *)entry, (uint64_t *)left, report);
  assert(report[1] == 0);

  return report[0];
}

/* The words of a native code section with one function that calls one of the
 * runtime's, whose code is CODE_WORDS words and ends with the address of it. */
enum {
  TABLE_AT = HEADER_WORDS,
  NAMES_AT = TABLE_AT + 1,
  TEXT_AT = NAMES_AT + NAME_WORDS,
  TEXT_WORDS = 4,
  CODE_AT = TEXT_AT + TEXT_WORDS,
  CODE_WORDS = 4,
  SECTION_WORDS = CODE_AT + CODE_WORDS
};

static const char called_name[] = "nupp.runtime.core.frames.publish";

/* Code that is linked in: the section's that names it. */
const uint64_t nuppnativelinked[NATIVE_LINKED_CODE + 1] = {99};
uint64_t nuppnativelinkedslots[1];

static void writesection (uint64_t *section, const char *name) {
  const uint64_t header[HEADER_WORDS] = {
      [HEADER_MAGIC] = MAGIC,
      [HEADER_VERSION] = VERSION,
      [HEADER_BYTES] = SECTION_WORDS * WORD_BYTES,
      [HEADER_MACHINE] = MACHINE,
      [HEADER_BACKEND] = BACKEND,
      [HEADER_RUNTIME] = NUPP_RUNTIME_DIGEST,
      [HEADER_FUNCTIONS] = 1,
      [HEADER_TABLE] = TABLE_AT * WORD_BYTES,
      [HEADER_NAMES] = NAMES_AT * WORD_BYTES,
      [HEADER_NAME_COUNT] = 1,
      [HEADER_CODE] = CODE_AT * WORD_BYTES,
      [HEADER_CODE_BYTES] = CODE_WORDS * WORD_BYTES,
      [HEADER_SLOTS] = (CODE_WORDS - 1) * WORD_BYTES,
      [HEADER_IDENTITY] = 98,
  };

  memset(section, 0, SECTION_WORDS * WORD_BYTES);
  memcpy(section, header, sizeof(header));
  section[NAMES_AT + NAME_AT] = TEXT_AT * WORD_BYTES;
  section[NAMES_AT + NAME_BYTES] = strlen(name);
  memcpy(section + TEXT_AT, name, strlen(name));
  section[CODE_AT] = CODE_WORDS * WORD_BYTES;
}

/* A section is copied with the runtime's addresses in place, and one that is
 * another build's, or calls what is not there, is not. */
static void checksections (void) {
  uint64_t section[SECTION_WORDS];
  uint64_t copy[CODE_WORDS];

  writesection(section, called_name);
  assert(nuppnativebytes(section) == sizeof(copy));
  nuppnativecopy(section, copy);
  assert(copy[0] == sizeof(copy));
  assert(copy[CODE_WORDS - 1] ==
         nuppstencilcall(called_name, strlen(called_name)));

  assert(!nuppnativelinkedcode(section));
  section[HEADER_IDENTITY] = nuppnativelinked[0];
  assert(nuppnativelinkedcode(section) ==
         nuppnativelinked + NATIVE_LINKED_CODE);
  assert(nuppnativelinkedslots[0] == copy[CODE_WORDS - 1]);
  assert(nuppnativeislinked(nuppnativelinkedcode(section)));
  assert(!nuppnativeislinked(copy));

  for (int word = HEADER_MAGIC; word <= HEADER_RUNTIME; word++) {
    writesection(section, called_name);
    section[word] = word == HEADER_BYTES ? WORD_BYTES : section[word] + 1;
    assert(!nuppnativebytes(section));
  }

  writesection(section, called_name);
  section[HEADER_SLOTS] += WORD_BYTES;
  assert(!nuppnativebytes(section));
  writesection(section, "nupp");
  assert(!nuppnativebytes(section));
}

int main (void) {
  checksections();

  const unsigned char *code = load();
  struct stitchedexit left;

  context[SERVICE_SCOPE] = word(services);

  /* The value slots, then the integers: the largest there is, and one. */
  windows[0][2] = INT64_MAX;
  windows[0][3] = 1;

  /* The box and the call run, and the callee is the interpreter's. */
  run(code, &left);
  assert(!strcmp(notes, "integer charge callValue refresh "));
  assert(left.pc == callee);
  assert(left.frame == frames[1]);
  assert(left.regs == windows[1]);
  assert(left.ints == windows[1] + 1);
  assert(left.floats == windows[1] + 2);

  /* The callee returned, and the sum overflows. */
  assert(run(code + STITCHED_AFTER_CALL, &left) == 0);
  assert(!left.pc);
  assert(!strcmp(notes, "fault fail "));

  assert(!nuppstencilcall("nupp", strlen("nupp")));
  puts("stitched code contracts passed");

  return 0;
}
