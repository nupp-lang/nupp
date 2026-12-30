/**
 * @file
 * @brief Maps the arenas of native functions and reports their overflow.
 *
 * An arena is followed by its guard, and on POSIX by the stack its thread's
 * fault handler runs on:
 *
 *     base ... base + bytes | GUARD_BYTES, no access | SIGNAL_STACK_BYTES
 */

/* MAP_ANONYMOUS and sigaltstack are not in ISO C. */
#define _GNU_SOURCE

#if defined(_WIN32) && !defined(_CRT_SECURE_NO_WARNINGS)

/* Windows' C library calls getenv deprecated. */
#define _CRT_SECURE_NO_WARNINGS

#endif

#include "nativearena.h"

#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>

#ifdef _WIN32

#include <windows.h>

#else

#include <pthread.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/ucontext.h>
#include <unistd.h>

#endif

/* Address space, not memory: the host backs only the pages written. */
#define DEFAULT_BYTES ((size_t)256 << 20)

/* No less than the largest frame a function can have, since a function may
 * first write anywhere in its frame, and a write past the guard is not seen.
 * It is a multiple of every page size. */
#define GUARD_BYTES ((size_t)1 << 20)

static const char message[] = "nupp: stack overflow\n";

enum { MESSAGE_BYTES = sizeof(message) - 1, NUMBERBASE = 10 };

/* Whether `address` is in the guard of `arena` or of one it was opened in. */
static bool overflowed (const struct nativearena *arena, uintptr_t address) {
  for (; arena; arena = arena->outer) {
    uintptr_t guard = (uintptr_t)arena->base + arena->bytes;

    if (address >= guard && address - guard < GUARD_BYTES) {
      return true;
    }
  }

  return false;
}

/* The size to map for a request of `bytes`, or zero when there is none. */
static size_t arenabytes (size_t bytes, size_t page) {
  if (bytes == 0) {
    const char *text = getenv("NUPP_NATIVE_ARENA_BYTES");
    bytes = DEFAULT_BYTES;

    if (text && *text) {
      char *end;
      errno = 0;
      unsigned long long asked = strtoull(text, &end, NUMBERBASE);

      if (*text < '0' || *text > '9' || *end || errno || asked > SIZE_MAX) {
        return 0;
      }

      bytes = (size_t)asked;
    }
  }

  /* Half the address space leaves room for what follows the arena. */
  if (bytes > SIZE_MAX / 2) {
    return 0;
  }

  return (bytes + page - 1) / page * page;
}

#ifdef _WIN32

static _Thread_local struct nativearena *current;
static INIT_ONCE installed = INIT_ONCE_STATIC_INIT;

/* Runs before any frame is unwound, so native code needs no unwind data. */
static LONG CALLBACK onfault (EXCEPTION_POINTERS *fault) {
  const EXCEPTION_RECORD *record = fault->ExceptionRecord;

  /* The second parameter of an access violation is the address. */
  if (record->ExceptionCode != EXCEPTION_ACCESS_VIOLATION ||
      record->NumberParameters < 2 ||
      !overflowed(current, record->ExceptionInformation[1])) {
    return EXCEPTION_CONTINUE_SEARCH;
  }

  DWORD written;
  WriteFile(GetStdHandle(STD_ERROR_HANDLE), message, MESSAGE_BYTES, &written,
            NULL);

  /* ExitProcess would run code of libraries, and this may hold their locks. */
  TerminateProcess(GetCurrentProcess(), ARENA_OVERFLOW_STATUS);

  return EXCEPTION_CONTINUE_SEARCH;
}

static BOOL CALLBACK install (INIT_ONCE *once, void *parameter, void **made) {
  (void)once;
  (void)parameter;
  (void)made;

  return AddVectoredExceptionHandler(1, onfault) != NULL;
}

