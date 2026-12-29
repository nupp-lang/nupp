/**
 * @file
 * @brief What C reads of the runtime Nupp's own backends built, in place of the
 * headers the runtime has when it is emitted as C.
 */
#ifndef NUPP_OWNED_RUNTIME_H
#define NUPP_OWNED_RUNTIME_H

#include "nuppcore.h"
#include "ownedcall.h"

/** A call's services: only what tells a failure. */
typedef struct servicescope_ServiceScope {
  uint8_t before[FIELD_servicescope_ServiceScope_error];
  uint64_t error;
} servicescope_ServiceScope;

/* The runtime's functions the C beside it calls, but for those compiled code
 * calls too (releasecalls.c): each one's result, name, parameters and
 * arguments. */
#define OWNED_CALLS(CALL)                                                      \
  CALL(uint64_t, guestcatalog_validate, (void *descriptor, uint64_t bytes),    \
       (descriptor, bytes))                                                    \
  CALL(uint64_t, guestentry_storageBytes, (uint64_t owners, uint64_t bound),   \
       (owners, bound))                                                        \
  CALL(uint64_t, guestentry_start, (void *binding, uint64_t ordinal),          \
       (binding, ordinal))                                                     \
  CALL(uint64_t, guestentry_complete,                                          \
       (void *ctx, void *root, uint64_t serial), (ctx, root, serial))          \
  CALL(uint64_t, guestscope_prepareOwned, (void *at, uint64_t bytes),          \
       (at, bytes))                                                            \
  CALL(uint64_t, guestscope_open,                                              \
       (void *services, uint64_t base, uint64_t storage, uint64_t pools,       \
        uint64_t pool, uint64_t world, uint64_t stress, void *scope),          \
       (services, base, storage, pools, pool, world, stress, scope))           \
  CALL(uint64_t, guestscope_close, (void *services, void *scope),              \
       (services, scope))                                                      \
  CALL(uint64_t, guestscope_finish, (void *services), (services))              \
  CALL(uint64_t, guestuncaught_recover, (void *ctx, void *scope),              \
       (ctx, scope))                                                           \
  CALL(uint64_t, guestops_allocationSite, (void *ctx, void *frame, void *pc),  \
       (ctx, frame, pc))                                                       \
  CALL(uint64_t, releasecode_enter, (void *ctx, void *frame, void *pc),        \
       (ctx, frame, pc))                                                       \
  CALL(uint64_t, releasecode_backEdge, (void *ctx, void *frame, void *pc),     \
       (ctx, frame, pc))                                                       \
  CALL(uint64_t, releasecode_typedCall,                                        \
       (void *ctx, void *frame, void *pc, void *scope),                        \
       (ctx, frame, pc, scope))                                                \
  CALL(uint64_t, releasecode_resume,                                           \
       (void *ctx, void *frame, void *pc, void *scope),                        \
       (ctx, frame, pc, scope))                                                \
  CALL(uint64_t, breakpoints_stop,                                             \
       (void *ctx, void *frame, void *pc, void *scope),                        \
       (ctx, frame, pc, scope))                                                \
  CALL(bool, releasecode_runs, (void *ctx, void *frame), (ctx, frame))         \
  CALL(void, breakpoints_stored, (void *frame, void *pc), (frame, pc))         \
  CALL(uint64_t, breakpoints_site, (void *ctx, uint64_t opcode), (ctx, opcode))

#define OWNED_DECLARE(result, name, parameters, arguments)                     \
  result name parameters;

OWNED_CALLS(OWNED_DECLARE)

uint64_t frameaccess_active (void *state);
uint64_t frameaccess_floats (void *state, void *frame);
uint64_t frameaccess_integers (void *state, void *frame);
uint64_t frameaccess_pc (void *state, void *frame);
uint64_t frameaccess_values (void *state, void *frame);

#endif
