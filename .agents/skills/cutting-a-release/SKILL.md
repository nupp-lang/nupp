---
name: cutting-a-release
description: How to cut, publish and recover a Nupp release, and how to move the core seed pins in `scripts/toolchain.pins` afterwards. Use this whenever the work involves tagging, publishing, version numbers, `nupp --version`, the release workflow, a failed or stuck release run, GitHub release assets, `STAGE0_CORE_*` pins, or letting the compiler's own sources use a language feature they currently cannot. Reach for it even when the request sounds small, like "tag v0.1.0", "why did the release fail", "bump the bootstrap pin", or "publish a build" -- the ordering constraints here are not guessable and each wrong attempt burns a version number permanently.
---

# Cutting a Nupp release

A release here is not a button. It is a commit that changes one string, and a
tag on that commit. Everything else is CI reacting to the tag.

The reason to read this before tagging: **release assets are immutable and the
publish job refuses to replace an existing release.** A tag whose run fails is
spent. Recovering means deleting the tag, which is only safe while no release
was created, so a careless attempt costs a version number that is then gone from
the history forever.

## What a release is

`src/nupp/tools/version.nupp` holds `version.VERSION`. Between releases it
carries a `-dev` suffix, because a checkout is not the release it came after and
is not yet the one it is heading for. A release is the commit that removes that
suffix.

Release CI runs the *archived binary* and requires `nupp --version` to print
exactly `nupp <tag without the leading v>`. That is what makes the number
trustworthy rather than merely believed: what shipped is what says it shipped.

Nothing else in the tree moves with a release. The stage-zero image is composed
by CI at release time, so a release commit touches one file.

## Cutting one

**1. Check the trunk is green.** `.github/workflows/compiler.yml` is what decides
whether a commit is good. The release workflow is packaging, not validation, and
it does not run the test suite.

**2. Rehearse if the packaging path has moved.** The release workflow accepts
`workflow_dispatch`, which runs every build job without publishing anything:

```bash
gh workflow run release.yml --ref main
```

Worth doing when anything under `.github/`, `scripts/`, `native/` or the host
has changed since the last release. Be aware of what a rehearsal cannot tell
you: the version guard and the publish job are both gated on the ref being a
tag, so a rehearsal passes with a wrong version string.

**3. Make the version commit** on `main`, setting `version.VERSION` to the
release number with no suffix, then push it.

**4. Tag that exact commit and push the tag.**

```bash
git tag v0.1.0 <commit> && git push origin v0.1.0
```

Tag the commit by hash rather than tagging whatever `main` points at. Other
worktrees push to this trunk, so `main` moves; tagging a commit you did not
verify is how a release ships something nobody looked at.

**5. Watch the run.** It takes roughly an hour. The jobs are the browser
runtime, Linux and macOS binaries, Windows, the stage-zero compiler, the stub
catalog, cross-target stamping, its two verifiers, and finally `release`, which is the only job that publishes.

## After it publishes

**Return the version to a dev suffix.** Leaving `main` on the released number
means every checkout claims to be the release, which is exactly what the `-dev`
convention exists to prevent.

**Consider moving the stage-zero pin.** This is a separate decision, described
below.

## Moving the core seed pins

A checkout bootstraps from a core seed: a compiler bundle and the C runtime it
runs on, one archive per host. `scripts/toolchain.pins` names each archive's
URL and SHA-256 in its `STAGE0_CORE_URL_*` and `STAGE0_CORE_SHA256_*` entries:

```sh
./scripts/toolchain stage0-seed
./bin/nupp fixpoint
```

Compiler sources, the standard library and `nupp.lua` may use only language
features and manifest keys that the pinned seed understands. Publish an
accepting seed before compiler sources adopt the feature it accepts.

To move the pins:

1. Push a branch that builds the seed: the release workflow's per-host jobs
   run the three-stage fixpoint, package `nupp-core-seed-HOST-REVISION.tar.gz`
   and upload it as a run artifact once a cold bootstrap from the archive
   reproduces stage three.
2. Download each host's archive from the run, write its `.sha256` file, and
   publish them as a pre-release named `vX.Y.Z-core-seed.N` with
   `gh release create --prerelease`.
3. Change each host's URL and SHA-256 in `scripts/toolchain.pins` in one
   commit, and run `./bin/nupp fixpoint` from the published archives before
   queuing it.

The `STAGE0_IMAGE_*` entries in `scripts/toolchain.pins` are legacy sentinels;
they do not select the cold-bootstrap seed.

## Experimental pre-releases

A branch that needs a pin the trunk does not have yet -- a format change, a
feature its own sources want -- publishes the image as a pre-release, so the
last release from `main` stays the one users and `main` see. Two things keep it
from becoming the latest release:

- **A tag outside `vX.Y.Z`.** The release workflow runs on exactly that pattern
  and publishes as an ordinary release, so a pre-release tag carries a suffix,
  such as `v0.0.15-vm.1`. The compiler matrix and the measurements skip `v*-*`
  tags too, because the branch push already tested the commit.
- **`--prerelease --latest=false`.** The image is composed locally, the way the
  stage-zero job does, from a commit pushed to the branch:

```bash
./bin/nupp fixpoint --emit-stage0 build/stage0/nupp-stage0-v0.0.15-vm.1.image
shasum -a 256 build/stage0/nupp-stage0-v0.0.15-vm.1.image
gzip -9 -n build/stage0/nupp-stage0-v0.0.15-vm.1.image
gh release create v0.0.15-vm.1 build/stage0/nupp-stage0-v0.0.15-vm.1.image.gz \
    --target "$(git rev-parse <commit>)" --prerelease --latest=false \
    --title 'v0.0.15-vm.1 (experimental VM stage zero)' --notes '...'
```

`--target` needs the full hash; `gh release create` makes the tag.

Then move the branch's pin to it as above. Never tag `main` or change
`version.VERSION` for one.

## The guards, so a failure is recognizable

| Failure | Cause |
|---|---|
| `tag vX ships nupp Y; bump nupp.tools.version` | The version commit was missed, or the tag was cut at the wrong commit. |
| `release vX already exists; immutable assets are not replaced` | That tag already published. Use a new number. |
| A build job fails on a `.nupp` file under `scripts/` | Those sit outside the manifest's include roots. `tests/tools/repository/repositoryscriptstest.lua` covers them; run it before tagging. |

macOS signing is optional and degrades rather than failing when the secrets are
absent, so it is not a blocker.

## When a run fails

The tag is spent unless you remove it. Deleting a tag is only safe when the
`release` job did not run, which you can confirm with `gh release view <tag>`
returning "release not found". If a release exists, do not touch it; move to the
next number.

```bash
gh release view v0.1.0            # must say "release not found"
git push --delete origin v0.1.0 && git tag -d v0.1.0
```

Fix the cause on `main` first, then re-tag. Re-running a failed run against the
same tag only works if the cause was transient, since the tag still points at
the unfixed commit.

Tag deletion and force-pushing tags are the operations most likely to be refused
by a permission prompt. When that happens, hand the user the exact command
rather than working around it.
