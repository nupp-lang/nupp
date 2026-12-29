/**
 * @file
 * @brief Enters compiled code, and checks and copies an image's.
 *
 * The code entered is a stand-in written here, by the convention of what the
 * release backend writes (nupp.core.optimize.entries), so the contract sees
 * that entering and leaving it keep the caller's registers. The code an image
 * carries (native/corec/nativecode.h) is checked and copied too.
 */
#define NUPP_RUNTIME_DIGEST 77

#include "../../native/corec/nativecode.c" /* NOLINT(bugprone-suspicious-include) */
#include "../../native/corec/releasecalls.c" /* NOLINT(bugprone-suspicious-include) */

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

/* The functions of the runtime, none of which is called here. */
#define ABSENT(result, name, symbol, parameters, arguments)                    \
  result name parameters {                                                     \
    abort();                                                                   \
  }

/* NOLINTBEGIN(misc-unused-parameters): each has its declaration's. */
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-parameter"

RUNTIME_CALLS(ABSENT)

#pragma GCC diagnostic pop

/* NOLINTEND(misc-unused-parameters) */

/* What the stand-in answers. */
enum { ANSWER = 42 };

/* Code as the release backend writes it: it starts with the frame, the window
 * and the context in fixed registers, notes them in the exit record, and
 * changes every register its caller has to have kept. */
extern void nupptestcode (void);

#if defined(__x86_64__)
__asm__(ENTRY(nupptestcode) "movq 8(%rsp), %rax\n\t"
                            "movq %r14, (%rax)\n\t"
                            "movq %r12, 8(%rax)\n\t"
                            "movq %r13, 16(%rax)\n\t"
                            "xorl %ebx, %ebx\n\t"
                            "xorl %ebp, %ebp\n\t"
                            "xorl %esi, %esi\n\t"
                            "xorl %edi, %edi\n\t"
                            "xorl %r12d, %r12d\n\t"
                            "xorl %r13d, %r13d\n\t"
                            "xorl %r14d, %r14d\n\t"
                            "xorl %r15d, %r15d\n\t"
                            "xorps %xmm6, %xmm6\n\t"
                            "xorps %xmm15, %xmm15\n\t"
                            "movl $42, %eax\n\t"
                            "retq\n\t");
#else
__asm__(ENTRY(nupptestcode) "ldr x16, [sp, #160]\n\t"
                            "str x22, [x16]\n\t"
                            "stp x20, x21, [x16, #8]\n\t"
                            "mov x19, xzr\n\t"
                            "mov x20, xzr\n\t"
                            "mov x21, xzr\n\t"
                            "mov x22, xzr\n\t"
                            "mov x23, xzr\n\t"
                            "mov x24, xzr\n\t"
                            "mov x25, xzr\n\t"
                            "mov x26, xzr\n\t"
                            "mov x27, xzr\n\t"
                            "mov x28, xzr\n\t"
                            "fmov d8, xzr\n\t"
                            "fmov d15, xzr\n\t"
                            "mov x0, #42\n\t"
                            "ret\n\t");
#endif

/* The stand-in's frame, window and context. */
static uint64_t frame[1];
static uint64_t window[1];
static uint64_t context[1];

/* The platform's ABI probe (tests/core/bridgeabi.S and its siblings): it calls
 * `entry` with known values in the registers a function must keep, and
 * reports what it answered and a mask of those it changed. */
typedef uint64_t (*Entry)(const uint64_t *packet, uint64_t *output);

extern void nuppabiprobe (Entry entry, const uint64_t *packet, uint64_t *output,
                          uint64_t *report);

/* Enters the stand-in, which leaves at `output`. */
static uint64_t enter (const uint64_t *packet, uint64_t *output) {
  (void)packet;

  return nuppcodeenter((const void *)(uintptr_t)nupptestcode, frame, window,
                       context, (struct codeexit *)output);
}

/* Compiled code has the caller's registers back when it leaves. */
static void checkentering (void) {
  struct codeexit left;
  uint64_t report[2] = {0, 0};

  nuppabiprobe(enter, NULL, (uint64_t *)&left, report);
  assert(report[0] == ANSWER);
  assert(report[1] == 0);
  assert(left.pc == context);
  assert(left.frame == frame);
  assert(left.regs == window);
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
         nuppruntimecall(called_name, strlen(called_name)));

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

  /* What clang compiled runs only where it is linked in. */
  writesection(section, called_name);
  section[HEADER_BACKEND] = LINKED_BACKEND;
  assert(!nuppnativebytes(section));
  section[HEADER_IDENTITY] = nuppnativelinked[0];
  assert(nuppnativebytes(section) == sizeof(copy));

  writesection(section, called_name);
  section[HEADER_SLOTS] += WORD_BYTES;
  assert(!nuppnativebytes(section));
  writesection(section, "nupp");
  assert(!nuppnativebytes(section));
}

int main (void) {
  checksections();
  checkentering();
  assert(!nuppruntimecall("nupp", strlen("nupp")));
  puts("release code contracts passed");

  return 0;
}
