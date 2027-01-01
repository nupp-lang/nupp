/**
 * @file
 * @brief Separate C translation unit corresponding to edition/weights.nupp.
 */

#include "loops.h"

int64_t weight (int64_t i) {
  if (i == 7) {
    return 14;
  }

  return i;
}
