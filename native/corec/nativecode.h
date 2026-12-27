/**
 * @file
 * @brief The code an image carries, compiled ahead of time.
 *
 * nupp.core.native.section writes it and documents its layout. All its
 * functions are one piece, which holds no address: it finds its bytecode
 * through the frame, and the runtime through a table of addresses at its end.
 * So it is mapped once, wherever there is room, and nothing in it but that
 * table is written.
 */
#ifndef NUPP_NATIVE_CODE_H
#define NUPP_NATIVE_CODE_H

#include <stddef.h>
#include <stdint.h>

/**
 * @brief Checks a native code section against this runtime.
 *
 * @param section The section, whose bytes lie in the image.
 * @return The bytes of its code, or 0 when that is for another machine,
 * runtime or version, or calls what this runtime does not have.
 */
size_t nuppnativebytes (const void *section);

/**
 * @brief Copies a section's code to where it will run.
 *
 * @param section A section nuppnativebytes answered the bytes of.
 * @param code That many writable bytes, at a page's start.
 */
void nuppnativecopy (const void *section, void *code);

/**
 * @brief Says which code a section holds.
 *
 * @param section A section nuppnativebytes answered the bytes of.
 * @return The digest of its code and of where its functions are.
 */
uint64_t nuppnativeidentity (const void *section);

/**
 * @brief Readies a section's code that is in the program itself.
 *
 * @param section A section nuppnativebytes answered the bytes of.
 * @return The code, ready to run, or 0 when the program was not linked with
 * this section's (nativelinked.h).
 */
const void *nuppnativelinkedcode (const void *section);

/**
 * @brief Says whether code is the program's own.
 *
 * @param code What nuppnativelinkedcode answered, or pages of code.
 * @return Whether it is linked in, so that nobody unmaps it.
 */
int nuppnativeislinked (const void *code);

#endif
