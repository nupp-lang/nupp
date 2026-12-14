# VM declarations and modules

The VM supplies some modules natively and implements a few standard ones
itself. Their Nupp sources live here.

| Directory | What it holds |
| --- | --- |
| `decls` | declarations of the `nupp.vm.*` primitives and the other modules the runtime answers natively |
| `lib` | the VM's own spelling of standard modules, such as `nupp.tasks` and `nupp.generator`, which replace the portable ones when a program runs on the VM |

The compiler carries `decls` as `nupp/compiler/vmdecls` (`nupp.lua`) and puts
both directories in front of the search roots when it checks or lowers a VM
module (`src/nupp/compiler/runtime/init.nupp`,
`src/nupp/tools/vm/project.nupp`).

The rest of the runtime is elsewhere:

| Where | What |
| --- | --- |
| `src/nupp/runtime/vm` | the heap, collector, value layout and the declarations the runtime is checked against |
| `src/nupp/runtime/core` | the native core: image loading, the interpreter step function, guest services and foreign calls |
| `native/corebridge`, `native/corec` | the C startup transport and platform calls |
| `native/opcodes.table` | the opcode table, held equal to the compiler's by `tests/vmopcodetabletest.lua` |
