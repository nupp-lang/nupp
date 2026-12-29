/**
 * @file
 * @brief Checks and copies the code an image carries.
 */
#include "nativecode.h"
#include "nativelinked.h"
#include "releasecalls.h"

#include <string.h>

/* What the runtime was made from, which code compiled for it names
 * (nupp.build.declarations.builders). `nupp __core-c` writes it beside the
 * runtime's C. The pinned compiler does not, and what it builds runs no
 * section. */
#ifdef NUPP_RUNTIME_DIGEST

/* The program that includes this file says which. */
#elif __has_include("runtimedigest.h")
#include "runtimedigest.h"
#else
#define NUPP_RUNTIME_DIGEST 0
#endif

/* "nuppcode", and the versions of the layout and of how code is entered, left
 * and calls the runtime (nupp.core.native.section). */
#define MAGIC 0x65646f637070756eULL
#define VERSION 2
#define BACKEND 2

/* The version of code that only a program it is linked into has. */
#define LINKED_BACKEND 3

#if defined(__aarch64__)
#define MACHINE 1
#else
#define MACHINE 2
#endif

#define WORD_BYTES ((uint64_t)8)

/* The words of the header. */
enum header {
  HEADER_MAGIC,
  HEADER_VERSION,
  HEADER_BYTES,
  HEADER_MACHINE,
  HEADER_BACKEND,
  HEADER_RUNTIME,
  HEADER_FUNCTIONS,
  HEADER_TABLE,
  HEADER_NAMES,
  HEADER_NAME_COUNT,
  HEADER_CODE,
  HEADER_CODE_BYTES,
  HEADER_SLOTS,
  HEADER_IDENTITY,
  HEADER_WORDS
};

/* The words of a name's row: where its text is, and its bytes. */
enum name { NAME_AT, NAME_BYTES, NAME_WORDS };

static uint64_t wordat (const unsigned char *section, uint64_t offset) {
  uint64_t word;
  memcpy(&word, section + offset, sizeof(word));

  return word;
}

static uint64_t field (const unsigned char *section, enum header word) {
  return wordat(section, word * WORD_BYTES);
}

/* Whether `count` things of `width` bytes lie at `offset` in `bytes`. */
static int within (uint64_t bytes, uint64_t offset, uint64_t count,
                   uint64_t width) {
  return offset % WORD_BYTES == 0 && offset <= bytes &&
         count <= (bytes - offset) / width;
}

/* Whether the code linked into the program is this section's. */
static int islinked (const unsigned char *section) {
  uint64_t identity = field(section, HEADER_IDENTITY);

  return identity && nuppnativelinked[NATIVE_LINKED_IDENTITY] == identity;
}

/* The address of the runtime's function name `index` names, or 0. */
static uint64_t called (const unsigned char *section, uint64_t index) {
  uint64_t bytes = field(section, HEADER_BYTES);
  uint64_t row = field(section, HEADER_NAMES) + index * NAME_WORDS * WORD_BYTES;
  uint64_t at = wordat(section, row + NAME_AT * WORD_BYTES);
  uint64_t length = wordat(section, row + NAME_BYTES * WORD_BYTES);

  if (!within(bytes, at, length, 1)) {
    return 0;
  }

  return nuppruntimecall((const char *)section + at, (size_t)length);
}

/* Whether this program has the code of `section`: its own copy, or linked in.
 */
static int hascode (const unsigned char *section) {
  uint64_t backend = field(section, HEADER_BACKEND);

  return backend == BACKEND || (backend == LINKED_BACKEND && islinked(section));
}

size_t nuppnativebytes (const void *image) {
  const unsigned char *section = image;

  if (field(section, HEADER_MAGIC) != MAGIC ||
      field(section, HEADER_VERSION) != VERSION ||
      field(section, HEADER_MACHINE) != MACHINE || !hascode(section) ||
      !NUPP_RUNTIME_DIGEST ||
      field(section, HEADER_RUNTIME) != NUPP_RUNTIME_DIGEST) {
    return 0;
  }

  uint64_t bytes = field(section, HEADER_BYTES);
  uint64_t codebytes = field(section, HEADER_CODE_BYTES);
  uint64_t names = field(section, HEADER_NAME_COUNT);

  if (!within(bytes, field(section, HEADER_CODE), codebytes, 1) ||
      !within(codebytes, field(section, HEADER_SLOTS), names, WORD_BYTES) ||
      !within(bytes, field(section, HEADER_NAMES), names,
              NAME_WORDS * WORD_BYTES) ||
      !within(bytes, field(section, HEADER_TABLE),
              field(section, HEADER_FUNCTIONS), WORD_BYTES)) {
    return 0;
  }

  for (uint64_t index = 0; index < names; index++) {
    if (!called(section, index)) {
      return 0;
    }
  }

  return (size_t)codebytes;
}

void nuppnativecopy (const void *image, void *code) {
  const unsigned char *section = image;
  unsigned char *slots = (unsigned char *)code + field(section, HEADER_SLOTS);
  uint64_t names = field(section, HEADER_NAME_COUNT);
  memcpy(code, section + field(section, HEADER_CODE),
         (size_t)field(section, HEADER_CODE_BYTES));

  for (uint64_t index = 0; index < names; index++) {
    uint64_t address = called(section, index);
    memcpy(slots + index * WORD_BYTES, &address, sizeof(address));
  }
}

uint64_t nuppnativeidentity (const void *image) {
  return field(image, HEADER_IDENTITY);
}

const void *nuppnativelinkedcode (const void *image) {
  if (!islinked(image)) {
    return 0;
  }

  uint64_t names = field(image, HEADER_NAME_COUNT);

  /* Every thread that runs the program writes the same. */
  for (uint64_t index = 0; index < names; index++) {
    nuppnativelinkedslots[index] = called(image, index);
  }

  return nuppnativelinked + NATIVE_LINKED_CODE;
}

int nuppnativeislinked (const void *code) {
  return code == nuppnativelinked + NATIVE_LINKED_CODE;
}
