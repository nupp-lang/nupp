/**
 * @file
 * @brief Keeps the Linux runtime off glibc functions newer than its floor.
 *
 * glibc 2.38 gave fmod a second version, and a program linked there asks for
 * it and does not start on an older glibc. The link sends each call of fmod
 * here (-Wl,--wrap=fmod), and this one asks for the version every glibc has.
 * It is compiled without LTO, which .symver does not survive.
 */

double nuppfloorfmod (double x, double y);

/* The linker chooses this name. */
/* NOLINTNEXTLINE(bugprone-reserved-identifier) */
double __wrap_fmod (double x, double y);

#ifdef __aarch64__
__asm__(".symver nuppfloorfmod, fmod@GLIBC_2.17");
#else
__asm__(".symver nuppfloorfmod, fmod@GLIBC_2.2.5");
#endif

/* NOLINTNEXTLINE(bugprone-reserved-identifier) */
double __wrap_fmod (double x, double y) {
  return nuppfloorfmod(x, y);
}
