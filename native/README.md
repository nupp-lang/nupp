# Native sources

C sources and headers that the core runtime and its libraries link.

| Directory | What it holds |
| --- | --- |
| `corebridge` | startup transport, I/O, threads and platform calls ([README](corebridge/README.md)) |
| `corec` | foreign-call and edge entry points of the native core |
| `include` | the public headers extensions compile against |
| `crc`, `httpcurl`, `markdown`, `sqlite`, `yaml` | the bundled C libraries and their build files |
| `proofs` | native proofs |
| `opcodes.table` | the opcode table, held equal to the compiler's by `tests/vmopcodetabletest.lua` |

The VM's Nupp declarations and library modules live in [`vm`](../vm/README.md).
The interpreter, heap and native core are Nupp, under `src/nupp/runtime`.
