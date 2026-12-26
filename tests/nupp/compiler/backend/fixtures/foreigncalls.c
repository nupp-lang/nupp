/**
 * @file
 * @brief C functions of each signature class, for foreigncallstest.
 *
 * Each function keeps every argument it is given, extended to a word from
 * its own type, and answers a value of its result type. It is built with -O2,
 * so an argument the caller did not extend shows: optimized code relies on the
 * platform's extension rules instead of extending again.
 *
 * With WINDOWS_CONVENTION, the functions follow Windows' C convention on
 * whatever platform this is built for, which only clang can do.
 */

#include <stdarg.h>
#include <stdint.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
#else
#include <sys/mman.h>
#endif

#ifdef WINDOWS_CONVENTION
#define CALLED __attribute__((ms_abi))
#define LIST __builtin_ms_va_list
#define START(list, last) __builtin_ms_va_start(list, last)
#define END(list) __builtin_ms_va_end(list)
#else
#define CALLED
#define LIST va_list
#define START(list, last) va_start(list, last)
#define END(list) va_end(list)
#endif

#ifdef _WIN32
#define EXPORTED __declspec(dllexport)
#else
#define EXPORTED __attribute__((visibility("default")))
#endif

#define ARRAY_LENGTH(array) (sizeof(array) / sizeof(*(array)))

enum { KEPT = 32, ARENA_WORDS = 512 };

static uint64_t kept[KEPT];
static uint64_t count;

static void begin (void) {
  count = 0;
}

static void whole (int64_t value) {
  kept[count++] = (uint64_t)value;
}

static void real (double value) {
  memcpy(&kept[count++], &value, sizeof value);
}

/* More words than there are registers for them. */
CALLED static int64_t words (int64_t a, int64_t b, int64_t c, int64_t d,
                             int64_t e, int64_t f, int64_t g, int64_t h,
                             int64_t i, int64_t j, int64_t k) {
  begin();
  whole(a);
  whole(b);
  whole(c);
  whole(d);
  whole(e);
  whole(f);
  whole(g);
  whole(h);
  whole(i);
  whole(j);
  whole(k);

  return INT64_MIN + 1;
}

CALLED static int8_t narrow (int8_t a, uint8_t b, int16_t c, uint16_t d,
                             int32_t e, uint32_t f) {
  begin();
  whole(a);
  whole(b);
  whole(c);
  whole(d);
  whole(e);
  whole(f);

  return -3;
}

/* Narrow arguments past the registers: packed on macOS, a word each elsewhere. */
CALLED static uint8_t narrowstack (int64_t a, int64_t b, int64_t c, int64_t d,
                                   int64_t e, int64_t f, int64_t g, int64_t h,
                                   int8_t i, uint8_t j, int16_t k, uint16_t l,
                                   uint8_t m, int32_t n, int8_t o, int64_t p) {
  begin();
  whole(a);
  whole(b);
  whole(c);
  whole(d);
  whole(e);
  whole(f);
  whole(g);
  whole(h);
  whole(i);
  whole(j);
  whole(k);
  whole(l);
  whole(m);
  whole(n);
  whole(o);
  whole(p);

  return 250;
}

CALLED static float floats (float a, double b, float c, double d, float e,
                            double f, float g, double h, float i, float j,
                            double k, float l) {
  begin();
  real(a);
  real(b);
  real(c);
  real(d);
  real(e);
  real(f);
  real(g);
  real(h);
  real(i);
  real(j);
  real(k);
  real(l);

  return -1.5f;
}

/* Integers and floats count their registers apart. */
CALLED static double mixed (int32_t a, double b, int8_t c, float d, int64_t e,
                            double f, uint16_t g, float h) {
  begin();
  whole(a);
  real(b);
  whole(c);
  real(d);
  whole(e);
  real(f);
  whole(g);
  real(h);

  return 0.1;
}

/* Keeps what `kinds` names: `i` an int, `l` a word and `d` a double. */
static void rest (const char *kinds, LIST *list) {
  for (; *kinds; kinds += 1) {
    if (*kinds == 'i') {
      whole(va_arg(*list, int));
    }
    else if (*kinds == 'l') {
      whole(va_arg(*list, int64_t));
    }
    else {
      real(va_arg(*list, double));
    }
  }
}

