# Records at suspension, checkpoint and debugger inspection

A scalar-replaced record is built again before a coroutine yields while it is
live (`recordflow.prove` places the boundary at the yield pack). The
suspended frame, its continuation and a checkpoint of it then hold the one
concrete record, and every alias refers to it.

[catalog-record-suspension](../../../tests/core/catalog-record-suspension.nupp)
inspects a suspended thread's checkpoint, finds the record with its
pre-yield fields, restores it and resumes it to the same identity.
[catalog-record-steps](../../../tests/core/catalog-record-steps.nupp) steps
the thread one instruction at a time and continues each step from a
restored copy of its checkpoint, on the path that stays scalar and on the
path that yields. The instruction budget stops before a charged operation
runs, so the copy runs that operation once. The initializer's side effect
counts once per run, the yield gives its value once, and the record at the
yield has its pre-yield fields.

Inside the scalar range itself a pause can fall on a branch or a loop edge.
That checkpoint holds the scalar fields, not a record. An executable
checkpoint restores only under the same code digest (`plaincodec`'s
"function/compiler digest changed"), so the restored frame runs the same
scalar code and needs no record. Recovering a record at such a pause for a
different body is the recovery-recipe work.

The native core's debugger interface, `debug.getinfo`, reads no local
values. A call to it is not inert, so it never falls inside the scalar
range: the record is concrete before it, as in the stepped fixture's
yielding path. The checkpoint description is the interface that reads a
frame's values, and the fixture inspects it at the yield.
