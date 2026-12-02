/**
 * @file
 * @brief Minimal native runtime for testing seed archives and launcher stages.
 */

#include <stdio.h>
#include <string.h>

#ifndef CATALOG
#define CATALOG 0
#endif

int main (int argc, char **argv) {
  if (argc == 2 && strcmp(argv[1], "--catalog-runtime") == 0) {
    return CATALOG ? 0 : 1;
  }

  if (argc < 4) {
    fputs("nupp-core: usage: nupp-core BUNDLE INPUT OUTPUT [ARGUMENT...]\n",
          stderr);

    return 1;
  }

  if (argc > 4 && strcmp(argv[4], "--help") == 0) {
    puts("Usage: nupp COMMAND");
  }

  return 0;
}
