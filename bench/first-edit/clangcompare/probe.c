/**
 * @file
 * @brief Runs the C counterparts to the signed native Nupp probes.
 */

#include "loops.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void emit (Result result) {
  const int64_t words[] = {result.value, result.site};

  if (fwrite(words, sizeof(words), 1, stdout) != 1) {
    exit(EXIT_FAILURE);
  }
}

int main (int argc, char **argv) {
  if (argc == 2 && strcmp(argv[1], "check") == 0) {
    emit(total(-3, 7));
    emit(total(0, 0));
    emit(total(8, 7));
    emit(total(9, 8));
    emit(total(8, -1));
    emit(frequent(9, 1));
    emit(frequent(2, INT64_MIN));
    emit(frequent(3, INT64_MAX / 3));
    emit(fibonacci(0));
    emit(fibonacci(92));
    emit(fibonacci(93));

    return EXIT_SUCCESS;
  }

  if (argc == 3) {
    int64_t trips = strtoll(argv[2], NULL, 10);

    if (strcmp(argv[1], "total") == 0) {
      emit(total(trips, 7));

      return EXIT_SUCCESS;
    }

    if (strcmp(argv[1], "frequent") == 0) {
      emit(frequent(trips, 7));

      return EXIT_SUCCESS;
    }
  }

  return EXIT_FAILURE;
}