int nupparenaopen (struct nativearena *arena, size_t bytes) {
  SYSTEM_INFO system;
  GetSystemInfo(&system);
  bytes = arenabytes(bytes, system.dwPageSize);

  if (bytes == 0) {
    return ERROR_INVALID_PARAMETER;
  }

  if (!InitOnceExecuteOnce(&installed, install, NULL, NULL)) {
    return (int)GetLastError();
  }

  char *base =
      VirtualAlloc(NULL, bytes + GUARD_BYTES, MEM_RESERVE, PAGE_NOACCESS);

  if (!base) {
    return (int)GetLastError();
  }

  /* All of it is committed here, which counts against the system's commit
   * limit and still takes memory only as pages are written. Committing from
   * the fault handler would not do: a system call given an address in a page
   * that is not committed yet fails instead of raising the exception. */
  if (!VirtualAlloc(base, bytes, MEM_COMMIT, PAGE_READWRITE)) {
    int failure = (int)GetLastError();
    VirtualFree(base, 0, MEM_RELEASE);

    return failure;
  }

  *arena = (struct nativearena){.base = base, .bytes = bytes, .outer = current};
  current = arena;

  return 0;
}

int nupparenaclose (struct nativearena *arena) {
  current = arena->outer;

  return VirtualFree(arena->base, 0, MEM_RELEASE) ? 0 : (int)GetLastError();
}

#else

/* The handler that was there before may run on it too, and those of the
 * sanitizers print a stack. */
#define SIGNAL_STACK_BYTES ((size_t)256 << 10)

/* A key, not a _Thread_local: macOS allocates a thread's variables when it
 * first reads one, which a fault handler can't do. */
static pthread_key_t current;
static pthread_once_t installed = PTHREAD_ONCE_INIT;
static int installfailure;

/* The handlers that were there before. */
static struct sigaction earliersegv;
static struct sigaction earlierbus;

/* Whether a process sent the signal, so running on doesn't raise it again. */
#ifdef __APPLE__

/* macOS gives a signal that was sent the code of a fault too. What last
 * stopped the thread tells them apart, except for one sent from outside
 * between two system calls. */
static bool sent (const siginfo_t *info, const void *context) {
  const ucontext_t *thread = context;
  (void)info;

#ifdef __aarch64__

  /* The classes of an instruction or data abort and of a misaligned one. */
  enum { CLASS_SHIFT = 26, FIRST_FAULT = 0x20, LAST_FAULT = 0x26 };

  uint32_t class = (uint32_t)thread->uc_mcontext->__es.__esr >> CLASS_SHIFT;

  return class < FIRST_FAULT || class > LAST_FAULT;

#else

  /* From an invalid task segment to a page fault, and a misaligned access. */
  enum { FIRST_FAULT = 10, LAST_FAULT = 14, MISALIGNED = 17 };

  unsigned trap = thread->uc_mcontext->__es.__trapno;

  return (trap < FIRST_FAULT || trap > LAST_FAULT) && trap != MISALIGNED;

#endif
}

/* So one that ends the process is always sent again. */
enum { ENDS_BY_SENDING = true };

#else

static bool sent (const siginfo_t *info, const void *context) {
  (void)context;

  return info->si_code <= 0 || info->si_code == SI_USER ||
         info->si_code == SI_QUEUE;
}

enum { ENDS_BY_SENDING = false };

#endif

/* Does with a fault what would have been done without this file. */
static void forward (int number, siginfo_t *info, void *context) {
  const struct sigaction *earlier =
      number == SIGBUS ? &earlierbus : &earliersegv;
  bool information = (earlier->sa_flags & SA_SIGINFO) != 0;
  bool function = information || (earlier->sa_handler != SIG_DFL &&
                                  earlier->sa_handler != SIG_IGN);

  /* This one stays, since the earlier one may repair the fault and go on. */
  if (function && !(earlier->sa_flags & (int)SA_RESETHAND)) {
    if (information) {
      earlier->sa_sigaction(number, info, context);
    }
    else {
      earlier->sa_handler(number);
    }

    return;
  }

  if (sent(info, context) && !function && earlier->sa_handler == SIG_IGN) {
    return;
  }

  /* The instruction faults again once this returns, and then ends the process
   * as the earlier action has it, with the fault's own address in a core. */
  sigaction(number, earlier, NULL);

  if (sent(info, context) || (ENDS_BY_SENDING && !function)) {
    raise(number);
  }
}

