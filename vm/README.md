# VM modules

The compiler checks each VM service through its ordinary Nupp module.
`src/nupp/vm.nupp` exports the supervisor's `spawn` function. The modules in
`src/nupp/vm/` import the providers that implement the clock, files, network,
process and snapshot services. The compiler carries those sources for projects
outside this checkout.

The VM loads its array, buffer, suspension and math implementations from
`vm/lib` ahead of the portable sources. Task scopes and generators use the
implementations in `src/nupp`.

| Where | What |
| --- | --- |
| `src/nupp/runtime/vm` | the heap, collector, value layout and the declarations the runtime is checked against |
| `src/nupp/runtime/core` | the native core: image loading, the interpreter step function, guest services and foreign calls |
| `native/corebridge`, `native/corec` | the C startup transport and platform calls |
