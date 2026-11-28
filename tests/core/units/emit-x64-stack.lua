-- Emit x64 callers that exercise native register, stack and C call boundaries.
local reader = require("nupp.compiler.s0.reader")
local selector = require("nupp.compiler.s0.win64stack")
local destination = assert(arg[1], "output assembly required")
local systemV = arg[2] == "sysv"
assert(systemV or arg[2] == "win64", "expected sysv or win64")

local source = [[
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

if arg[3] == "floating" then
    local kinds = {
        "f64",
        "i64",
        "f32",
        "i64",
        "f64",
        "i64",
        "f64",
        "i64",
        "f64",
        "i64",
        "f64",
        "i64",
        "f64",
        "i64",
        "f64",
        "f64"
    }
    local parameters, operands = {}, {}
    for index, kind in ipairs(kinds) do
        local operand = "v" .. (index - 1)
        parameters[index], operands[index] = operand .. ":" .. kind, operand
    end
    local signature = table.concat(kinds, ", ")
    source = (
        [[
function %%nupp_x64_mixed(%s) -> f64 tail {
    sig0 = (%s) -> f64 system_v
    fn0 = %%checkmixed sig0
block0(%s):
    v16 = call fn0(%s)
    v17 = f64const 0.5
    v18 = fadd.f64 v16, v17
    v19 = fmul.f64 v18, v0
    v20 = fsub.f64 v19, v17
    v21 = fdiv.f64 v20, v0
    v22 = fneg.f64 v21
    return v22
}

function %%nupp_x64_f32(f32) -> f32 tail {
    sig0 = (f32) -> f32 system_v
    fn0 = %%checkf32 sig0
block0(v0:f32):
    v1 = call fn0(v0)
    v2 = fneg.f32 v1
    return v2
}
]]
    ):format(signature, signature, table.concat(parameters, ", "), table.concat(operands, ", "))
else
    assert(arg[3] == nil, "unexpected x64 stack fixture")
end

local functions = reader.read(source)

local output = assert(io.open(destination, "wb"))
assert(output:write(".intel_syntax noprefix\n.text\n"))
for _, fn in ipairs(functions) do
    assert(output:write(selector.select(fn, fn.name, fn.importNames, systemV)))
end
if systemV then
    assert(output:write('.section .note.GNU-stack,"",@progbits\n'))
end
assert(output:close())
