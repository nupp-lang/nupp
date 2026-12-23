-- Emit x64 callers that exercise native register, stack and C call boundaries.
local reader = require("nupp.compiler.s0.reader")
local selector = require("nupp.compiler.s0.win64stack")

local regex = require("regex")
local UNLINKEDPATTERN = regex.compile([[^unlinked_([A-Za-z0-9]+)$]])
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

if arg[3] == "floating" or arg[3] == "indirect" then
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
    local entrySignature = signature
    local entryParameters = table.concat(parameters, ", ")
    local import = "    fn0 = %checkmixed sig0\n"
    local call = "call fn0"
    if arg[3] == "indirect" then
        entrySignature = "i64, " .. signature
        entryParameters = "v23:i64, " .. entryParameters
        import = ""
        call = "call_indirect sig0, v23"
    end
    source = (
        [[
function %%nupp_x64_mixed(%s) -> f64 tail {
    sig0 = (%s) -> f64 system_v
%sblock0(%s):
    v16 = %s(%s)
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
    ):format(entrySignature, signature, import, entryParameters, call, table.concat(operands, ", "))
elseif arg[3] == "collector" then
    source = [[
function %nupp_x64_collector() -> i64 tail {
    sig0 = () -> i64 system_v
    fn0 = %unlinked_collector sig0
block0:
    v0 = call fn0()
    return v0
}
]]
elseif arg[3] == "atomic" then
    source = [[
function %nupp_x64_atomic_load(i64, i64) -> i64 tail {
    sig0 = (i64, i64) -> i64 system_v
    fn0 = %unlinked_atomicload sig0
block0(v0:i64, v1:i64):
    v2 = call fn0(v0, v1)
    return v2
}

function %nupp_x64_atomic_cas(i64, i64, i64, i64) -> i64 tail {
    sig0 = (i64, i64, i64, i64) -> i64 system_v
    fn0 = %unlinked_atomiccas sig0
block0(v0:i64, v1:i64, v2:i64, v3:i64):
    v4 = call fn0(v0, v1, v2, v3)
    return v4
}
]]
elseif arg[3] == "variadic" then
    local kinds = {"f64", "i64"}
    for _ = 1, 9 do
        kinds[#kinds + 1] = "f64"
        kinds[#kinds + 1] = "i64"
    end
    local params, operands = {}, {}
    for index, kind in ipairs(kinds) do
        local value = "v" .. (index - 1)
        params[index], operands[index] = value .. ":" .. kind, value
    end
    local signature = table.concat(kinds, ", ")
    local parameters = table.concat(params, ", ")
    local arguments = table.concat(operands, ", ")
    source = (
        [[
function %%nupp_x64_variadic_direct(%s) -> i64 tail {
    sig0 = (%s) -> i64 system_v
    fn0 = %%checkvariadic sig0
block0(%s):
    v20 = call fn0(%s)
    return v20
}

function %%nupp_x64_variadic_indirect(i64, %s) -> i64 tail {
    sig0 = (%s) -> i64 system_v
block0(v21:i64, %s):
    v20 = call_indirect sig0, v21(%s)
    return v20
}
]]
    ):format(signature, signature, parameters, arguments, signature, signature, parameters, arguments)
elseif arg[3] == "compare" then
    local predicates = {"eq", "ne", "ord", "uno", "lt", "le", "gt", "ge", "ueq", "one", "un", "ltgt"}

    local function compare(kind, integer, width)
        local lines = {
            ("function %%nupp_x64_compare%s(%s, %s) -> i64 tail {"):format(width, kind, kind),
            ("block0(v0:%s, v1:%s):"):format(kind, kind),
            "    v2 = iconst.i64 0",
        }
        local last = 2
        for index, predicate in ipairs(predicates) do
            lines[#lines + 1] = ("    v%d = fcmp %s v0, v1"):format(last + 1, predicate)
            lines[#lines + 1] = ("    v%d = uextend.i64 v%d"):format(last + 2, last + 1)
            lines[#lines + 1] = ("    v%d = iconst.i64 %d"):format(last + 3, index - 1)
            lines[#lines + 1] = ("    v%d = ishl.i64 v%d, v%d"):format(last + 4, last + 2, last + 3)
            lines[#lines + 1] = ("    v%d = bor.i64 v%d, v%d"):format(last + 5, last, last + 4)
            last = last + 5
        end
        lines[#lines + 1] = ("    return v%d"):format(last)
        lines[#lines + 1] = "}"
        lines[#lines + 1] = ("function %%nupp_x64_floatbits%s(%s) -> %s tail {"):format(width, kind, integer)
        lines[#lines + 1] = ("block0(v0:%s):"):format(kind)
        lines[#lines + 1] = ("    v1 = bitcast.%s v0"):format(integer)
        lines[#lines + 1] = "    return v1\n}"
        lines[#lines + 1] = ("function %%nupp_x64_frombits%s(%s) -> %s tail {"):format(width, integer, kind)
        lines[#lines + 1] = ("block0(v0:%s):"):format(integer)
        lines[#lines + 1] = ("    v1 = bitcast.%s v0"):format(kind)
        lines[#lines + 1] = "    return v1\n}"

        return table.concat(lines, "\n")
    end

    source = compare("f32", "i32", "32") .. "\n" .. compare("f64", "i64", "64")
elseif arg[3] == "arithmetic" then
    local functions = {}
    local operations = {"sdiv", "srem", "udiv", "urem", "smulhi", "umulhi"}
    for _, kind in ipairs({"i8", "i16", "i32", "i64"}) do
        for index, operation in ipairs(operations) do
            if index <= 4 or kind == "i64" then
                functions[
                    #functions + 1
                ] = (
                    [[
function %%nupp_x64_%s_%s(%s, %s) -> %s tail {
block0(v0:%s, v1:%s):
    v2 = %s.%s v0, v1
    return v2
}]]
                ):format(operation, kind, kind, kind, kind, kind, kind, operation, kind)
            end
        end
    end
    source = table.concat(functions, "\n")
elseif arg[3] == "conversions" then
    local functions = {}

    local function conversion(operation, from, to)
        functions[
            #functions + 1
        ] = (
            [[
function %%nupp_x64_%s_%s_%s(%s) -> %s tail {
block0(v0:%s):
    v1 = %s.%s v0
    return v1
}]]
        ):format(operation, from, to, from, to, from, operation, to)
    end

    for _, float in ipairs({"f32", "f64"}) do
        for _, integer in ipairs({"i8", "i16", "i32", "i64"}) do
            conversion("fcvt_from_sint", integer, float)
            conversion("fcvt_from_uint", integer, float)
        end
        for _, integer in ipairs({"i32", "i64"}) do
            conversion("fcvt_to_sint_sat", float, integer)
            conversion("fcvt_to_uint_sat", float, integer)
        end
    end
    conversion("fpromote", "f32", "f64")
    conversion("fdemote", "f64", "f32")
    source = table.concat(functions, "\n")
elseif arg[3] == "unary-float" then
    local functions = {}
    for _, kind in ipairs({"f32", "f64"}) do
        for _, operation in ipairs({"fabs", "sqrt", "floor", "ceil"}) do
            functions[
                #functions + 1
            ] = (
                [[
function %%nupp_x64_%s_%s(%s) -> %s tail {
block0(v0:%s):
    v1 = %s.%s v0
    return v1
}]]
            ):format(operation, kind, kind, kind, kind, operation, kind)
        end
    end
    source = table.concat(functions, "\n")
elseif arg[3] == "tail" then
    local function tail(name, indirect)
        local arguments = "v0, v16, v17, v4, v5, v6, v7, v3, v8"
        local target = indirect and "return_call_indirect sig0, v0" or "return_call fn0"
        local import = indirect and "" or "    fn0 = %" .. name .. " sig0\n"

        return (
            [[
function %%%s(i64, i64, i64, i64, i64, i64, i64, i64, f64) -> i64 tail {
    sig0 = (i64, i64, i64, i64, i64, i64, i64, i64, f64) -> i64 tail
%sblock0(v0:i64, v1:i64, v2:i64, v3:i64, v4:i64, v5:i64, v6:i64, v7:i64, v8:f64):
    v9 = iconst.i64 0
    v10 = icmp eq v1, v9
    brif v10, block1(), block2()
block1:
    v13 = bitcast.i64 v8
    v14 = bxor.i64 v13, v2
    return v14
block2:
    v15 = iconst.i64 1
    v16 = isub.i64 v1, v15
    v17 = iadd.i64 v2, v3
    %s(%s)
}]]
        ):format(name, import, target, arguments)
    end

    source = tail("nupp_x64_tail_direct", false) .. "\n" .. tail("nupp_x64_tail_indirect", true)
elseif arg[3] == "tail-overflow" then
    source = [[
function %nupp_x64_tail_overflow(i64) -> i64 tail {
    sig0 = (i64, i64, i64, i64, i64, i64, i64, i64) -> i64 tail
    fn0 = %nupp_x64_tail_wide sig0
block0(v0:i64):
    return_call fn0(v0, v0, v0, v0, v0, v0, v0, v0)
}
function %nupp_x64_tail_wide(i64, i64, i64, i64, i64, i64, i64, i64) -> i64 tail {
block0(v0:i64, v1:i64, v2:i64, v3:i64, v4:i64, v5:i64, v6:i64, v7:i64):
    return v0
}]]
elseif arg[3] == "displacements" then
    local functions = {}
    local offsets = {"+5", "-3", "+2147483647", "-2147483648", "+6442450944", "-6442450944"}
    for index, offset in ipairs(offsets) do
        functions[
            index
        ] = (
            [[
function %%nupp_x64_signed_at_%d(i64, i64) -> i64 tail {
block0(v0:i64, v1:i64):
    istore16 v1, v0%s
    v2 = sload16.i64 v0%s
    return v2
}
function %%nupp_x64_float_at_%d(i64, f64) -> f64 tail {
block0(v0:i64, v1:f64):
    store v1, v0%s
    v2 = load.f64 v0%s
    return v2
}]]
        ):format(index, offset, offset, index, offset, offset)
    end
    source = table.concat(functions, "\n")
else
    assert(arg[3] == nil, "unexpected x64 stack fixture")
end

local functions = reader.read(source)

local output = assert(io.open(destination, "wb"))
assert(output:write(".intel_syntax noprefix\n.text\n"))
for _, fn in ipairs(functions) do
    local imports = fn.importNames
    if arg[3] == "variadic" then
        fn.signatures[1].fixed = 2
    elseif arg[3] == "atomic" or arg[3] == "collector" then
        imports = {fn.importNames[1]}
        fn.importNames[1] = "routine\0" .. assert(UNLINKEDPATTERN:find(imports[1])?.:get(1))
    end
    assert(output:write(selector.select(fn, fn.name, imports, systemV)))
end
if systemV then
    assert(output:write('.section .note.GNU-stack,"",@progbits\n'))
end
assert(output:close())
