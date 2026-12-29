"""Groups what find.nupp lists: `group.py LIST.tsv... [--sites]`.

A field is the checker's when a syntax node carries it and the parser doesn't write it.
An access whose receiver the checker can't type is taken for a node's when no record
but the syntax and its tokens declares a field of that name. Otherwise the receiver's
last word decides, since the compiler names a node, a definition, a binding and a type
differently, and is counted as unsure when it could be either.
"""
import collections
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SOURCE = ROOT / "src/nupp"
FIELD = re.compile(r"^\s+(?:@\w+ )?(?:const )?([A-Za-z_]\w*)\??:\s", re.M)
NODES = set(
    "node stat body functionBody functionNode dynamicNode initNode call callee expr e decl"
    " obj right left rhs headerBlock captureStat block typeNode returned expandedCall"
    " anchor first last n dynamic site initDynamic exprs written markedName".split()
)
OTHERS = set(
    "definition def own entry capture container state rootState t out subject nominal origin"
    " identity calleeT selectedSignature binding tokenDefinition calleeDefinition"
    " targetDefinition callMetadata mutation pointee moduleDefinition token outer ownership"
    " modules now input record".split()
)
# What reading the code says where a receiver's last word doesn't: a file, a receiver, and
# whether it holds a node. `fixedwidth.nupp`'s hold a node or a binding.
READ = {
    ("check/init.nupp", "actual"): True,
    ("check/init.nupp", "value"): True,
    ("check/init.nupp", "declaration"): True,
    ("check/importplan.nupp", "value"): True,
    ("check/imports.nupp", "holder"): True,
    ("check/index.nupp", "target"): True,
    ("check/index.nupp", "(target as any)"): True,
    ("check/index.nupp", "(node as any)"): True,
    ("check/index.nupp", "builtin"): False,
    ("check/pragma.nupp", "target"): True,
    ("check/prefercomptime.nupp", "declaration"): True,
    ("check/fixedwidth.nupp", "target"): True,
    ("check/fixedwidth.nupp", "source"): True,
    ("check/inlining.nupp", "declaration"): True,
    ("check/inlining.nupp", "byDefinition[definition]"): True,
    ("check/functions.nupp", "target"): False,
    ("check/nativeonly.nupp", "target"): False,
    ("check/ownership.nupp", "holder"): False,
    ("compiler/analysis.nupp", "target"): True,
    ("comptime/init.nupp", "value"): True,
    ("comptime/init.nupp", "bound"): False,
    ("syntax/syntaxview.nupp", "item"): False,
    ("vm/coregraphcontracts.nupp", "original"): True,
    ("vm/forwardedexports.nupp", "declared"): True,
    ("vm/graphcalls.nupp", "declared"): True,
    ("vm/inlineexpansion.nupp", "declaration"): True,
    ("vm/inlineexpansion.nupp", "found"): False,
    ("vm/inlineexpansion.nupp", "known"): False,
    ("vm/localrecord.nupp", "declaration"): True,
    ("vm/metadata.nupp", "current"): True,
    ("vm/metadata.nupp", "declaration"): True,
    ("vm/nativeunit.nupp", "receiver"): False,
    ("vm/programgraph.nupp", "declaration"): True,
    ("vm/recordcallables.nupp", "declared"): True,
    ("vm/recordcallables.nupp", "made"): False,
    ("vm/taggedprofile.nupp", "target"): False,
    ("vm/taggedstructs.nupp", "declared"): False,
    ("cli/ownershipaudit.nupp", "owner"): False,
    ("check/aot.nupp", "(callee as any)"): True,
    ("check/aot.nupp", "(base as any)"): True,
    ("check/bindings.nupp", "source"): True,
    ("check/comptimefunction.nupp", "helper"): True,
    ("check/comptimefunction.nupp", "holder"): False,
    ("check/control.nupp", "item"): False,
    ("check/derive.nupp", "holder"): False,
    ("compiler/callfacts.nupp", "value"): True,
    ("project/preludecache.nupp", "value"): False,
    ("project/preludecache.nupp", "recorded"): False,
    ("provider/corerecord.nupp", "spec"): False,
    ("search/uses.nupp", "(holder.definition as Definition)"): False,
    ("lsp/navigate.nupp", "base"): False,
    ("vm/scalartypeof.nupp", "loader"): True,
}
# A token's.
TOKENS = {"trivia"}
SYNTAX = {"src/nupp/compiler/syntax/cst.nupp"}


