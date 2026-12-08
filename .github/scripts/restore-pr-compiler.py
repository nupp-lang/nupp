"""Recover a self-hosted PR compiler for the identical merge-group tree."""

import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys
import tarfile
import tempfile
from threading import Event, Timer
import time
import zipfile
import zlib


COMPILER_WORKFLOW = ".github/workflows/compiler.yml"
MAX_DOWNLOAD = 64 * 1024 * 1024
DOWNLOAD_SECONDS = 45
MAX_TAR = 256 * 1024 * 1024
CHUNK = 1024 * 1024
OBJECT_ID = re.compile(r"[0-9a-f]{40}")
GENERATION = re.compile(r"[0-9a-f]{64}")
QUEUE_REF = re.compile(r"refs/heads/gh-readonly-queue/(.+)/pr-([1-9][0-9]*)-[0-9a-f]{40}")


class HandoffMiss(ValueError):
    """A safe explanation of why this candidate needs the normal build."""


def api(path, *fields):
    return json.loads(subprocess.check_output(
        ["gh", "api", "--method", "GET", path, *fields], timeout=15,
    ))


def current_tree(revision):
    head, tree = subprocess.check_output(
        ["git", "rev-parse", "HEAD", "HEAD^{tree}"], text=True, timeout=15,
    ).splitlines()
    if head != revision or not OBJECT_ID.fullmatch(tree):
        raise HandoffMiss("checkout differs from the current merge candidate")
    return tree


def pr_runs(repo, base, number, tree):
    pull = api(f"{repo}/pulls/{number}")
    head = pull["head"]
    name = repo.removeprefix("repos/")
    if (pull["number"] != int(number) or pull["state"] != "open"
            or pull["base"]["ref"] != base or pull["base"]["repo"]["full_name"] != name
            or not head["repo"] or head["repo"]["full_name"] != name):
        raise HandoffMiss("PR repository, state or base differs from the merge candidate")
    revision, branch = head["sha"], head["ref"]
    if not OBJECT_ID.fullmatch(revision) or not branch or branch.startswith("gh-readonly-queue/"):
        raise HandoffMiss("expected a same-repository PR branch head")
    commit = api(f"{repo}/git/commits/{revision}")
    if commit["sha"] != revision or commit["tree"]["sha"] != tree:
        raise HandoffMiss("PR tree differs from the merge candidate")
    result = api(
        f"{repo}/actions/workflows/compiler.yml/runs", "-f", f"head_sha={revision}",
        "-f", f"branch={branch}", "-f", "event=push", "-f", "status=success", "-F", "per_page=3",
    )
    for run in result["workflow_runs"]:
        if (isinstance(run["id"], int) and run["path"] == COMPILER_WORKFLOW
                and run["event"] == "push" and run["status"] == "completed"
                and run["conclusion"] == "success"
                and run["head_repository"] and run["head_repository"]["full_name"] == name
                and run["head_branch"] == branch and run["head_sha"] == revision):
            yield run["id"]


def copy_bounded(source, target, limit):
    copied = 0
    with target.open("wb") as output:
        while chunk := source.read(CHUNK):
            copied += len(chunk)
            if copied > limit:
                raise HandoffMiss("compiler archive exceeds its size limit")
            output.write(chunk)
    return copied


def download(repo, artifact, path):
    with subprocess.Popen(
        ["gh", "api", f"{repo}/actions/artifacts/{artifact['id']}/zip"], stdout=subprocess.PIPE,
    ) as process:
        expired = Event()

        def deadline():
            # Interrupt a blocked pipe read as well as a process that stalls after EOF.
            expired.set()
            process.kill()

        timer = Timer(DOWNLOAD_SECONDS, deadline)
        timer.start()
        try:
            copy_bounded(process.stdout, path, MAX_DOWNLOAD)
            status = process.wait()
        except (HandoffMiss, OSError):
            process.kill()
            raise
        finally:
            timer.cancel()
            timer.join()
            if expired.is_set():
                raise HandoffMiss(f"compiler artifact transfer exceeded {DOWNLOAD_SECONDS} seconds")
        if status != 0:
            raise HandoffMiss("compiler artifact download failed")


def safe_members(archive):
    members = {}
    names = set()
    for entry in archive:
        path = PurePosixPath(entry.name)
        identity = entry.name.casefold()
        if (not path.parts or path.parts[0] != "core-cli" or ".." in path.parts
                or path.as_posix() != entry.name or any(part.rstrip(" .") != part for part in path.parts)
                or "\\" in entry.name or ":" in entry.name or identity in names
                or entry.issparse() or entry.size > MAX_TAR or len(members) >= 1024):
            raise HandoffMiss("unexpected compiler archive member")
        if entry.issym():
            # Native libraries use local aliases such as libz.so -> libz.so.1.
            if not re.fullmatch(r"[A-Za-z0-9_.+-]+", entry.linkname) or entry.linkname in {".", ".."}:
                raise HandoffMiss("compiler archive link leaves its directory")
        elif not (entry.isfile() or entry.isdir()):
            raise HandoffMiss("unexpected compiler archive entry type")
        names.add(identity)
        members[entry.name] = entry
    return members


