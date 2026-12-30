/**
 * @file
 * @brief Checks the arena of native functions and how its overflow ends.
 *
 * Built and run by `scripts/core-bridge --test`. A loop that writes one frame
 * after another stands in for a native function that calls itself. What ends
 * the process does so in a forked child.
 */

/* fork and sigaltstack are not in ISO C. */
#define _GNU_SOURCE

#include "../../native/program/nativearena.h"

#include <assert.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

#define SMALL_ARENA ((size_t)1 << 20)
#define LARGE_WRITE ((size_t)64 << 20)
#define DEFAULT_ARENA ((size_t)256 << 20)

enum {
  FRAME_BYTES = 96,
  LARGE_FRAME_BYTES = 1000000,
  OUTPUT_BYTES = 256,
  EARLIER_STATUS = 21
};

struct ending {
  int status;
  char output[OUTPUT_BYTES];
};

/* Runs `body` in a child and notes its status and what it wrote to stderr. */
static struct ending endingof (void (*body)(void)) {
  struct ending ending = {0};
  int pipefd[2];
  assert(!pipe(pipefd));
  pid_t child = fork();
  assert(child >= 0);

  if (!child) {
    assert(dup2(pipefd[1], STDERR_FILENO) == STDERR_FILENO);
    close(pipefd[0]);
    close(pipefd[1]);
    body();
    _exit(0);
  }

  close(pipefd[1]);
  size_t used = 0;
  ssize_t got;

  while (used < OUTPUT_BYTES - 1 && (got = read(pipefd[0], ending.output + used,
                                                OUTPUT_BYTES - 1 - used)) > 0) {
    used += (size_t)got;
  }

  close(pipefd[0]);
  assert(waitpid(child, &ending.status, 0) == child);

  return ending;
}

static void endsinoverflow (void (*body)(void)) {
  struct ending ending = endingof(body);
  assert(WIFEXITED(ending.status));
  assert(WEXITSTATUS(ending.status) == ARENA_OVERFLOW_STATUS);
  assert(!strcmp(ending.output, "nupp: stack overflow\n"));
}

static void endsbysignal (void (*body)(void)) {
  struct ending ending = endingof(body);
  assert(WIFSIGNALED(ending.status));
  assert(WTERMSIG(ending.status) == SIGSEGV ||
         WTERMSIG(ending.status) == SIGBUS);
  assert(!strstr(ending.output, "stack overflow"));
}

static void endswith (void (*body)(void), int status) {
  struct ending ending = endingof(body);
  assert(WIFEXITED(ending.status) && WEXITSTATUS(ending.status) == status);
}

/* Calls that never return, each noting where it returns to in its frame. */
static void recurse (char *spill, size_t frame) {
  for (;;) {
    *(volatile uint64_t *)spill = (uint64_t)(uintptr_t)spill;
    spill += frame;
  }
}

static void opened (struct nativearena *arena, size_t bytes) {
  assert(nupparenaopen(arena, bytes) == 0);
  assert(arena->bytes >= bytes);
}

static void smallframes (void) {
  struct nativearena arena;
  opened(&arena, SMALL_ARENA);
  recurse(arena.base, FRAME_BYTES);
}

static void largeframes (void) {
  struct nativearena arena;
  opened(&arena, SMALL_ARENA);
  recurse(arena.base, LARGE_FRAME_BYTES);
}

static void defaultarena (void) {
  struct nativearena arena;
  opened(&arena, 0);
  recurse(arena.base, FRAME_BYTES);
}

/* The arena a call was made from overflows while a newer one is open. */
static void outerarena (void) {
  struct nativearena outer;
  struct nativearena inner;
  opened(&outer, SMALL_ARENA);
  opened(&inner, SMALL_ARENA);
  recurse(outer.base, FRAME_BYTES);
}

static void afterclose (void) {
  struct nativearena outer;
  struct nativearena inner;
  opened(&outer, SMALL_ARENA);
  opened(&inner, SMALL_ARENA);
  assert(nupparenaclose(&inner) == 0);
  recurse(outer.base, FRAME_BYTES);
}

static void *recursivethread (void *unused) {
  smallframes();

  return unused;
}

static void onthread (void) {
  struct nativearena arena;
  pthread_t thread;
  opened(&arena, SMALL_ARENA);
  assert(!pthread_create(&thread, NULL, recursivethread, NULL));
  pthread_join(thread, NULL);
}