def declared():
    """The names syntax nodes declare, and those records elsewhere in the compiler do."""
    nodes, others = set(), collections.defaultdict(set)
    for path in (SOURCE / "compiler").rglob("*.nupp"):
        name = str(path.relative_to(ROOT))
        text = path.read_text()
        for block in re.finditer(
            r"^(?:export |local )*(?:record|interface|struct|type) \w+[^\n]*\n(.*?)^(?:end|\})",
            text, re.M | re.S,
        ):
            for field in FIELD.findall(block.group(1)):
                if name in SYNTAX:
                    nodes.add(field)
                else:
                    others[field].add(name)
    return nodes, others


def carrier(path, receiver, what="read"):
    """Whether `receiver` names a node (True), something else (False), or either (None)."""
    if what == "made" and "/syntax/" not in path:
        return False
    for (file, text), held in READ.items():
        if text.replace(" ", "") == receiver and path.endswith("/" + file):
            return held
    text = re.sub(r"\s+as\s+\w+", "", receiver)
    quoted = re.search(r"\"(\w+)\"\)$", text)
    words = re.findall(r"[A-Za-z_]\w*", re.sub(r"\[[^\]]*\]$", "", text))
    word = quoted.group(1) if quoted else words[-1] if words else ""
    return True if word in NODES else False if word in OTHERS else None


def sites(lists):
    """The fields nodes carry and each access of one: its row, its role and whether the
    receiver is surely a node."""
    nodes, others = declared()
    rows = [line.rstrip("\n").split("\t") for path in lists for line in open(path)]
    rows = [r for r in rows if len(r) == 12]
    carried = nodes | {r[4] for r in rows if r[5] == "node"}
    fields = collections.defaultdict(list)
    for row in rows:
        path, _, _, what, field, kind, receiver = row[:7]
        if field not in carried or field in TOKENS:
            continue
        sure = kind == "node" or field not in others
        if not sure:
            names = carrier(path, receiver, what)
            if names is False:
                continue
            sure = names is True
        fields[field].append((row, "write" if what in ("write", "update", "made") else "read", sure))
    return nodes, fields


def grouped(fields):
    """Each field's group."""
    found = {}
    for field, items in fields.items():
        writes = {r[0] for r, role, sure in items if sure and role == "write"}
        reads = {r[0] for r, role, sure in items if sure and role == "read"}
        if any("/syntax/" in p for p in writes):
            found[field] = "syntax"
        elif not all(sure for _, _, sure in items):
            found[field] = "unsure"
        elif not writes:
            found[field] = "never written"
        elif not reads:
            found[field] = "never read"
        elif all("/compiler/check/" in p or "/syntax/" in p for p in reads):
            found[field] = "checker only"
        else:
            found[field] = "read after the checker"
    return found


def main():
    nodes, fields = sites([a for a in sys.argv[1:] if not a.startswith("--")])
    groups = collections.defaultdict(list)
    for field, group in grouped(fields).items():
        groups[group].append(field)
    for group, names in sorted(groups.items(), key=lambda g: -len(g[1])):
        print(f"{group}: {len(names)} fields, {sum(len(fields[n]) for n in names)} places")
        for field in sorted(names):
            count = collections.Counter(role if sure else "unsure" for _, role, sure in fields[field])
            later = {r[0] for r, role, sure in fields[field]
                     if sure and role == "read" and "/compiler/check/" not in r[0] and "/syntax/" not in r[0]}
            print(f"  {field}: {count['write']} writes, {count['read']} reads, {count['unsure']} unsure;"
                  f" read in {len(later)} later files" + ("" if field in nodes else "; not declared"))
            if "--sites" in sys.argv:
                for row, role, sure in fields[field]:
                    print("    ", role if sure else "unsure", *row[:7])


if __name__ == "__main__":
    main()