def require_self_hosted(path, suffix):
    with tarfile.open(path, "r:") as archive:
        members = safe_members(archive)

        def member(name, limit=MAX_TAR):
            entry = members[f"core-cli/{name}"]
            if not entry.isfile() or not 0 < entry.size <= limit:
                raise HandoffMiss("missing or oversized compiler archive record")
            return archive.extractfile(entry)

        def record(name):
            with member(name, 256) as stream:
                return stream.read().decode("ascii").strip()

        selected = record("current")
        pin, anchor = record("builder").split()
        if not all(GENERATION.fullmatch(value) for value in (selected, pin, anchor)) or selected == anchor:
            raise HandoffMiss("missing distinct compiler builder")
        for identity in ("source", "lowering"):
            value = record(f"{selected}/{identity}")
            if not GENERATION.fullmatch(value) or value != record(f"{anchor}/{identity}"):
                raise HandoffMiss("compiler builder came from different sources")
        if any(record(f"{key}/format") != "nupp-core-cli-1" for key in (selected, anchor)):
            raise HandoffMiss("unknown compiler generation format")
        digest = hashlib.sha256()
        for binary in (f"runtime{suffix}", "compiler.bundle"):
            with member(f"{anchor}/{binary}") as builder:
                for chunk in iter(lambda: builder.read(CHUNK), b""):
                    digest.update(chunk)
            with member(f"{selected}/{binary}"):
                pass
        if record(f"{selected}/builder") != f"core {digest.hexdigest()}":
            raise HandoffMiss("compiler builder digest differs from its current-source builder")


def restore_artifact(repo, artifact, destination, receipt, suffix):
    with tempfile.TemporaryDirectory(dir=destination.parent) as stage:
        workspace = Path(stage)
        transport = workspace / "compiler.zip"
        raw = workspace / "core-cli.tar"
        download(repo, artifact, transport)
        with zipfile.ZipFile(transport) as archive:
            if sorted(archive.namelist()) != ["compiler-key", "core-cli.tar"]:
                raise HandoffMiss("unexpected compiler handoff archive")
            key, tar = (archive.getinfo(name) for name in ("compiler-key", "core-cli.tar"))
            if key.file_size > 1024 or archive.read(key).decode("ascii").strip() != receipt:
                raise HandoffMiss("compiler receipt differs from this build")
            if not 0 < tar.file_size <= MAX_TAR:
                raise HandoffMiss("compiler TAR is empty or exceeds its size limit")
            with archive.open(tar) as bundle:
                if copy_bounded(bundle, raw, MAX_TAR) != tar.file_size:
                    raise HandoffMiss("compiler archive size differs from its record")
        require_self_hosted(raw, suffix)
        destination.mkdir(parents=True, exist_ok=True)
        raw.replace(destination / raw.name)
        return transport.stat().st_size, tar.file_size


def restore(name, destination, receipt):
    ref = QUEUE_REF.fullmatch(os.environ.get("GITHUB_REF", ""))
    if os.environ.get("GITHUB_EVENT_NAME") != "merge_group" or not ref:
        return
    if (destination / "core-cli.tar").exists():
        return
    repo = f"repos/{os.environ['GITHUB_REPOSITORY']}"
    tree = current_tree(os.environ["GITHUB_SHA"])
    suffix = ".exe" if os.environ.get("RUNNER_OS") == "Windows" else ""
    for run in pr_runs(repo, *ref.groups(), tree):
        artifacts = api(f"{repo}/actions/runs/{run}/artifacts", "-f", f"name={name}")
        for artifact in artifacts["artifacts"]:
            if artifact["name"] != name or artifact["expired"] is not False:
                continue
            if not isinstance(artifact["id"], int) or not 0 < artifact["size_in_bytes"] <= MAX_DOWNLOAD:
                raise HandoffMiss("compiler artifact metadata exceeds the download limit or is invalid")
            started = time.monotonic()
            zip_bytes, tar_bytes = restore_artifact(repo, artifact, destination, receipt, suffix)
            print(f"Restored self-hosted compiler from PR #{ref[2]} run {run} for tree {tree} "
                  f"in {time.monotonic() - started:.2f}s ({zip_bytes} ZIP bytes, {tar_bytes} TAR bytes).")
            return
    raise HandoffMiss("matching completed PR compiler archive is missing")


if __name__ == "__main__":
    try:
        restore(sys.argv[1], Path(sys.argv[2]), sys.argv[3])
    except (KeyError, TypeError, ValueError, OSError, EOFError, subprocess.SubprocessError,
            tarfile.TarError, zipfile.BadZipFile, zlib.error) as error:
        # Reuse is optional. The preparation step must still run its usual build.
        reason = str(error) if isinstance(error, HandoffMiss) else type(error).__name__
        print(f"Exact PR compiler unavailable ({reason}). Preparing the compiler normally.")
