/**
 * @file
 * @brief Exercises scalar foreign calls: narrow integers, stack arguments,
 * variadic arguments, opaque handles and library lifetime.
 *
 * The C side of catalog-ffi-abi. The guest runner builds it with -O2, so a
 * narrow argument the caller did not extend, or a narrow result the core
 * did not, shows in what the call answers: optimized code relies on the
 * ABI's extension rules instead of extending again. Apple's ARM64 ABI
 * packs stack arguments at their own size and passes every variadic
 * argument on the stack; AAPCS64 and x86-64 give each stack argument a
 * whole word and pass variadic arguments in registers while they last.
 *
 * Each part of a sum is weighted by its own power of ten, so an answer read
 * back shows which argument went missing or arrived in another's place.
 */

#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* Narrow results, from a wider argument whose high bits C drops. */
int8_t i8of (int32_t x) {
  return (int8_t)x;
}

uint8_t u8of (int32_t x) {
  return (uint8_t)x;
}

int16_t i16of (int32_t x) {
  return (int16_t)x;
}

uint16_t u16of (int32_t x) {
  return (uint16_t)x;
}

bool isodd (int32_t x) {
  return (x & 1) != 0;
}

bool negate (bool b) {
  return !b;
}

/* Narrow arguments, answered at full width as C received them. */
int64_t i8widen (int8_t v) {
  return v;
}

int64_t u8widen (uint8_t v) {
  return v;
}

int64_t i16widen (int16_t v) {
  return v;
}

int64_t u16widen (uint16_t v) {
  return v;
}

/* Narrow and word arguments past the eight integer registers. */
int64_t narrowspill (int64_t x1, int64_t x2, int64_t x3, int64_t x4, int64_t x5,
                     int64_t x6, int64_t x7, int64_t x8, int8_t a, int16_t b,
                     uint8_t c, int32_t d, int64_t e) {
  return x1 + x2 + x3 + x4 + x5 + x6 + x7 + x8 + (int64_t)a * 100 +
         (int64_t)b * 10000 + (int64_t)c * 1000000 + (int64_t)d * 100000000 +
         e * 10000000000;
}

/* Two 32-bit arguments on the stack: one word apart, or packed. */
int64_t int32spill (int32_t a1, int32_t a2, int32_t a3, int32_t a4, int32_t a5,
                    int32_t a6, int32_t a7, int32_t a8, int32_t a9,
                    int32_t a10) {
  return (int64_t)a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 + (int64_t)a9 * 100 +
         (int64_t)a10 * 10000;
}

/* A float and a double past the eight float registers. */
double floatspill (double d1, double d2, double d3, double d4, double d5,
                   double d6, double d7, double d8, float f, double g,
                   int32_t n) {
  return d1 + d2 + d3 + d4 + d5 + d6 + d7 + d8 + f * 100 + g * 1000 + n * 10000;
}

/* Variadic arguments read by the kinds `kinds` names: `l` an int64_t, `i`
 * an int, which a Boolean is promoted to, `d` a double, which a float is
 * promoted to, and `s` a string, counted by its length. The i-th argument
 * is weighted by i + 1. */
double vsum (const char *kinds, ...) {
  va_list ap;
  double total = 0;
  double weight = 1;

  va_start(ap, kinds);

  for (const char *k = kinds; *k; k++) {
    double value = 0;

    switch (*k) {
      case 'l':
        value = (double)va_arg(ap, int64_t);
        break;
      case 'i':
        value = va_arg(ap, int);
        break;
      case 'd':
        value = va_arg(ap, double);
        break;
      case 's':
        value = (double)strlen(va_arg(ap, const char *));
        break;
      default:
        va_end(ap);

        return -1;
    }

    total += value * weight;
    weight += 1;
  }

  va_end(ap);

  return total;
}

/* An opaque handle C allocates and frees, and how many are live. */
typedef struct {
  int64_t value;
  char name[32];
} Counter;

static int64_t live = 0;
static int64_t loaded = 0;

/* Runs once each time the library is loaded, so `loads` shows whether the
 * core opened it again. */
__attribute__((constructor)) static void onload (void) {
  loaded++;
}

int64_t loads (void) {
  return loaded;
}

int64_t counterlive (void) {
  return live;
}

/* A new counter, or NULL for a negative start. */
Counter *counternew (int64_t start) {
  Counter *c;

  if (start < 0) {
    return NULL;
  }

  c = calloc(1, sizeof(*c));

  if (c == NULL) {
    return NULL;
  }

  c->value = start;
  live++;

  return c;
}

/* The counter's next value, or -1 for NULL. */
int64_t counterbump (Counter *c) {
  if (c == NULL) {
    return -1;
  }

  return ++c->value;
}

/* A name inside the counter, which freeing the counter frees. */
const char *countername (Counter *c) {
  snprintf(c->name, sizeof(c->name), "counter-%lld", (long long)c->value);

  return c->name;
}

void counterfree (Counter *c) {
  if (c != NULL) {
    memset(c, 0xa5, sizeof(*c));
    free(c);
    live--;
  }
}
