"""Materialize this checker module's fixed import closure at the pinned revision."""

import sys
from pathlib import Path

root, target = map(Path, sys.argv[1:])
files = [
    "apiidentity.nupp",
    "check/state.nupp",
    "check/unused.nupp",
    "numbertext.nupp",
    "syntax/cst.nupp",
    "syntax/lexer.nupp",
    "syntax/triviaarena/ffi.nupp",
    "syntax/triviaarena/init.nupp",
    "targetlayout.nupp",
    "types/init.nupp",
]
(target / "src").mkdir(parents=True)
(target / "nupp.lua").write_text('return {include = {"src"}}\n')
for file in files:
    relative = Path("src/nupp/compiler") / file
    path = target / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.symlink_to(root / relative)
