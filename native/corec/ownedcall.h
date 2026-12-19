/**
 * @file
 * @brief Entry points into the linked ARM64 runtime.
 */
#ifndef NUPP_OWNED_CALL_H
#define NUPP_OWNED_CALL_H

#include "nuppcore.h"

/** The platform imports and aligned helper arena, borrowed for one call. */
struct runtimecall {
  const uint64_t *imports;
  void *spill;
};

extern const nupp_handler nupp_arm_dispatch[256];

uint64_t nupp_arm_call_guestcatalog_validate (const struct runtimecall *call,
                                              void *data, uint64_t bytes);
uint64_t nupp_arm_call_guestentry_storageBytes (const struct runtimecall *call,
                                                uint64_t owners,
                                                uint64_t capacity);
uint64_t nupp_arm_call_guestentry_start (const struct runtimecall *call,
                                         void *binding, uint64_t ordinal);
uint64_t nupp_arm_call_guestentry_complete (const struct runtimecall *call,
                                            void *ctx, void *root,
                                            uint64_t serial);
void nupp_arm_call_guestops_allocationSite (const struct runtimecall *call,
                                            void *ctx, void *frame, void *pc);
uint64_t nupp_arm_call_guestscope_prepareOwned (const struct runtimecall *call,
                                                void *base, uint64_t bytes);
uint64_t nupp_arm_call_guestscope_open (const struct runtimecall *call,
                                        void *services, uint64_t storage,
                                        uint64_t stride, uint64_t slots,
                                        uint64_t poolbytes, uint64_t world,
                                        uint64_t stress, void *scope);
void nupp_arm_call_guestscope_close (const struct runtimecall *call,
                                     void *services, void *scope);
uint64_t nupp_arm_call_guestscope_finish (const struct runtimecall *call,
                                          void *services);
uint64_t nupp_arm_call_guestuncaught_recover (const struct runtimecall *call,
                                              void *ctx, void *scope);
void nupp_arm_run (const struct runtimecall *call, nupp_handler handler,
                   void *pc, void *regs, void *ints, void *floats, void *ctx,
                   void *frame);
NUPP_HANDLER uint64_t nupp_arm_trace (void *pc, void *regs, void *ints,
                                      void *floats, void *ctx, void *frame);

#endif
