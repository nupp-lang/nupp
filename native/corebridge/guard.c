/**
 * @file
 * @brief Test transport for checking the guest ABI and scratch bounds.
 *
 * The ABI and scratch guard: a test-only build of the startup transport that
 * checks a generated entry rather than only running it. It replaced a Rust
 * test, and the core guest and unit runners still run it the way they ran
 * that test,
 *
 *   nupp-core-guard --ignored --exact TEST --test-threads=1
 *
 * looking for the summary line it prints when TEST passes. The environment
 * names the rest: CORE_TEST_BUNDLE and CORE_TEST_INPUT always,
 * CORE_TEST_EXPECTED or CORE_TEST_STATUS for what the entry must answer,
 * CORE_TEST_ARGUMENTS for the guest's command-line arguments, and
 * CORE_TEST_HIGH_WATER for its scratch canary (main.c).
 */

/* The transport itself, with its main renamed so this file can have one.
 * It is included rather than linked so the guard reaches its static
 * functions, compiled under NUPP_CORE_GUARD. */
#define NUPP_CORE_GUARD 1
#define main bootstrapmain
#define wmain bootstrapwmain
#include "main.c" /* NOLINT(bugprone-suspicious-include) */
#undef wmain
#undef main

#ifdef __APPLE__
#include <crt_externs.h>
#endif

/* The arguments the guest sees ahead of CORE_TEST_ARGUMENTS's, as nupp-core
 * gives them: the program, the bundle, the input and an empty output. */
enum { GUEST_LEADING_ARGUMENTS = 4 };

/* One way to shorten a bundle: a header field and the value it gets. Each
 * leaves a region shorter than any generated entry needs. */
struct shortening {
  enum bundlefield field;
  uint64_t value;
};

static const struct shortening shortenings[] = {
    {BUNDLE_DATA_BYTES, 0},
    {BUNDLE_DATA_BYTES, 31},
    {BUNDLE_SCRATCH_BYTES, 0},

    /* A byte less than the least scratch a guest program declares. */
    {BUNDLE_SCRATCH_BYTES, 65535},
    {BUNDLE_OUTPUT_WORDS, 0},
};

static const char *required (const char *name) {
  const char *value = getenv(name);

  if (!value || !*value) {
    error(name);
    exit(1);
  }

  return value;
}

/* Makes the process's arguments the ones nupp-core would give the guest,
 * followed by CORE_TEST_ARGUMENTS split at spaces. The storage stays live
 * until exit, since the guest can read its arguments at any point. */
static int presentarguments (const char *bundle, const char *input) {
  const char *words = getenv("CORE_TEST_ARGUMENTS");
  char *extra = strdup(words ? words : "");

  if (!extra) {
    return 1;
  }

  /* A string of n bytes holds at most n / 2 + 1 words; leave room for those,
   * the leading arguments and the terminating NULL. */
  size_t capacity = strlen(extra) / 2 + 1 + GUEST_LEADING_ARGUMENTS + 1;
  char **arguments = (char **)calloc(capacity, sizeof(char *));

  if (!arguments) {
    free(extra);

    return 1;
  }

  int count = 0;
  arguments[count++] = "nupp-core-guard";
  arguments[count++] = (char *)bundle;
  arguments[count++] = (char *)input;
  arguments[count++] = "";
  char *save = NULL;

  /* The words point into extra, which lives until exit as the arguments do.
   * NOLINTBEGIN(clang-analyzer-unix.Malloc) */
  for (char *word = strtok_r(extra, " ", &save); word;
       word = strtok_r(NULL, " ", &save)) {
    arguments[count++] = word;
  }

  /* NOLINTEND(clang-analyzer-unix.Malloc) */

  processargumentcount = (uint64_t)count;
  processarguments = arguments;
#ifdef __APPLE__

  /* A bundle from the pinned Mac seed can still read the CRT's arguments. */
  *_NSGetArgc() = count;
  *_NSGetArgv() = arguments;
#endif

  return 0;
}

/* Runs the bundle at path as nupp-core would, from its own directory. */
static int invoke (const char *path, const uint64_t *words, size_t count,
                   uint64_t **answer, size_t *length, uint64_t *status) {
  char *directory = publishdirectory(path);

  if (!directory) {
    return 1;
  }

  int result = execute(path, words, count, answer, length, status);
  nupp_core_artifact_directory = NULL;
  free(directory);

  return result;
}

static int checkoutput (const char *bundle, const uint64_t *words,
                        size_t count) {
  uint64_t *answer = NULL, *expected = NULL, status = 0;
  size_t length = 0, expectedcount = 0;
  int result =
      invoke(bundle, words, count, &answer, &length, &status) ||
      readwords(required("CORE_TEST_EXPECTED"), &expected, &expectedcount) ||
      status || expectedcount != length ||
      memcmp(expected, answer, length * sizeof(uint64_t)) != 0;
  free(expected);
  free(answer);

  return result;
}

static int checkrequested (const char *bundle, const uint64_t *words,
                           size_t count) {
  const char *requested = getenv("CORE_TEST_STATUS");
  uint64_t *answer = NULL, status = 0;
  size_t length = 0;
  int result = invoke(bundle, words, count, &answer, &length, &status);
  free(answer);

  if (result || !requested || !*requested) {
    return 1;
  }

  char *end;
  unsigned long long wanted = strtoull(requested, &end, 10);

  return *end || !wanted || status != wanted;
}

