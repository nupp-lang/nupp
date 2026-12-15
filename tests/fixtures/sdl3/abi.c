/**
 * @file
 * @brief Prints the C layouts that the SDL3 bindings depend on.
 *
 * The SDL3 header layout probe: a test-only program that prints, as JSON,
 * the size, alignment and field offsets of every SDL3 structure the runtime
 * declares for itself (nupp.runtime.provider.sdl). It is compiled against the
 * headers of the pinned release, and the SDL3 conformance check
 * (tests/stdlib/io/device/sdlbindingstest.nupp, given the output through
 * NUPP_SDL3_ABI) holds each of the runtime's layouts to what these headers
 * say. The output is one object keyed by the C name of each layout:
 *
 *   {
 *   "SDL_CommonEvent":{"size":16,"alignment":8,"fields":{"type":0,...}},
 *   ...
 *   }
 *
 * A layout lists the fields the runtime declares, which need not be all of
 * the C structure's.
 */

#include <SDL3/SDL.h>

#include <stddef.h>
#include <stdio.h>

/* Opens the entry for layout T through the opening brace of its fields. The
 * entry is closed by printing "}}". */
#define TYPE(T)                                                                \
  printf("\"" #T "\":{\"size\":%zu,\"alignment\":%zu,\"fields\":{", sizeof(T), \
         _Alignof(T))

/* One field's offset; fields are separated by the caller's commas. */
#define FIELD(T, F) printf("\"" #F "\":%zu", offsetof(T, F))

int main (void) {
  puts("{");
  TYPE(SDL_CommonEvent);
  FIELD(SDL_CommonEvent, type);
  putchar(',');
  FIELD(SDL_CommonEvent, reserved);
  putchar(',');
  FIELD(SDL_CommonEvent, timestamp);
  puts("}},");

  TYPE(SDL_WindowEvent);
  FIELD(SDL_WindowEvent, type);
  putchar(',');
  FIELD(SDL_WindowEvent, reserved);
  putchar(',');
  FIELD(SDL_WindowEvent, timestamp);
  putchar(',');
  FIELD(SDL_WindowEvent, windowID);
  putchar(',');
  FIELD(SDL_WindowEvent, data1);
  putchar(',');
  FIELD(SDL_WindowEvent, data2);
  puts("}},");

  TYPE(SDL_UserEvent);
  FIELD(SDL_UserEvent, type);
  putchar(',');
  FIELD(SDL_UserEvent, reserved);
  putchar(',');
  FIELD(SDL_UserEvent, timestamp);
  putchar(',');
  FIELD(SDL_UserEvent, windowID);
  putchar(',');
  FIELD(SDL_UserEvent, code);
  putchar(',');
  FIELD(SDL_UserEvent, data1);
  putchar(',');
  FIELD(SDL_UserEvent, data2);
  puts("}},");

  TYPE(SDL_Event);
  FIELD(SDL_Event, type);
  putchar(',');
  FIELD(SDL_Event, common);
  putchar(',');
  FIELD(SDL_Event, window);
  putchar(',');
  FIELD(SDL_Event, user);
  putchar(',');
  FIELD(SDL_Event, padding);
  puts("}}");
  puts("}");

  return 0;
}
