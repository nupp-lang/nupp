/**
 * @file
 * @brief Prints the C layout of NativeSurfaceSourceV1.
 *
 * A test-only program. tests/stdlib/io/window/windowtest.nupp, given the output
 * through NUPP_SURFACESOURCE_ABI, holds the runtime's declaration of the struct
 * (nupp.window.surfaces) to what this header says. The output is one object:
 *
 *   {"NativeSurfaceSourceV1":{"size":64,"alignment":8,"fields":{"version":0}}}
 */

#include "nuppsurfacesource.h"

#include <stddef.h>
#include <stdio.h>

#define FIELD(F) printf("\"" #F "\":%zu", offsetof(NativeSurfaceSourceV1, F))

int main (void) {
  printf(
      "{\"NativeSurfaceSourceV1\":{\"size\":%zu,\"alignment\":%zu,\"fields\":{",
      sizeof(NativeSurfaceSourceV1), _Alignof(NativeSurfaceSourceV1));
  FIELD(version);
  putchar(',');
  FIELD(platform);
  putchar(',');
  FIELD(handle0);
  putchar(',');
  FIELD(handle1);
  putchar(',');
  FIELD(window);
  putchar(',');
  FIELD(userdata);
  putchar(',');
  FIELD(retain);
  putchar(',');
  FIELD(release);
  putchar(',');
  FIELD(label);
  puts("}}}");

  return 0;
}
