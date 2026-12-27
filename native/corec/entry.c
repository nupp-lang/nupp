/**
 * @file
 * @brief Runs a catalog bundle with the linked runtime.
 */
#include "ownedcall.h"
#include "../corebridge/entrypacket.h"

#ifdef NUPP_CORE_OWNED_RUNTIME

#include "runtime-layout.h"

#define SIZE(type) SIZE_##type
#define FIELD(type, field) FIELD_##type##_##field
#define CALL(name, ...) nupp_arm_call_##name(owned, __VA_ARGS__)
#define RUNTIME_DISPATCH nupp_arm_dispatch
#define TRACE_OPERATION nupp_arm_trace

#else

#include "context.h"
#include "frames.h"
#include "guestcatalog.h"
#include "guestentry.h"
#include "guestops.h"
#include "guestscope.h"
#include "guestuncaught.h"
#include "instances.h"
#include "nuppedges.h"
#include "stitching.h"

extern const nupp_handler nupp_dispatch[256];

_Thread_local const uint64_t *nupp_os_imports;

#define SIZE(type) sizeof(type)
#define FIELD(type, field) offsetof(type, field)
#define CALL(name, ...) name(__VA_ARGS__)
#define RUNTIME_DISPATCH nupp_dispatch
#define TRACE_OPERATION traceoperation

#endif

#define READ(type, base, field) native_load64((base), FIELD(type, field))
#define STORE(type, base, field, value)                                        \
  native_store64((base), FIELD(type, field), (value))

/* The scratch the shim lays out, and the services' share of it. */
#define SCRATCH_BYTES 1048576
#define SERVICES_BYTES 12288

/* The dispatch table: one handler address per opcode. */
#define DISPATCH_ENTRIES 256
#define DISPATCH_ENTRY_BYTES ((uint64_t)sizeof(void *))
#define DISPATCH_BYTES (DISPATCH_ENTRIES * DISPATCH_ENTRY_BYTES)

/* A mapped frame pool's first chunk, at most (guestshim FIRST_POOL). */
#define FIRST_POOL 262144

/* The descriptor version from which only the entry module runs at first and
   storage and the frame pool are mapped as the services open. */
#define LAZY_VERSION 8

static uint64_t align16 (uint64_t value) {
  return (value + 15) & ~(uint64_t)15;
}

static void *at (uint64_t scratch, uint64_t offset) {
  return (void *)(uintptr_t)(scratch + offset);
}

/* The largest frame any of the bundle's functions takes. */
static uint64_t maximumFrame (const void *descriptor) {
  const uint8_t *data = (const uint8_t *)descriptor;
  const uint8_t *record =
      data + READ(guestcatalog_Descriptor, descriptor, records);
  uint64_t count = READ(guestcatalog_Descriptor, descriptor, ownerCount);
  uint64_t frame = align16(SIZE(frames_Frame));
  uint64_t largest = 0;

  for (uint64_t index = 0; index < count; ++index) {
    uint64_t bytes =
        align16(frame + READ(guestcatalog_Function, record, valueCount) * 8);

    if (bytes > largest) {
      largest = bytes;
    }

    record += SIZE(guestcatalog_Function);
  }

  return largest;
}

#ifndef NUPP_CORE_OWNED_RUNTIME

/* Only a tracing guest dispatches through this handler. */
static NUPP_HANDLER uint64_t traceoperation (void *pc, void *regs, void *ints,
                                             void *floats, void *ctx,
                                             void *frame) {
  guestops_allocationSite(ctx, frame, pc);
  NUPP_MUSTTAIL return nupp_dispatch[*(const uint8_t *)pc](pc, regs, ints,
                                                           floats, ctx, frame);
}

#endif

/* Runs the handlers of `frame` from `pc` until one returns. */
static void run (const struct runtimecall *owned, void *ctx, void *frame,
                 uint64_t pc, bool tracing) {
  void *code = (void *)(uintptr_t)pc;
  const nupp_handler *table =
      (const nupp_handler *)native_loadPointer(ctx, CONTEXT_DISPATCH_TABLE);
  nupp_handler handler = table[*(const uint8_t *)code];
  void *values = (void *)(uintptr_t)READ(frames_Frame, frame, values);
  void *integers = (void *)(uintptr_t)READ(frames_Frame, frame, integers);
  void *floats = (void *)(uintptr_t)READ(frames_Frame, frame, floats);

#ifdef NUPP_CORE_OWNED_RUNTIME

  nupp_arm_run(owned, handler, code, values, integers, floats, ctx, frame);

#else

  (void)owned;
  handler(code, values, integers, floats, ctx, frame);

#endif

  if (tracing) {
    CALL(guestops_allocationSite, ctx, NULL, NULL);
  }
}

