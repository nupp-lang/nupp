-- Emit a caller and a callee with eight word arguments, a large local slot,
-- and a call into C. Both x64 conventions cross the native stack boundary.
local reader = require("nupp.compiler.s0.reader")
local selector = require("nupp.compiler.s0.win64stack")
local destination = assert(arg[1], "output assembly required")
local systemV = arg[2] == "sysv"
assert(systemV or arg[2] == "win64", "expected sysv or win64")

local functions = reader.read(
    [[
function %nupp_x64_stack_entry(i64, i64, i64, i64, i64, i64, i64, i64) -> i64 tail {
    sig0 = (i64, i64, i64, i64, i64, i64, i64, i64) -> i64 tail
    fn0 = %nupp_x64_stack_callee sig0
    ss0 = explicit_slot 8192, align = 16
block0(v0:i64, v1:i64, v2:i64, v3:i64, v4:i64, v5:i64, v6:i64, v7:i64):
    v8 = stack_addr.i64 ss0
    store v7, v8
    v9 = call fn0(v0, v1, v2, v3, v4, v5, v6, v7)
    v10 = load.i64 v8
    v11 = iadd.i64 v9, v10
    return v11
}

function %nupp_x64_stack_callee(i64, i64, i64, i64, i64, i64, i64, i64) -> i64 tail {
    sig0 = (i64, i64, i64, i64, i64, i64, i64, i64) -> i64 system_v
    fn0 = %checkarguments sig0
block0(v0:i64, v1:i64, v2:i64, v3:i64, v4:i64, v5:i64, v6:i64, v7:i64):
    v8 = call fn0(v0, v1, v2, v3, v4, v5, v6, v7)
    return v8
}
]]
)

local output = assert(io.open(destination, "wb"))
assert(output:write(".intel_syntax noprefix\n.text\n"))
for _, fn in ipairs(functions) do
    assert(output:write(selector.select(fn, fn.name, fn.importNames, systemV)))
end
if systemV then
    assert(output:write('.section .note.GNU-stack,"",@progbits\n'))
end
assert(output:close())
