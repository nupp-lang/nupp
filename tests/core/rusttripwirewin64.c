/**
 * @file
 * @brief Records and refuses a native Windows invocation of a Rust tool.
 */

#define WIN32_LEAN_AND_MEAN

#include <windows.h>

#include <stdio.h>
#include <wchar.h>

/** Writes this copy's executable name to the lane's audit and exits 97. */
int wmain (void) {
  enum { PATH_CHARS = 32768, REFUSED = 97 };

  wchar_t executable[PATH_CHARS];
  wchar_t audit[PATH_CHARS];
  DWORD length = GetModuleFileNameW(NULL, executable, PATH_CHARS);
  DWORD pathlength =
      GetEnvironmentVariableW(L"NUPP_NO_RUST_RECORD", audit, PATH_CHARS);

  if (length && length < PATH_CHARS && pathlength && pathlength < PATH_CHARS) {
    const wchar_t *basename = wcsrchr(executable, L'\\');
    FILE *file = _wfopen(audit, L"ab");

    if (file) {
      fprintf(file, "%ls\n", basename ? basename + 1 : executable);
      fclose(file);
    }
  }

  fputs("test-no-rust: refused a native Rust tool invocation\n", stderr);

  return REFUSED;
}