/* Reads a whole bundle with the same validated layout as the transport. */
static int readbundle (const char *path, unsigned char **bytes, size_t *size,
                       struct bundle *layout) {
  FILE *file = open_path(path, "rb");

  if (!file) {
    return 1;
  }

  int64_t extent = file_size(file);
  int result = 1;

  if (extent < 0 || readheader(file, extent, layout) ||
      fseek(file, 0, SEEK_SET)) {
    goto out;
  }

  *size = (size_t)extent;
  *bytes = malloc(*size);

  if (*bytes && fread(*bytes, 1, *size, file) == *size) {
    result = 0;
  }

out:
  fclose(file);

  return result;
}

/* Applies a shortening to a copy of the bundle. A shorter data region
 * shortens the file to match, so the bundle is still well formed. */
static int shorten (const unsigned char *original, size_t size,
                    const struct bundle *layout,
                    const struct shortening *shortening,
                    unsigned char *modified, size_t *modifiedsize) {
  memcpy(modified, original, size);
  storele64(modified + headeroffset(shortening->field), shortening->value);
  *modifiedsize = size;

  if (shortening->field == BUNDLE_DATA_BYTES) {
    if (shortening->value > layout->databytes) {
      return 1;
    }

    size_t data = HEADER_BYTES + (size_t)layout->codebytes;
    size_t before = (size_t)layout->databytes;
    size_t after = (size_t)shortening->value;
    memcpy(modified + data + after, original + data + before,
           (size_t)layout->unwindbytes);
    *modifiedsize = size - (before - after);
  }

  return 0;
}

/* Writes bytes to a new temporary file, answering its path. */
static int writetemporary (const unsigned char *bytes, size_t size,
                           char **path) {
  static const char name[] = "/nupp-core-guard-XXXXXX";
  const char *directory = getenv("TMPDIR");

#ifdef _WIN32

  if (!directory) {
    directory = getenv("TEMP");
  }

#endif

  if (!directory) {
    directory = "/tmp";
  }

  size_t room = strlen(directory) + sizeof(name);
  *path = malloc(room);

  if (!*path) {
    return 1;
  }

  snprintf(*path, room, "%s%s", directory, name);

  int descriptor = mkstemp(*path);
  FILE *file = descriptor < 0 ? NULL : fdopen(descriptor, "wb");

  if (!file) {
    if (descriptor >= 0) {
      close(descriptor);
    }

    free(*path);
    *path = NULL;

    return 1;
  }

  int result = fwrite(bytes, 1, size, file) != size;

  if (fclose(file)) {
    result = 1;
  }

  return result;
}

/* The bundle at path must load, and its entry must answer a nonzero status. */
static int refused (const char *path, const uint64_t *words, size_t count) {
  uint64_t *answer = NULL, status = 0;
  size_t length = 0;
  int result = invoke(path, words, count, &answer, &length, &status);
  free(answer);

  return !result && status != 0;
}

static int checkshort (const char *bundle, const uint64_t *words,
                       size_t count) {
  unsigned char *original = NULL, *modified = NULL;
  struct bundle layout = {0};
  size_t size = 0;
  int result = 1;

  if (readbundle(bundle, &original, &size, &layout)) {
    goto out;
  }

  modified = malloc(size);

  if (!modified) {
    goto out;
  }

  for (size_t i = 0; i < ARRAY_LENGTH(shortenings); ++i) {
    size_t modifiedsize;
    char *path = NULL;

    if (shorten(original, size, &layout, &shortenings[i], modified,
                &modifiedsize)) {
      goto out;
    }

    int written = !writetemporary(modified, modifiedsize, &path);
    int passed = written && refused(path, words, count);

    if (path) {
      unlink(path);
    }

    free(path);

    if (!passed) {
      goto out;
    }
  }

  result = 0;
out:
  free(original);
  free(modified);

  return result;
}

/* The checks the guard can run, by the name the runners select them with. */
struct guardtest {
  const char *name;
  int (*check)(const char *bundle, const uint64_t *words, size_t count);
};

static const struct guardtest tests[] = {

    /* The entry preserves the C ABI and answers CORE_TEST_EXPECTED's words. */
    {"abi::generated_entry_preserves_c_abi_and_output", checkoutput},

    /* The entry answers CORE_TEST_STATUS, which is not zero. */
    {"abi::generated_entry_returns_requested_status", checkrequested},

    /* The entry refuses the bundle when any region is too short for it. */
    {"abi::generated_entry_refuses_short_regions", checkshort},
};

/* Finds the test --exact names; the last one wins. */
static const struct guardtest *selecttest (int argc, char **argv) {
  const char *selection = NULL;

  for (int i = 1; i + 1 < argc; ++i) {
    if (!strcmp(argv[i], "--exact")) {
      selection = argv[i + 1];
    }
  }

  for (size_t i = 0; selection && i < ARRAY_LENGTH(tests); ++i) {
    if (!strcmp(selection, tests[i].name)) {
      return &tests[i];
    }
  }

  error("unknown C guard selection");

  return NULL;
}

int main (int argc, char **argv) {
  const char *bundle = required("CORE_TEST_BUNDLE");
  const char *input = required("CORE_TEST_INPUT");
  const struct guardtest *test = selecttest(argc, argv);

  if (!test || presentarguments(bundle, input)) {
    return 1;
  }

  uint64_t *words = NULL;
  size_t count = 0;
  int result =
      readwords(input, &words, &count) || test->check(bundle, words, count);
  free(words);

  if (result) {
    return error("guard failed");
  }

  puts("1 passed; 0 failed; 0 ignored;");

  return 0;
}
