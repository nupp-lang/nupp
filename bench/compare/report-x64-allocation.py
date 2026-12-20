#!/usr/bin/env python3
"""Count arena traffic in machine code emitted by x64-allocator-ir.lua."""

import argparse
import csv
import re
import subprocess
import sys
from pathlib import Path


ARENA = re.compile(r"\[[^\]]*\br15\b[^\]]*\]")
COLUMNS = (
    "function", "allocator", "frame_bytes", "code_bytes", "frame_slots", "save_pairs",
    "ordinary_spill_slots", "call_save_slots",
)


def arena_traffic(assembly):
    loads = stores = 0
    for row in assembly.splitlines():
        if not ARENA.search(row):
            continue
        instruction, operands = row.strip().split(maxsplit=1)
        if instruction in {"lea", "nop"}:
            continue
        destination = operands.split(",", 1)[0]
        if instruction.startswith("mov"):
            if ARENA.search(destination):
                stores += 1
            else:
                loads += 1
        elif instruction in {"jmp", "call", "cmp", "test"}:
            loads += 1
        else:
            raise ValueError(f"unclassified arena operand: {row.strip()}")
    return loads, stores


def disassembly(binary, llvm_mc):
    program = [llvm_mc, "--disassemble", "--hex", "--triple=x86_64-unknown-linux-gnu", "--output-asm-variant=1"]
    result = subprocess.run(program, input=binary.hex(), text=True, capture_output=True, check=True)
    if result.stderr:
        raise ValueError(result.stderr.rstrip())
    return result.stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("receipt", type=Path, help="directory with counts.tsv and emitted binary files")
    parser.add_argument("--llvm-mc", default="llvm-mc", help="LLVM machine-code disassembler")
    options = parser.parse_args()
    writer = csv.writer(sys.stdout, delimiter="\t", lineterminator="\n")
    writer.writerow((*COLUMNS, "arena_loads", "arena_stores"))
    with (options.receipt / "counts.tsv").open(newline="") as source:
        for row in csv.reader(source, delimiter="\t"):
            if len(row) != len(COLUMNS):
                raise ValueError(f"unexpected allocator counts row: {row}")
            function, allocator, _, size = row[:4]
            binary = (options.receipt / f"{function}-{allocator}.bin").read_bytes()
            if len(binary) != int(size):
                raise ValueError(f"code size differs for {function}-{allocator}")
            writer.writerow((*row, *arena_traffic(disassembly(binary, options.llvm_mc))))


if __name__ == "__main__":
    main()