CALLED static int32_t variadic (const char *kinds, ...) {
  LIST list;

  begin();
  START(list, kinds);
  rest(kinds, &list);
  END(list);

  return -7;
}

/* Declared floats, which Windows takes in integer registers here. */
CALLED static double variadicfloats (double a, float b, const char *kinds,
                                     ...) {
  LIST list;

  begin();
  real(a);
  real(b);
  START(list, kinds);
  rest(kinds, &list);
  END(list);

  return -0.25;
}

/* No register is left where the variadic arguments start, and a declared
 * argument is already on the stack. */
CALLED static uint16_t variadicstack (int64_t a, int64_t b, int64_t c, int64_t d,
                                      int64_t e, int64_t f, int64_t g,
                                      int64_t h, int8_t i, const char *kinds,
                                      ...) {
  LIST list;

  begin();
  whole(a);
  whole(b);
  whole(c);
  whole(d);
  whole(e);
  whole(f);
  whole(g);
  whole(h);
  whole(i);
  START(list, kinds);
  rest(kinds, &list);
  END(list);

  return 65000;
}

typedef void (*function) (void);

static const function functions[] = {
    (function)words,          (function)narrow,        (function)narrowstack,
    (function)floats,         (function)mixed,         (function)variadic,
    (function)variadicfloats, (function)variadicstack,
};

/* The address of each function, in the order above, or 0 past the last. */
EXPORTED uint64_t foreigncalladdress (uint64_t index) {
  return index < ARRAY_LENGTH(functions) ? (uint64_t)(uintptr_t)functions[index]
                                         : 0;
}

/* How many arguments the last function called was given. */
EXPORTED uint64_t foreigncallcount (void) {
  return count;
}

EXPORTED uint64_t foreigncallkept (uint64_t index) {
  return kept[index];
}

/* The words the code reads its function and its arguments from, and writes what
 * it kept across the call to. */
static uint64_t packet[KEPT + 8];

/* What the code spills in. */
static _Alignas(16) uint64_t arena[ARENA_WORDS];

EXPORTED void foreigncallput (uint64_t index, uint64_t value) {
  packet[index] = value;
}

EXPORTED uint64_t foreigncallget (uint64_t index) {
  return packet[index];
}

/* The bits of `value` as a float of `bytes`. */
EXPORTED uint64_t foreigncallbits (double value, uint64_t bytes) {
  float shorter = (float)value;
  uint32_t half;
  uint64_t word;

  if (bytes == sizeof half) {
    memcpy(&half, &shorter, sizeof half);

    return half;
  }

  memcpy(&word, &value, sizeof word);

  return word;
}

/* Copies `bytes` of code to pages that are then executable: its address, or 0
 * when the system refuses. */
EXPORTED uint64_t foreigncallload (const char *code, uint64_t bytes) {
  char *pages;

#ifdef _WIN32
  DWORD before;

  pages =
      VirtualAlloc(NULL, bytes, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);

  if (!pages) {
    return 0;
  }

  memcpy(pages, code, bytes);

  if (!VirtualProtect(pages, bytes, PAGE_EXECUTE_READ, &before) ||
      !FlushInstructionCache(GetCurrentProcess(), pages, bytes)) {
    return 0;
  }
#else
  pages = mmap(NULL, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1,
               0);

  if (pages == MAP_FAILED) {
    return 0;
  }

  memcpy(pages, code, bytes);

  if (mprotect(pages, bytes, PROT_READ | PROT_EXEC)) {
    return 0;
  }

  __builtin___clear_cache(pages, pages + bytes);
#endif

  return (uint64_t)(uintptr_t)pages;
}

/* Runs code foreigncallload placed, which answers a word. */
EXPORTED uint64_t foreigncallenter (uint64_t code) {
  return ((uint64_t (*)(uint64_t *, uint64_t *))(uintptr_t)code)(arena,
                                                                 packet);
}