static void onfault (int number, siginfo_t *info, void *context) {
  const struct nativearena *arena = pthread_getspecific(current);

  if (sent(info, context) || !overflowed(arena, (uintptr_t)info->si_addr)) {
    forward(number, info, context);

    return;
  }

  ssize_t written = write(STDERR_FILENO, message, MESSAGE_BYTES);
  (void)written;
  _exit(ARENA_OVERFLOW_STATUS);
}

/* Puts onfault ahead of the handler of `number`, which `earlier` keeps. */
static int precede (int number, struct sigaction *earlier) {
  if (sigaction(number, NULL, earlier)) {
    return errno;
  }

  /* What the earlier handler blocks and lets through holds while it runs. */
  struct sigaction action = {
      .sa_sigaction = onfault,
      .sa_mask = earlier->sa_mask,
      .sa_flags = SA_SIGINFO | SA_ONSTACK |
                  (earlier->sa_flags & (SA_NODEFER | SA_RESTART)),
  };

  return sigaction(number, &action, NULL) ? errno : 0;
}

static void install (void) {
  installfailure = pthread_key_create(&current, NULL);

  if (!installfailure) {
    installfailure = precede(SIGSEGV, &earliersegv);
  }

  /* macOS raises it for a page that refuses access. */
  if (!installfailure) {
    installfailure = precede(SIGBUS, &earlierbus);
  }
}

/* Opens the mapping up and makes it the thread's arena. */
static int enter (struct nativearena *arena) {
  char *signalstack = arena->base + arena->bytes + GUARD_BYTES;
  stack_t outer;
  stack_t inner = {.ss_sp = signalstack, .ss_size = SIGNAL_STACK_BYTES};

  if (mprotect(arena->base, arena->bytes, PROT_READ | PROT_WRITE) ||
      mprotect(signalstack, SIGNAL_STACK_BYTES, PROT_READ | PROT_WRITE) ||
      sigaltstack(&inner, &outer)) {
    return errno;
  }

  arena->outer = pthread_getspecific(current);
  arena->outerstack = outer.ss_sp;
  arena->outerstackbytes = outer.ss_size;
  arena->outerstackflags = outer.ss_flags;
  int failure = pthread_setspecific(current, arena);

  if (failure) {
    sigaltstack(&outer, NULL);
  }

  return failure;
}

int nupparenaopen (struct nativearena *arena, size_t bytes) {
  bytes = arenabytes(bytes, (size_t)sysconf(_SC_PAGESIZE));

  if (bytes == 0) {
    return EINVAL;
  }

  int failure = pthread_once(&installed, install);

  if (failure || installfailure) {
    return failure ? failure : installfailure;
  }

  size_t total = bytes + GUARD_BYTES + SIGNAL_STACK_BYTES;
  void *base = mmap(NULL, total, PROT_NONE,
                    MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);

  if (base == MAP_FAILED) {
    return errno;
  }

  *arena = (struct nativearena){.base = base, .bytes = bytes};
  failure = enter(arena);

  if (failure) {
    munmap(base, total);
  }

  return failure;
}

int nupparenaclose (struct nativearena *arena) {
  stack_t outer = {
      .ss_sp = arena->outerstack,
      .ss_size = arena->outerstackbytes,
      .ss_flags = arena->outerstackflags,
  };

  /* macOS checks the size of a stack that is only being turned off. */
  if (outer.ss_flags & SS_DISABLE) {
    outer.ss_size = SIGNAL_STACK_BYTES;
  }

  if (sigaltstack(&outer, NULL)) {
    return errno;
  }

  int failure = pthread_setspecific(current, arena->outer);

  if (failure) {
    return failure;
  }

  size_t total = arena->bytes + GUARD_BYTES + SIGNAL_STACK_BYTES;

  return munmap(arena->base, total) ? errno : 0;
}

#endif
