/**
 * @file
 * @brief Keeps the Linux runtime off glibc functions newer than its floor.
 *
 * glibc 2.38 gave fmod a second version, and a program linked there asks for
 * it and does not start on an older glibc. The link sends each call of fmod
 * here (-Wl,--wrap=fmod), and this one asks for the version every glibc has.
 * It is compiled without LTO, which .symver does not survive.
 *
 * ICU's C++ runtime is linked from the building host's archive, whose own
 * calls of arc4random and of C23's strtoul ask for the glibc it was built on.
 * They come here the same way.
 */

#include <stdint.h>
#include <stdlib.h>
#include <sys/random.h>

double nuppfloorfmod (double x, double y);

/* The linker chooses this name. */
/* NOLINTNEXTLINE(bugprone-reserved-identifier,cert-dcl37-c) */
double __wrap_fmod (double x, double y);

#ifdef __aarch64__
__asm__(".symver nuppfloorfmod, fmod@GLIBC_2.17");
#else
__asm__(".symver nuppfloorfmod, fmod@GLIBC_2.2.5");
#endif

/* NOLINTNEXTLINE(bugprone-reserved-identifier,cert-dcl37-c) */
double __wrap_fmod (double x, double y) {
  return nuppfloorfmod(x, y);
}

/* The linker chooses these names, the C++ runtime calls the functions, and
 * its strtoul never reads the 0b prefix the C23 version adds. */

/* NOLINTBEGIN(bugprone-reserved-identifier,cert-dcl37-c) */
uint32_t __wrap_arc4random (void);
unsigned long __wrap___isoc23_strtoul (const char *text, char **end, int base);

uint32_t __wrap_arc4random (void) {
  uint32_t word;

  if (getrandom(&word, sizeof(word), 0) != (ssize_t)sizeof(word)) {
    abort();
  }

  return word;
}

unsigned long __wrap___isoc23_strtoul (const char *text, char **end, int base) {
  return strtoul(text, end, base);
}

/* NOLINTEND(bugprone-reserved-identifier,cert-dcl37-c) */