uint64_t nupp_catalog_entry (const uint64_t *packet, uint64_t *output) {
  const uint64_t *limits = (const uint64_t *)(uintptr_t)packet[PACKET_INPUT];
  uint64_t limitCount = packet[PACKET_INPUT_WORDS];

  if (packet[PACKET_VERSION] != PACKET_FORMAT || !packet[PACKET_CATALOG] ||
      packet[PACKET_SCRATCH_BYTES] < SCRATCH_BYTES ||
      packet[PACKET_OUTPUT_WORDS] < 1 ||
      packet[PACKET_IMPORT_COUNT] < OS_IMPORT_COUNT ||
      packet[PACKET_CODE_BYTES] != sizeof(uint64_t) ||
      packet[PACKET_DATA_BYTES] < SIZE(guestcatalog_Descriptor) ||
      limitCount > 3) {
    return 1;
  }

  /* The shim's layout (guestshim.build), for one lazily loaded module. */
  uint64_t scratch = packet[PACKET_SCRATCH];
  uint64_t worldAt = align16(CONTEXT_SIZE);
  uint64_t bindingAt = align16(worldAt + SIZE(instances_World));
  uint64_t dispatchAt = align16(bindingAt + SIZE(guestentry_Binding));
  uint64_t servicesAt = align16(dispatchAt + DISPATCH_BYTES);
  uint64_t helperAt = align16(servicesAt + SERVICES_BYTES);
  const uint64_t *imports = (const uint64_t *)(uintptr_t)packet[PACKET_IMPORTS];
  const struct runtimecall *owned = NULL;

#ifdef NUPP_CORE_OWNED_RUNTIME

  if (helperAt > SCRATCH_BYTES ||
      NUPP_RUNTIME_OWNED_SPILL_BYTES > SCRATCH_BYTES - helperAt) {
    return 1;
  }

  struct runtimecall call = {imports, at(scratch, helperAt)};
  owned = &call;

#endif

  void *descriptor = (void *)(uintptr_t)packet[PACKET_DATA];

  if (READ(guestcatalog_Descriptor, descriptor, version) < LAZY_VERSION ||
      !CALL(guestcatalog_validate, descriptor, packet[PACKET_DATA_BYTES])) {
    return 1;
  }

  uint64_t moduleCount = READ(guestcatalog_Descriptor, descriptor, moduleCount);
  uint64_t ordinal = moduleCount - 1;

  if (packet[PACKET_WORKER]) {
    uint64_t worker = native_load64((void *)(uintptr_t)packet[PACKET_CODE], 0);

    if (worker > moduleCount) {
      return 1;
    }

    /* A raw worker reenters the application when there is no worker module. */
    if (worker != 0) {
      ordinal = worker - 1;
    }
  }

  uint64_t largest = maximumFrame(descriptor);
  uint64_t poolBytes =
      READ(guestcatalog_Descriptor, descriptor, frameDepth) * largest;
  uint64_t firstPool = largest > FIRST_POOL ? largest : FIRST_POOL;

  if (poolBytes < firstPool) {
    firstPool = poolBytes;
  }

  uint64_t capacity = READ(guestcatalog_Descriptor, descriptor, instanceBound);
  uint64_t storageBytes =
      CALL(guestentry_storageBytes,
           READ(guestcatalog_Descriptor, descriptor, ownerCount),
           capacity == 0 ? 1 : capacity);

  void *services = (void *)(uintptr_t)CALL(
      guestscope_prepareOwned, at(scratch, servicesAt), SERVICES_BYTES);

  if (services == NULL) {
    return 1;
  }

#ifndef NUPP_CORE_OWNED_RUNTIME

  const uint64_t *previous = nupp_os_imports;
  nupp_os_imports = imports;

#endif

  uint64_t result = 1;
  uint64_t value = 0;
  uint64_t stress = limitCount >= 3 ? limits[2] : 0;

  if (CALL(guestscope_open, services, 0, storageBytes, 1, firstPool,
           scratch + worldAt, stress, services) != 1) {
    goto close;
  }

  void *ctx = at(scratch, 0);

  for (int64_t offset = 0; offset < CONTEXT_SIZE; offset += 8) {
    if (native_load64(ctx, offset) != 0) {
      goto close;
    }
  }

  void *table = at(scratch, dispatchAt);
  native_storePointer(ctx, CONTEXT_DISPATCH_TABLE, table);
  native_store64(ctx, CONTEXT_CANCELLED, limitCount >= 2 ? limits[1] : 0);
  native_store64(ctx, CONTEXT_STATUS, 0);
  native_store64(ctx, CONTEXT_ERROR_PC, 0);
  native_store64(ctx, CONTEXT_REMAINING,
                 limitCount != 0 ? limits[0] : CONTEXT_UNLIMITED);

  void *binding = at(scratch, bindingAt);
  STORE(guestentry_Binding, binding, data, packet[PACKET_DATA]);
  STORE(guestentry_Binding, binding, dataBytes, packet[PACKET_DATA_BYTES]);
  STORE(guestentry_Binding, binding, code, packet[PACKET_CODE]);
  STORE(guestentry_Binding, binding, codeBytes, packet[PACKET_CODE_BYTES]);
  STORE(guestentry_Binding, binding, context, (uint64_t)(uintptr_t)ctx);
  STORE(guestentry_Binding, binding, contextBytes, CONTEXT_SIZE);
  STORE(guestentry_Binding, binding, world, scratch + worldAt);
  STORE(guestentry_Binding, binding, worldBytes, SIZE(instances_World));
  STORE(guestentry_Binding, binding, storage,
        READ(guestscope_Services, services, storage));
  STORE(guestentry_Binding, binding, storageBytes, storageBytes);
  STORE(guestentry_Binding, binding, pool,
        READ(guestscope_Services, services, pool));
  STORE(guestentry_Binding, binding, poolBytes,
        READ(guestscope_Services, services, poolbytes));
  STORE(guestentry_Binding, binding, helper, scratch + helperAt);
  STORE(guestentry_Binding, binding, helperBytes, SCRATCH_BYTES - helperAt);

  void *root = (void *)(uintptr_t)CALL(guestentry_start, binding, ordinal);

  if (root == NULL) {
    goto close;
  }

  native_storePointer(ctx, CONTEXT_SERVICE_SCOPE, services);
  uint64_t serial = native_load64(ctx, CONTEXT_ROOT_SERIAL);

  bool tracing = READ(guestscope_Services, services, allocationSites) != 0;

#ifdef NUPP_CORE_OWNED_RUNTIME

  if (tracing) {
    void *original = (void *)(uintptr_t)READ(guestscope_Services, services,
                                             allocationDispatch);
    __builtin_memcpy(original, RUNTIME_DISPATCH, DISPATCH_BYTES);
  }

#endif

  for (uint64_t index = 0; index < DISPATCH_ENTRIES; ++index) {
    nupp_handler handler = tracing ? TRACE_OPERATION : RUNTIME_DISPATCH[index];
    native_storePointer(table, (int64_t)(index * DISPATCH_ENTRY_BYTES),
                        (void *)handler);
  }

#ifndef NUPP_CORE_OWNED_RUNTIME

  if (!tracing) {
    (void)stitching_attach(ctx, services);
  }

#endif

  uint64_t code = READ(frames_Frame, root, code);
  native_store64(ctx, CONTEXT_CODE_START, code);
  run(owned, ctx, root, code, tracing);

  for (;;) {
    uint64_t resume = CALL(guestuncaught_recover, ctx, services);

    if (resume == 0) {
      break;
    }

    void *state = native_loadPointer(ctx, CONTEXT_STATE);
    void *active = (void *)(uintptr_t)READ(frames_State, state, active);
    run(owned, ctx, active, resume, tracing);
  }

  uint64_t status = native_load64(ctx, CONTEXT_STATUS);
  uint64_t completed = CALL(guestentry_complete, ctx, root, serial);

  if (status != 0) {
    result = status;
  }
  else if (completed == 1) {
    void *control = native_loadPointer(ctx, CONTEXT_ROOT_CONTROL);
    value = READ(frames_RootControl, control, value);
    result = 0;
  }

close:
  CALL(guestscope_close, services, services);
  uint64_t problem = CALL(guestscope_finish, services);

#ifndef NUPP_CORE_OWNED_RUNTIME

  nupp_os_imports = previous;

#endif

  if (problem != 0 && result <= 1) {
    result = 256 + problem;
  }

  if (result == 0) {
    output[0] = value;
  }

  return result;
}
