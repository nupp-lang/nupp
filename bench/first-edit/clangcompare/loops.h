/**
 * @file
 * @brief Checked-loop reference and probe result.
 */

#ifndef LOOPS_H
#define LOOPS_H

#include <stdint.h>

typedef struct {
  int64_t value;
  int64_t site;
} Result;

enum {
  SUCCESS,
  TOTALWEIGHT,
  TOTALINDEX,
  FREQUENTBIAS,
  FREQUENTWEIGHT,
  FIBONACCINEXT
};

Result total (int64_t n, int64_t k);
Result frequent (int64_t n, int64_t bias);
Result fibonacci (int64_t n);
int64_t weight (int64_t i);

#endif
