/**
 * @file
 * @brief The contract of a read-only file mapping, on each host.
 */

#ifndef NUPP_CORE_MAPPING_CONTRACT_H
#define NUPP_CORE_MAPPING_CONTRACT_H

#include <assert.h>
#include <stdio.h>
#include <string.h>

#ifdef _WIN32
#include "../../native/corebridge/winposix.h"
#define nupp_core_map_file nuppwinmapfile
#define nupp_core_unmap_file nuppwinunmapfile
#define nupp_core_mapped_bytes nuppwinmappedbytes
#define nupp_core_mapped_copy nuppwinmappedcopy
#define contractrename nuppwinrename
#else
#include "../../native/corebridge/mapping.h"
#define contractrename rename
#endif

static void writemapped (const char *path, const char *bytes, size_t count) {
  FILE *file = fopen(path, "wb");

  assert(file && fwrite(bytes, 1, count, file) == count && !fclose(file));
}

/** Maps, reads and replaces path, whose name and path.new are the test's. */
static void mappingcontract (const char *path, const char *beside,
                             const char *directory) {
  enum { SIZE = 70000 };

  static char written[SIZE], read[SIZE];

  for (size_t i = 0; i < SIZE; i++) {
    written[i] = (char)(i % 251);
  }

  writemapped(path, written, SIZE);

  struct nuppmapping *mapping = nupp_core_map_file(path);

  assert(mapping && nupp_core_mapped_bytes(mapping) == SIZE);
  assert(nupp_core_mapped_copy(mapping, 0, read, SIZE) == SIZE);
  assert(!memcmp(read, written, SIZE));
  assert(nupp_core_mapped_copy(mapping, 65530, read, 12) == 12);
  assert(!memcmp(read, written + 65530, 12));
  assert(nupp_core_mapped_copy(mapping, SIZE - 3, read, 12) == 3);
  assert(nupp_core_mapped_copy(mapping, SIZE, read, 12) == 0);
  assert(nupp_core_mapped_copy(mapping, SIZE + 1, read, 1) == -EINVAL);
  assert(nupp_core_mapped_copy(mapping, UINT64_MAX, read, 1) == -EINVAL);

  /* A cache is replaced under its readers, which keep what they mapped. */
  writemapped(beside, "new", 3);
#ifndef _WIN32
  assert(!contractrename(beside, path));
  assert(nupp_core_mapped_copy(mapping, 0, read, SIZE) == SIZE);
  assert(!memcmp(read, written, SIZE));
  assert(!nupp_core_unmap_file(mapping));
#else
  assert(!nupp_core_unmap_file(mapping));
  assert(!contractrename(beside, path));
#endif
  mapping = nupp_core_map_file(path);
  assert(mapping && nupp_core_mapped_bytes(mapping) == 3);
  assert(nupp_core_mapped_copy(mapping, 0, read, SIZE) == 3);
  assert(!memcmp(read, "new", 3) && !nupp_core_unmap_file(mapping));

  writemapped(path, "", 0);
  mapping = nupp_core_map_file(path);
  assert(mapping && nupp_core_mapped_bytes(mapping) == 0);
  assert(nupp_core_mapped_copy(mapping, 0, read, 1) == 0);
  assert(!nupp_core_unmap_file(mapping));

  assert(!remove(path));
  errno = 0;
  assert(!nupp_core_map_file(path) && errno == ENOENT);
  assert(!nupp_core_map_file(directory));
  assert(!nupp_core_unmap_file(NULL));
  assert(nupp_core_mapped_bytes(NULL) == -EINVAL);
  assert(nupp_core_mapped_copy(NULL, 0, read, 1) == -EINVAL);
}

#endif
