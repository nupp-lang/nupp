# Incremental compiler generations

Run a command such as `./bin/nupp check` after editing a compiler source. The launcher checks for an exact generation first. When a private callback in `nupp.compiler.check.unused` or `nupp.compiler.check.nosuspend` changes, it can compile that module and install it in a new generation. Other compiler edits use the ordinary self-build. `sh scripts/core-cli build` explicitly requests a full rebuild.

A full build records the two factory sources, the digest of the other compiler inputs, and the location of the replacement string in the v8 catalog. The base compiler checks the old and new factories, compares their top-level code, callback signatures and discovered dependencies, and emits each changed module. The launcher verifies the original bundle, retains any previously compiled module whose source still matches, and starts the assembled compiler before selecting it. Workers open the same self-contained bundle. A missing Python interpreter, an unsupported catalog or a rejected edit takes the full-build path.

The GitHub Actions prepare step saves `.nupp/core-cli` under a key that includes the source digest. An exact miss can restore an earlier compiler for the same native target, runner image and toolchain pin. The launcher checks the restored generation against the current checkout by content. The build job saves the resulting generation under the new key for later jobs and workflow runs.

## Reproduce the cache transfer

Use two helper-created worktrees at the same revision on the same platform. Set `producer` and `consumer` to their absolute paths. Use separate `NUPP_CORE_CLI_STORE` directories to exclude the worktrees' shared store from the experiment.

```sh
archive=$(mktemp)
export NUPP_CORE_CLI_STORE="$producer/.nupp/trial-store"
(cd "$producer" && ./bin/nupp version)
base="$producer/.nupp/core-cli/$(cat "$producer/.nupp/core-cli/current")"
(cd "$producer" && git apply bench/compiler-reuse/compiler-overlay/edit.patch)
(cd "$producer" && time ./bin/nupp version)
tar -C "$producer/.nupp" -cf "$archive" core-cli
```

In a consumer with an empty local compiler cache, apply the first edit and change the second diagnostic. Restore the archive after editing so checkout and cache timestamps arrive in the same order they can in Actions.

```sh
cd "$consumer"
export NUPP_CORE_CLI_STORE="$consumer/.nupp/trial-store"
git apply bench/compiler-reuse/compiler-overlay/edit.patch
python3 - <<'PY'
from pathlib import Path
p = Path("src/nupp/compiler/check/nosuspend.nupp")
s = p.read_text()
old = '"%s %s, and this region forbids suspending"'
assert s.count(old) == 1
p.write_text(s.replace(old, '"%s %s, and this region forbids suspension (overlay probe)"'))
PY
mkdir -p .nupp
tar -C .nupp -xf "$archive"
rm -f .nupp/core-cli/stamp .nupp/core-cli/failed
time ./bin/nupp version
sh scripts/core-cli current
cat .nupp/core-cli/overlay.log
```

The consumer should report two replaced checker modules and one compilation. Check a project containing an unread `probe_result` and a yielding call inside `@nosuspend do`. Only the suspension error should remain and its message should contain `overlay probe`. Repeating the check should reuse the project's diagnostics. Adding an exported type to the checker should force a full build.

For a product comparison, build the same edited checkout once with the original full compiler and once with the restored generation. Use separate empty cache directories and pass a directory containing `fresh/`, `selfhost/` and `logs/` to the comparison script.

```sh
results=$(mktemp -d)
gen="$consumer/.nupp/core-cli/$(cat "$consumer/.nupp/core-cli/current")"
mkdir -p "$results/logs"
NUPP_CACHE_HOME="$results/fresh-cache" sh scripts/core-self-build core \
    "$base/runtime" "$base/compiler.bundle" "$results/fresh"
NUPP_CACHE_HOME="$results/selfhost-cache" sh scripts/core-self-build core \
    "$gen/runtime" "$gen/compiler.bundle" "$results/selfhost"
python3 bench/compiler-reuse/compiler-overlay/compare.py "$results"
```

## Measurements on core-dev

With the other validation builds stopped, the same private unused-binding edit took **24.605 seconds** through the default launcher and **355.367 seconds** through an explicit full build, a **14.4× speedup**. Both measurements ended when a fresh CLI process reported the edited diagnostics on the same project. The replacement compiled one checker module. The full build emitted 623 modules with four workers.

The experiment used the compiler sources from core-dev `b0b437c80307f3096088327b9a77b3abe4f27331`, also present at `5484fe72796dafab569014d5ea701939f074917b`, on an Apple M5 Pro with four build workers. The first eligible edit took 23.41 seconds from launching the normal CLI to receiving its changed diagnostics. A separate checkout restored that generation and applied a second checker edit in 23.21 seconds, compiling one module and retaining the first. The unchanged check took 0.78 seconds. The uncompressed cache archive occupied 111,247,360 bytes and a local zstd compression at level 3 produced 18,790,447 bytes. The restore measurement excludes transport through GitHub.

All four checker workers observed the changes. The restored compiler also gave the correct diagnostics with filesystem access to the producer directories denied. A public type added to the checker triggered the ordinary self-build. These runs overlapped other validation builds on the machine.

The current compiler embeds full and truncated source paths. In two different, equal-length checkout directories, replacing those paths accounted for every differing byte of the emitted compiler bundle. The macOS runtime also carried a source path, a different Mach-O UUID and different code-signature bytes. Use the same checkout for a byte comparison between builders.

In the same checkout, all 25 products of the self-build from the two-module replacement matched a clean build byte for byte, including the compiler bundle and native runtime. The pinned-seed fixpoint also passed. Native validation ran on macOS. The cache format and source invalidation tests also passed on Linux.
