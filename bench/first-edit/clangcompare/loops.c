/**
 * @file
 * @brief Checked C reference for edition/loops.nupp.
 */

#include "loops.h"

Result total (int64_t n, int64_t k) {
  int64_t sum = 0;
  int64_t i = 0;

  while (i < n) {
    if (i == k) {
      int64_t term = weight(i);

      if (__builtin_add_overflow(sum, term, &sum)) {
        return (Result){0, TOTALWEIGHT};
      }
    }
    else {
      if (__builtin_add_overflow(sum, i, &sum)) {
        return (Result){0, TOTALINDEX};
      }
    }

    i += 1;
  }

  return (Result){sum, SUCCESS};
}

Result frequent (int64_t n, int64_t bias) {
  int64_t sum = 0;
  int64_t i = 0;

  while (i < n) {
    if (__builtin_add_overflow(sum, bias, &sum)) {
      return (Result){0, FREQUENTBIAS};
    }

    int64_t term = weight(i);

    if (__builtin_add_overflow(sum, term, &sum)) {
      return (Result){0, FREQUENTWEIGHT};
    }

    i += 1;
  }

  return (Result){sum, SUCCESS};
}

Result fibonacci (int64_t n) {
  int64_t prev = 1;
  int64_t current = 0;
  int64_t remaining = n;

  while (remaining > 0) {
    int64_t next;

    if (__builtin_add_overflow(prev, current, &next)) {
      return (Result){0, FIBONACCINEXT};
    }

    prev = current;
    current = next;
    remaining -= 1;
  }

  return (Result){current, SUCCESS};
}
