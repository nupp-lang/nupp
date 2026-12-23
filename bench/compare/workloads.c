/**
 * @file
 * @brief The suite's workloads as C, built with `clang -O2` by run.lua.
 *
 * Each workload is the same algorithm as workloads.lua and workloads.nupp, on
 * 64-bit integers and doubles. `BENCH_REPS` timed runs follow one untimed
 * run; a line per workload reports the least ns per op and the checksum.
 * Time is the process's CPU time, as workloads.lua and workloads.nupp take it.
 */

/* clock_gettime. */
#define _POSIX_C_SOURCE 200809L

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

typedef double (*workload)(int64_t);

static double sumsq (int64_t n) {
  int64_t s = 0;

  for (int64_t i = 1; i <= n; i++) {
    s = (s + i * i) % 1000003;
  }

  return (double)s;
}

static double lcg (int64_t n) {
  int64_t x = 1;
  int64_t s = 0;

  for (int64_t i = 1; i <= n; i++) {
    x = (x * 75 + 74) % 65537;
    s = s + x;
  }

  return (double)s;
}

static double branchy (int64_t n) {
  int64_t a = 0;
  int64_t b = 0;
  int64_t c = 0;

  for (int64_t i = 1; i <= n; i++) {
    if (i % 3 == 0) {
      a = a + i;
    }
    else if (i % 5 == 0) {
      b = b + 1;
    }
    else {
      c = c + 2;
    }
  }

  return (double)(a + b * 7 + c);
}

static double floats (int64_t n) {
  double s = 0.5;

  for (int64_t i = 1; i <= n; i++) {
    s = s + (double)i * 0.25;
  }

  return s;
}

/* The workload is recursion. */
static int64_t fibonacci (int64_t n) { /* NOLINT(misc-no-recursion) */
  if (n < 2) {
    return n;
  }

  return fibonacci(n - 1) + fibonacci(n - 2);
}

static double fib (int64_t n) {
  return (double)fibonacci(n);
}

static double sieve (int64_t n) {
  uint8_t *composite = calloc((size_t)n + 1, 1);
  int64_t count = 0;

  if (composite == NULL) {
    return -1.0;
  }

  for (int64_t i = 2; i <= n; i++) {
    if (!composite[i]) {
      count++;

      for (int64_t j = i * i; j <= n; j += i) {
        composite[j] = 1;
      }
    }
  }

  free(composite);

  return (double)count;
}

static int64_t mix (int64_t x, int64_t i) {
  return (x + i) % 65521;
}

static double calls (int64_t n) {
  int64_t s = 1;

  for (int64_t i = 1; i <= n; i++) {
    s = mix(s, i);
  }

  return (double)s;
}

/* What the closure captures, and its body. */
struct accumulator {
  int64_t total;
  int64_t step;
};

static int64_t accumulate (struct accumulator *self, int64_t x) {
  int64_t scaled = x * self->step;

  self->total = (self->total + scaled) % 1000003;

  return self->total;
}

static double closures (int64_t n) {
  struct accumulator add = {0, 3};
  int64_t s = 0;

  for (int64_t i = 1; i <= n; i++) {
    s = accumulate(&add, i);
  }

  return (double)s;
}

static const struct {
  const char *name;
  workload run;
  int64_t n;
  int64_t ops;
} WORKLOADS[] = {
    {"sumsq", sumsq, 3000000, 3000000},
    {"lcg", lcg, 3000000, 3000000},
    {"branchy", branchy, 3000000, 3000000},
    {"floats", floats, 3000000, 3000000},
    {"fib", fib, 30, 2692537},
    {"sieve", sieve, 2000000, 2000000},
    {"calls", calls, 3000000, 3000000},
    {"closures", closures, 3000000, 3000000},
};

static double now (void) {
  struct timespec t;

  clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t);

  return (double)t.tv_sec + (double)t.tv_nsec * 1e-9;
}

int main (void) {
  const char *text = getenv("BENCH_REPS");
  int reps = text ? (int)strtol(text, NULL, 10) : 5;

  for (size_t k = 0; k < sizeof WORKLOADS / sizeof WORKLOADS[0]; k++) {
    double check = WORKLOADS[k].run(WORKLOADS[k].n);
    double best = 1e300;

    for (int r = 0; r < reps; r++) {
      double began = now();

      check = WORKLOADS[k].run(WORKLOADS[k].n);
      double spent = now() - began;

      if (spent < best) {
        best = spent;
      }
    }

    printf("result %s %lld %lld %.4f %.0f\n", WORKLOADS[k].name,
           (long long)WORKLOADS[k].n, (long long)WORKLOADS[k].ops,
           best * 1e9 / (double)WORKLOADS[k].ops, check);
  }

  return 0;
}
