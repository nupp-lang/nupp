"""Convert the Rust regex crate's test data into a corpus the regex suites read.

    python3 scripts/convert-regex-corpus.py REGEX_CRATE_DIRECTORY \
        > tests/stdlib/regex/rustcorpus.lua

REGEX_CRATE_DIRECTORY is an unpacked `regex` crate, whose `testdata/*.toml`
files hold the cases. Only cases with Nupp's semantics are kept: one pattern,
leftmost-first matching of every non-overlapping match, valid UTF-8 mode and
a search over the whole haystack or a suffix of it. Offsets stay as the
crate writes them, zero-based with exclusive ends.
"""

import pathlib
import sys
import tomllib

VERSION = "1.12.4"


def lua_string(data: bytes) -> str:
    out = ['"']
    for byte in data:
        if byte == 0x22:
            out.append('\\"')
        elif byte == 0x5C:
            out.append("\\\\")
        elif 0x20 <= byte < 0x7F:
            out.append(chr(byte))
        else:
            out.append("\\%03d" % byte)
    out.append('"')
    return "".join(out)


def unescape(text: str) -> bytes:
    """Rust's `unescape`: \\xNN is a byte, other escapes their character."""
    out = bytearray()
    raw = text.encode("utf-8")
    at = 0
    simple = {ord("n"): 10, ord("t"): 9, ord("r"): 13, ord("0"): 0, ord("\\"): 92}
    while at < len(raw):
        byte = raw[at]
        if byte == 0x5C and at + 1 < len(raw):
            marker = raw[at + 1]
            if marker == ord("x") and at + 3 < len(raw) + 1:
                out.append(int(raw[at + 2 : at + 4], 16))
                at += 4
                continue
            if marker in simple:
                out.append(simple[marker])
                at += 2
                continue
        out.append(byte)
        at += 1
    return bytes(out)


def spans(match) -> list:
    if isinstance(match, dict):
        return None
    if match and isinstance(match[0], int):
        return [match[0], match[1]]
    flat = []
    for group in match:
        if group:
            flat += [group[0], group[1]]
        else:
            flat += [-1, -1]
    return flat


def keep(case) -> bool:
    if not isinstance(case["regex"], str):
        return False
    if case.get("match-kind", "leftmost-first") != "leftmost-first":
        return False
    if case.get("search-kind", "leftmost") != "leftmost":
        return False
    if case.get("utf8", True) is False or case.get("anchored", False):
        return False
    if "line-terminator" in case:
        return False
    return True


def main() -> None:
    root = pathlib.Path(sys.argv[1]) / "testdata"
    print("-- Converted by scripts/convert-regex-corpus.py from the test data of")
    print("-- the Rust regex crate " + VERSION + ", (c) The Rust Project Developers,")
    print("-- MIT or Apache-2.0; see notices/rust-regex-LICENSE-MIT.txt. Offsets are")
    print("-- zero-based with exclusive ends; a group that did not take part is -1.")
    print("return {")
    for path in sorted(root.glob("*.toml")):
        # regex-lite is another crate, ASCII-only by design.
        if path.stem == "regex-lite":
            continue
        for case in tomllib.loads(path.read_text()).get("test", []):
            if not keep(case):
                continue
            haystack = case["haystack"]
            data = unescape(haystack) if case.get("unescape") else haystack.encode("utf-8")
            matches = [spans(m) for m in case["matches"]]
            if any(m is None for m in matches):
                continue
            fields = [
                "name = " + lua_string((path.stem + "/" + case["name"]).encode()),
                "regex = " + lua_string(case["regex"].encode("utf-8")),
                "haystack = " + lua_string(data),
            ]
            bounds = case.get("bounds")
            if isinstance(bounds, dict):
                bounds = [bounds["start"], bounds["end"]]
            if bounds is not None:
                if bounds[1] != len(data):
                    continue
                fields.append("start = %d" % bounds[0])
            if case.get("compiles", True) is False:
                fields.append("compiles = false")
            if case.get("unicode", True) is False:
                fields.append("unicode = false")
            if case.get("case-insensitive", False):
                fields.append("ignorecase = true")
            if "match-limit" in case:
                fields.append("limit = %d" % case["match-limit"])
            rendered = ", ".join("{" + ", ".join(str(v) for v in m) + "}" for m in matches)
            fields.append("matches = {" + rendered + "}")
            print("    {" + ", ".join(fields) + "},")
    print("}")


main()