/* A page that refuses access, away from any arena. */
static volatile char *forbidden (void) {
  void *page = mmap(NULL, (size_t)sysconf(_SC_PAGESIZE), PROT_NONE,
                    MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
  assert(page != MAP_FAILED);

  return page;
}

static void unrelatedfault (void) {
  struct nativearena arena;
  opened(&arena, SMALL_ARENA);
  *forbidden() = 1;
}

static void sentsignal (void) {
  struct nativearena arena;
  opened(&arena, SMALL_ARENA);
  raise(SIGSEGV);
}

static void handle (int number, void (*handler)(int, siginfo_t *, void *)) {
  struct sigaction action = {.sa_sigaction = handler, .sa_flags = SA_SIGINFO};
  assert(!sigaction(number, &action, NULL));
}

static void *watched;

/* Lets the write go on, as a tracker of written pages would. */
static void repair (int number, siginfo_t *info, void *context) {
  (void)number;
  (void)context;

  if (info->si_addr != watched ||
      mprotect(watched, (size_t)sysconf(_SC_PAGESIZE),
               PROT_READ | PROT_WRITE)) {
    _exit(1);
  }
}

/* An earlier handler that repairs a fault does so each time, and an overflow
 * after that is still seen. */
static void repairedfaults (void) {
  struct nativearena arena;
  handle(SIGSEGV, repair);
  handle(SIGBUS, repair);
  opened(&arena, SMALL_ARENA);

  for (char value = 1; value <= 2; ++value) {
    volatile char *page = forbidden();
    watched = (void *)page;
    *page = value;
    assert(*page == value);
  }

  recurse(arena.base, FRAME_BYTES);
}

static void leave (int number) {
  _exit(number == SIGSEGV || number == SIGBUS ? EARLIER_STATUS : 1);
}

/* A handler for one signal only, without its details. */
static void oneshothandler (void) {
  struct nativearena arena;
  struct sigaction action = {.sa_handler = leave,
                             .sa_flags = (int)SA_RESETHAND};
  assert(!sigaction(SIGSEGV, &action, NULL));
  assert(!sigaction(SIGBUS, &action, NULL));
  opened(&arena, SMALL_ARENA);
  *forbidden() = 1;
}

static void ignoredsignal (void) {
  struct nativearena arena;
  signal(SIGSEGV, SIG_IGN);
  opened(&arena, SMALL_ARENA);
  raise(SIGSEGV);
  recurse(arena.base, FRAME_BYTES);
}

/* Fills many MiB, reads them back and leaves the thread as it was. */
static void ordinaryuse (void) {
  struct nativearena arena;
  stack_t before;
  stack_t after;
  assert(!sigaltstack(NULL, &before));
  opened(&arena, 0);
  assert(arena.bytes == DEFAULT_ARENA);
  assert((uintptr_t)arena.base % (uintptr_t)sysconf(_SC_PAGESIZE) == 0);
  uint64_t *words = (uint64_t *)arena.base;

  for (size_t index = 0; index < LARGE_WRITE / sizeof(*words); ++index) {
    words[index] = index;
  }

  for (size_t index = 0; index < LARGE_WRITE / sizeof(*words); ++index) {
    assert(words[index] == index);
  }

  arena.base[arena.bytes - 1] = 1;
  assert(nupparenaclose(&arena) == 0);
  assert(!sigaltstack(NULL, &after));
  assert(before.ss_flags == after.ss_flags);
  assert((before.ss_flags & SS_DISABLE) || before.ss_sp == after.ss_sp);
}

static void sizes (void) {
  struct nativearena arena;
  assert(nupparenaopen(&arena, SIZE_MAX) != 0);

  /* More than any address space here holds. */
  assert(nupparenaopen(&arena, SIZE_MAX / 4) != 0);
  assert(!setenv("NUPP_NATIVE_ARENA_BYTES", "1", 1));
  opened(&arena, 0);
  assert(arena.bytes == (size_t)sysconf(_SC_PAGESIZE));
  assert(nupparenaclose(&arena) == 0);
  assert(!setenv("NUPP_NATIVE_ARENA_BYTES", "12k", 1));
  assert(nupparenaopen(&arena, 0) != 0);
  assert(!setenv("NUPP_NATIVE_ARENA_BYTES", "-1", 1));
  assert(nupparenaopen(&arena, 0) != 0);
  assert(!unsetenv("NUPP_NATIVE_ARENA_BYTES"));
}

int main (void) {
  assert(!unsetenv("NUPP_NATIVE_ARENA_BYTES"));

  /* The children come first, so each starts without the arena's handler. */
  endsinoverflow(smallframes);
  endsinoverflow(largeframes);
  endsinoverflow(defaultarena);
  endsinoverflow(outerarena);
  endsinoverflow(afterclose);
  endsinoverflow(onthread);
  endsbysignal(unrelatedfault);
  endsbysignal(sentsignal);
  endsinoverflow(repairedfaults);
  endswith(oneshothandler, EARLIER_STATUS);
  endsinoverflow(ignoredsignal);
  ordinaryuse();
  sizes();
  puts("arena contracts: ok");

  return 0;
}
