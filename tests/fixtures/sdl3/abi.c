/**
 * @file
 * @brief Prints the C layouts that the SDL3 bindings depend on.
 *
 * The SDL3 header layout probe: a test-only program that prints, as JSON,
 * the size, alignment and field offsets of every SDL3 structure the runtime
 * declares for itself (nupp.runtime.provider.sdl and
 * nupp.runtime.provider.sdlvideo). It is compiled against the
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
 * the C structure's. The entry "constants" holds the value of each SDL3
 * constant the runtime names, keyed by its C name.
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

/* One constant's value; constants are separated by the caller's commas. */
#define CONSTANT(C) printf("\"" #C "\":%lu", (unsigned long)(C))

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

  TYPE(SDL_GamepadDeviceEvent);
  FIELD(SDL_GamepadDeviceEvent, type);
  putchar(',');
  FIELD(SDL_GamepadDeviceEvent, reserved);
  putchar(',');
  FIELD(SDL_GamepadDeviceEvent, timestamp);
  putchar(',');
  FIELD(SDL_GamepadDeviceEvent, which);
  puts("}},");

  TYPE(SDL_GamepadButtonEvent);
  FIELD(SDL_GamepadButtonEvent, type);
  putchar(',');
  FIELD(SDL_GamepadButtonEvent, reserved);
  putchar(',');
  FIELD(SDL_GamepadButtonEvent, timestamp);
  putchar(',');
  FIELD(SDL_GamepadButtonEvent, which);
  putchar(',');
  FIELD(SDL_GamepadButtonEvent, button);
  putchar(',');
  FIELD(SDL_GamepadButtonEvent, down);
  puts("}},");

  TYPE(SDL_GamepadAxisEvent);
  FIELD(SDL_GamepadAxisEvent, type);
  putchar(',');
  FIELD(SDL_GamepadAxisEvent, reserved);
  putchar(',');
  FIELD(SDL_GamepadAxisEvent, timestamp);
  putchar(',');
  FIELD(SDL_GamepadAxisEvent, which);
  putchar(',');
  FIELD(SDL_GamepadAxisEvent, axis);
  putchar(',');
  FIELD(SDL_GamepadAxisEvent, padding1);
  putchar(',');
  FIELD(SDL_GamepadAxisEvent, padding2);
  putchar(',');
  FIELD(SDL_GamepadAxisEvent, padding3);
  putchar(',');
  FIELD(SDL_GamepadAxisEvent, value);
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
  FIELD(SDL_Event, gdevice);
  putchar(',');
  FIELD(SDL_Event, gbutton);
  putchar(',');
  FIELD(SDL_Event, gaxis);
  putchar(',');
  FIELD(SDL_Event, padding);
  puts("}},");

  TYPE(SDL_DisplayMode);
  FIELD(SDL_DisplayMode, displayID);
  putchar(',');
  FIELD(SDL_DisplayMode, format);
  putchar(',');
  FIELD(SDL_DisplayMode, w);
  putchar(',');
  FIELD(SDL_DisplayMode, h);
  putchar(',');
  FIELD(SDL_DisplayMode, pixel_density);
  putchar(',');
  FIELD(SDL_DisplayMode, refresh_rate);
  putchar(',');
  FIELD(SDL_DisplayMode, refresh_rate_numerator);
  putchar(',');
  FIELD(SDL_DisplayMode, refresh_rate_denominator);
  putchar(',');
  FIELD(SDL_DisplayMode, internal);
  puts("}},");

  printf("\"constants\":{");
  CONSTANT(SDL_INIT_AUDIO);
  putchar(',');
  CONSTANT(SDL_INIT_VIDEO);
  putchar(',');
  CONSTANT(SDL_INIT_JOYSTICK);
  putchar(',');
  CONSTANT(SDL_INIT_GAMEPAD);
  putchar(',');
  CONSTANT(SDL_INIT_EVENTS);
  putchar(',');
  CONSTANT(SDL_EVENT_QUIT);
  putchar(',');
  CONSTANT(SDL_EVENT_TERMINATING);
  putchar(',');
  CONSTANT(SDL_EVENT_LOW_MEMORY);
  putchar(',');
  CONSTANT(SDL_EVENT_WILL_ENTER_BACKGROUND);
  putchar(',');
  CONSTANT(SDL_EVENT_WINDOW_FIRST);
  putchar(',');
  CONSTANT(SDL_EVENT_WINDOW_LAST);
  putchar(',');
  CONSTANT(SDL_EVENT_GAMEPAD_AXIS_MOTION);
  putchar(',');
  CONSTANT(SDL_EVENT_GAMEPAD_BUTTON_DOWN);
  putchar(',');
  CONSTANT(SDL_EVENT_GAMEPAD_BUTTON_UP);
  putchar(',');
  CONSTANT(SDL_EVENT_GAMEPAD_ADDED);
  putchar(',');
  CONSTANT(SDL_EVENT_GAMEPAD_REMOVED);
  putchar(',');
  CONSTANT(SDL_EVENT_USER);
  putchar(',');
  CONSTANT(SDL_EVENT_LAST);
  puts("}");
  puts("}");

  return 0;
}
