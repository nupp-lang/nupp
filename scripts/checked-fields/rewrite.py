"""Moves what the checker leaves on a syntax node behind accessors.

`rewrite.py LIST.tsv...` reads find.nupp's list, writes a reader and a writer for each
field, and rewrites every access of one. What later passes read goes in
`compiler/nodefacts.nupp`, and what only the checker does in `compiler/check/nodenotes.nupp`,
which are the two groups the plan stores apart. It prints the places it leaves to a person: an assignment of several targets, a compound
assignment, a field named by a string, and a receiver that may not be a node. The list
must be of the files as they are now.
"""
import collections
import pathlib
import re
import sys

import group

MODULES = {"nodefacts": "nupp.compiler.nodefacts", "nodenotes": "nupp.compiler.check.nodenotes"}
GROUPS = {"read after the checker": "nodefacts", "checker only": "nodenotes", "never read": "nodenotes"}
ABOUT = {
    "nodefacts": "What the checker leaves on a syntax node for later passes",
    "nodenotes": "What the checker leaves on a syntax node for itself",
}


def setter(field):
    return "set" + field[0].upper() + field[1:]


def described():
    """What the syntax declares each field to be: its type, and its comment."""
    text = (group.SOURCE / "compiler/syntax/cst.nupp").read_text()
    found = {}
    comment = []
    for line in text.split("\n"):
        if line.startswith("    --- "):
            comment.append(line[8:])
            continue
        field = re.match(r"    ([A-Za-z_]\w*)\??: (.+)$", line)
        if field and field.group(1) not in found:
            found[field.group(1)] = (field.group(2), " ".join(comment))
        comment = []
    return found


def module(name, fields):
    """The accessors. Each still reads and writes the node."""
    lines = [
        "--[[",
        ABOUT[name] + ", a reader and a writer for each.",
        "`scripts/checked-fields/rewrite.py` wrote this file.",
        "]]",
    ]
    known = described()
    for field in sorted(fields):
        about = known.get(field, ("any", ""))
        lines += ["", f"--- {about[1] or 'The node\'s `' + field + '`.'}", "@inline",
                  f"export function {field}(node: any): any", f"    return node.{field}", "end",
                  "", "@inline",
                  f"export function {setter(field)}(node: any, value: any): nil",
                  f"    node.{field} = value", "end"]
    return "\n".join(lines) + "\n"


def required(text, name):
    """`text` with the accessors required beside its other modules, in order."""
    line = f'local {name} = require("{MODULES[name]}")'
    if line in text:
        return text
    lines = text.split("\n")
    others = [i for i, each in enumerate(lines) if re.match(r'local \w+ = require\("nupp\.', each)]
    at = next((i for i in others if lines[i].split('"')[1] > MODULES[name]), others[-1] + 1 if others else None)
    if at is None:
        # Below the comment the file opens with.
        at = lines.index("]]") + 2 if lines[0].startswith("--[[") else next(
            i for i, each in enumerate(lines) if not each.startswith(("--", "@!")) and each)
        lines.insert(at, "")
    return "\n".join(lines[:at] + [line] + lines[at:])


def main():
    nodes, fields = group.sites(sys.argv[1:])
    groups = group.grouped(fields)
    moved = {f: GROUPS[g] for f, g in groups.items() if g in GROUPS and re.fullmatch(r"[A-Za-z_]\w*", f)}
    edits, left = collections.defaultdict(list), []
    for field in moved:
        for row, role, _ in fields[field]:
            path, line, _, what, _, _, receiver = row[:7]
            start, inner, end, value, stop = (int(n) if n != "-" else None for n in row[7:])
            if what == "read":
                edits[path] += [(start, 0, start, f"{moved[field]}.{field}(", end), (inner, 1, end, ")", 0)]
            elif what == "write" and value is not None:
                edits[path] += [(start, 0, start, f"{moved[field]}.{setter(field)}(", stop), (inner, 1, value, ", ", 0),
                                (stop, 2, stop, ")", 0)]
            else:
                left.append(f"{path}:{line}: {what} {receiver}.{field}")
    for path, changes in edits.items():
        file = group.ROOT / path
        data = file.read_bytes()
        out, at = [], 1
        # At one place, what closes comes before what opens, and an outer access opens
        # before the ones inside it.
        changes = sorted(set(changes), key=lambda c: (c[0], c[1] == 0, -c[4]))
        for start, _, end, text, _ in changes:
            assert start >= at, f"{path}: edits overlap at byte {start}"
            out += [data[at - 1:start - 1], text.encode()]
            at = end
        out.append(data[at - 1:])
        text = b"".join(out).decode()
        for name in sorted(MODULES, reverse=True):
            if any(c[3].startswith(name + ".") for c in changes):
                text = required(text, name)
        file.write_text(text)
    for name, required_as in MODULES.items():
        to = group.ROOT / "src" / (required_as.replace(".", "/") + ".nupp")
        to.write_text(module(name, [f for f in moved if moved[f] == name]))
    print(f"{len(moved)} fields, {sum(len(c) for c in edits.values()) // 2} places in {len(edits)} files")
    print("\n".join(sorted(left)))


main()
