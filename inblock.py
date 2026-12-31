# Lists the type blocks in tests whose source writes a function inside the block: "count file: lines".
# Run from the root of a checkout. A text search, so read each hit before changing it.
import re
import subprocess

files = subprocess.run(["git", "ls-files", "tests"], capture_output=True, text=True).stdout.split("\n")
found = {}
for path in files:
    if not path.endswith((".nupp", ".lua")):
        continue
    try:
        text = open(path, encoding="utf8").read()
    except (OSError, UnicodeDecodeError):
        continue
    block = None
    for number, whole in enumerate(text.split("\n"), 1):
        for line in whole.split("\\n"):
            quoted = re.match(r"^\s*[\"'`](\s*)(.*)$", line)
            plain = re.match(r"^(\s*)(.*)$", line)
            depth, rest = len((quoted or plain)[1]), (quoted or plain)[2]
            if re.match(r"(export |local |const |@\w+ )*(record|struct|interface)\s+\w+", rest):
                block = depth
            elif block is not None:
                if re.match(r"(@\w+ )*function\s+\w+\s*[<(]", rest) and depth > block:
                    found.setdefault(path, []).append(number)
                    block = None
                elif re.match(r"end\b", rest) and depth <= block:
                    block = None
print(sum(map(len, found.values())), "blocks in", len(found), "files")
for path, lines in sorted(found.items(), key=lambda item: (-len(item[1]), item[0])):
    print(len(lines), path + ":", " ".join(map(str, lines)))
