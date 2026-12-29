/**
 * @file
 * @brief The way between C and the runtime Nupp's own backends built.
 *
 * Those functions keep registers by a convention of their own: they spill in an
 * arena a register points at, and reach the bridge's imports through another.
 * ownedcall.S crosses to it, and OWNED_CALL gives C a function of the runtime
 * under the name and signature it has when the runtime is emitted as C.
 */
#ifndef NUPP_OWNED_CALL_H
#define NUPP_OWNED_CALL_H

#include <stdbool.h>
#include <stdint.h>

#include "runtime-layout.h"

/** What a crossing may add to the arena the runtime's functions spill in. */
enum { OWNED_CROSSING_BYTES = 256 };

/** What the runtime's functions run on: ownedcall.S names both fields. */
struct runtimecall {
  const uint64_t *imports; /**< The bridge's import table. */
  void *spill; /**< Free arena, aligned to 16 bytes. */
};

/**
 * @brief A handler's arguments, as a handler written in C takes and leaves
 * them.
 *
 * nuppownedsite0 to nuppownedsite6 fill it and go on at `handler` with what it
 * holds afterwards, or return `result` when `handler` is null. ownedcall.S
 * names the fields' offsets.
 */
struct handlerstate {
  void *pc;
  void *regs;
  void *ints;
  void *floats;
  void *ctx;
  void *frame;
  const void *handler;
  uint64_t result;
  struct runtimecall call; /**< What the handler was running on. */
};

/** What this thread's calls to the runtime run on. */
extern _Thread_local struct runtimecall nuppownedcurrent;

/** The interpreter's handler of each opcode, by the runtime's convention. */
extern const void *const nupp_owned_dispatch[];

/** The handler that notes the instruction, then does it. */
extern const char nuppownedtrace[];

/** The handlers of the sites that go into compiled code or stop
 * (releasesites.c), each by the number compiledcode.nupp gives it, and last the
 * one that stops the interpreter after an instruction. */
extern const char nuppownedsite0[];
extern const char nuppownedsite1[];
extern const char nuppownedsite2[];
extern const char nuppownedsite3[];
extern const char nuppownedsite4[];
extern const char nuppownedsite5[];
extern const char nuppownedsite6[];

/**
 * @brief Calls a function of the runtime.
 *
 * @param call What it runs on, read before it starts.
 * @param function The function, by its symbol.
 * @param arguments Eight words, all of which are read.
 * @return Its first result. A function without one leaves a word with no
 * meaning.
 */
uint64_t nuppownedcall (const struct runtimecall *call, const void *function,
                        const uint64_t *arguments);

/** Does what the handler of `site` does, for ownedcall.S. */
void nuppownedsite (struct handlerstate *state, uint64_t site);

#define OWNED_PICK(a, b, c, d, e, f, g, h, count, ...) count
#define OWNED_COUNT(...) OWNED_PICK(__VA_ARGS__, 8, 7, 6, 5, 4, 3, 2, 1, 0)

#define OWNED_WORD(value) (uint64_t)(value)
#define OWNED_WORDS1(a) OWNED_WORD(a)
#define OWNED_WORDS2(a, ...) OWNED_WORD(a), OWNED_WORDS1(__VA_ARGS__)
#define OWNED_WORDS3(a, ...) OWNED_WORD(a), OWNED_WORDS2(__VA_ARGS__)
#define OWNED_WORDS4(a, ...) OWNED_WORD(a), OWNED_WORDS3(__VA_ARGS__)
#define OWNED_WORDS5(a, ...) OWNED_WORD(a), OWNED_WORDS4(__VA_ARGS__)
#define OWNED_WORDS6(a, ...) OWNED_WORD(a), OWNED_WORDS5(__VA_ARGS__)
#define OWNED_WORDS7(a, ...) OWNED_WORD(a), OWNED_WORDS6(__VA_ARGS__)
#define OWNED_WORDS8(a, ...) OWNED_WORD(a), OWNED_WORDS7(__VA_ARGS__)
#define OWNED_JOIN(prefix, count) prefix##count
#define OWNED_NAMED(prefix, count) OWNED_JOIN(prefix, count)
#define OWNED_WORDS(...)                                                       \
  OWNED_NAMED(OWNED_WORDS, OWNED_COUNT(__VA_ARGS__))(__VA_ARGS__)

/** The eight words nuppownedcall reads, from up to that many arguments. */
#define OWNED_ARGUMENTS(...) ((const uint64_t[8]){OWNED_WORDS(__VA_ARGS__)})

/**
 * @brief Defines `name`, one of the runtime's functions, for C to call.
 *
 * `parameters` and `arguments` are in parentheses, and hold what the runtime
 * says the function takes: the service scope comes last for a function that
 * can fail.
 */
#define OWNED_CALL(result, name, parameters, arguments)                        \
  extern const char nupp_owned_##name[];                                       \
  _Static_assert(OWNED_COUNT arguments == PARAMETERS_##name, #name);           \
  result name parameters {                                                     \
    return (result)nuppownedcall(&nuppownedcurrent, nupp_owned_##name,         \
                                 OWNED_ARGUMENTS arguments);                   \
  }

#endif
