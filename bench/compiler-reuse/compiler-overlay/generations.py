"""Publish a prepared native compiler and one module as an immutable local generation."""

import hashlib
import os
import shutil
import tempfile
from pathlib import Path


class Generations:
    def __init__(self, home, base):
        self.path = home / ".nupp/core-cli"
        self.path.mkdir(parents=True, exist_ok=True)
        self.base = base
        fingerprint = hashlib.sha256()
        for name in ("runtime", "compiler.bundle"):
            fingerprint.update(hashlib.sha256((base / name).read_bytes()).digest())
        self.identity = fingerprint.digest()

    def publish(self, chunk=None):
        body = chunk.read_bytes() if chunk else b""
        generation = hashlib.sha256(
            b"compiler-overlay-v1\0nupp.compiler.check.unused\0" + self.identity + body
        ).hexdigest()
        target = self.path / generation
        if not target.exists():
            tmp = Path(tempfile.mkdtemp(dir=self.path))
            try:
                for name in ("runtime", "compiler.bundle"):
                    os.link(self.base / name, tmp / name)
                for name in ("lib", "notices"):
                    (tmp / name).symlink_to(self.base / name, target_is_directory=True)
                if chunk:
                    (tmp / "replacement.chunk").write_bytes(body)
                try:
                    tmp.rename(target)
                except OSError:
                    if not target.is_dir():
                        raise
            finally:
                if tmp.exists():
                    shutil.rmtree(tmp)
        return target
