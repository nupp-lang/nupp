/**
 * @file
 * @brief The pinned C form of a native window's surface source.
 *
 * `io.window` registers one surface source per runtime. This struct is the form
 * in which a source is lent to a foreign renderer, and the reserved shape for a
 * native embedder that registers a window it owns. A renderer builds its
 * graphics surface from the handle fields of the matching platform and releases
 * it before the lease on the source ends.
 */

#ifndef NUPPSURFACESOURCE_H
#define NUPPSURFACESOURCE_H

#include <stdint.h>

#define NUPPSURFACESOURCEVERSION 1

/* The platform tag. Each names the handle fields the source fills. */
#define NUPPSURFACEMETAL 1   /* handle0: CAMetalLayer, handle1: the view */
#define NUPPSURFACEWIN32 2   /* handle0: instance, handle1: HWND */
#define NUPPSURFACEXLIB 3    /* handle0: Display, window: the window number */
#define NUPPSURFACEWAYLAND 4 /* handle0: wl_display, handle1: wl_surface */

typedef struct NativeSurfaceSourceV1 {
  uint32_t version;
  uint32_t platform;
  void *handle0;
  void *handle1;
  uint64_t window;
  void *userdata;
  /* Non-throwing: take and give back one hold on userdata. */
  void (*retain) (void *userdata);
  void (*release) (void *userdata);
  const char *label;
} NativeSurfaceSourceV1;

#endif
