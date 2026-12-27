/**
 * @file
 * @brief One file's bytes, mapped read-only, and copies out of them.
 *
 * hostposix.h maps with mmap and winposix.c with MapViewOfFile. What a mapping
 * holds and how it is read are the same on both. A file that is truncated
 * while it is mapped faults its readers, so only files that are replaced by a
 * rename, never rewritten in place, are mapped.
 */

#ifndef NUPP_CORE_MAPPING_H
#define NUPP_CORE_MAPPING_H

#include <errno.h>
#include <stdint.h>
#include <string.h>

/** A mapped file: no address when it is empty. */
struct nuppmapping {
  const unsigned char *address;
  uint64_t bytes;
};

#ifndef _WIN32

/** Maps a regular file's bytes read-only, or answers NULL and sets errno. */
struct nuppmapping *nupp_core_map_file (const char *path);

/** Unmaps a file and frees its mapping. */
int32_t nupp_core_unmap_file (struct nuppmapping *mapping);

/** A mapped file's length. */
int64_t nupp_core_mapped_bytes (const struct nuppmapping *mapping);

/** Copies bytes out of a mapped file (nuppmappingcopy). */
int64_t nupp_core_mapped_copy (const struct nuppmapping *mapping,
                               uint64_t offset, void *out, uint64_t room);
#endif

/**
 * Copies up to room bytes from offset on, answering how many: fewer than room
 * only at the file's end, or -EINVAL past it.
 */
static inline int64_t nuppmappingcopy (const struct nuppmapping *mapping,
                                       uint64_t offset, void *out,
                                       uint64_t room) {
  if (!mapping || offset > mapping->bytes) {
    return -EINVAL;
  }

  uint64_t left = mapping->bytes - offset;
  uint64_t count = room < left ? room : left;

  if (count) {
    memcpy(out, mapping->address + offset, (size_t)count);
  }

  return (int64_t)count;
}

#endif
