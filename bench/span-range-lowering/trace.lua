-- Diagnostic trace-shape comparison. The VM's IR numbering is deliberately not a
-- test contract; this reports named categories for the LuaJIT build running it.
local bit = require("bit")
local ffi = require("ffi")
local util = require("jit.util")
local vmdef = require("jit.vmdef")

local regex = require("regex")
local HEREPATTERN = regex.compile([[(?s)^@(.*[/\\])]])

local here = assert(HEREPATTERN:find(debug.getinfo(1, "S").source)?.:get(1))
local out = here .. "build/"
package.path = out .. "runtime/?.lua;" .. out .. "runtime/?/init.lua;" .. package.path

local disabled = assert(loadfile(out .. "disabled/kernel.lua"))()
local enabled = assert(loadfile(out .. "enabled/kernel.lua"))()
local matrixDisabled = assert(loadfile(out .. "disabled/matrix.lua"))()
local matrixEnabled = assert(loadfile(out .. "enabled/matrix.lua"))()
local spans = require("bytes.span")
local count, steps, dt = 512, 8, 0.125

local function storage(types)
    local positions = ffi.new(ffi.typeof("$[?]", types.Position), count)
    local velocities = ffi.new(ffi.typeof("$[?]", types.Velocity), count)
    for index = 0, count - 1 do
        velocities[index].x = index % 31 + 0.25
        velocities[index].y = index % 17 - 0.5
    end

    return positions, velocities
end

local function direct(positions, velocities, first, last, repeats, scale)
    assert(positions.count == velocities.count)
    assert(first >= 1 and last <= positions.count and first <= last + 1)
    for _ = 1, repeats do
        for index = first, last do
            local position = positions.pointer[positions.offset + index - 1]
            local velocity = velocities.pointer[velocities.offset + index - 1]
            position.x = velocity.x * scale + velocity.y
            position.y = velocity.y * scale - velocity.x
        end
    end
end

local function opcodeName(ot)
    local opcode = bit.rshift(ot, 8)
    return vmdef.irnames:sub(opcode * 6 + 1, opcode * 6 + 6):trim()
end

local function counts(trace)
    local info = assert(util.traceinfo(trace), "trace disappeared")
    local result = {compare = 0, call = 0, xload = 0, xstore = 0, hload = 0, fload = 0, newref = 0, tdup = 0, tnew = 0,}
    for ref = 1, info.nins - 1 do
        local _, ot = util.traceir(trace, ref)
        local name = opcodeName(ot)
        if name == "LT" or name == "LE" or name == "GT" or name == "GE" then
            result.compare = result.compare + 1
        elseif name:startswith("CALL") then
            result.call = result.call + 1
        elseif name == "XLOAD" then
            result.xload = result.xload + 1
        elseif name == "XSTORE" then
            result.xstore = result.xstore + 1
        elseif name == "HLOAD" then
            result.hload = result.hload + 1
        elseif name == "FLOAD" then
            result.fload = result.fload + 1
        elseif name == "NEWREF" then
            result.newref = result.newref + 1
        elseif name == "TDUP" then
            result.tdup = result.tdup + 1
        elseif name == "TNEW" then
            result.tnew = result.tnew + 1
        end
    end

    return result
end

local function inspect(name, operation, types)
    local positions, velocities = storage(types)
    local writer = spans.writecarray(positions, count)
    local reader = spans.fromcarray(velocities, count)
    local trace

    local function event(what, number, fn)
        if what == "stop" and fn == operation and not trace then
            trace = number
        end
    end

    jit.flush()
    jit.opt.start("hotloop=1", "hotexit=1")
    jit.attach(event, "trace")
    for _ = 1, 8 do
        operation(writer, reader, 1, count, steps, dt)
    end
    jit.attach(event)
    writer:drop()
    assert(trace, "LuaJIT recorded no root trace for " .. name)

    return counts(trace)
end

local rows = {
    {"indexed.range + checked", inspect("checked", disabled.ranged, disabled)},
    {"indexed.range + OPT-6", inspect("OPT-6", enabled.ranged, enabled)},
    {"indexed.range + direct", inspect("direct", direct, enabled)},
}

io.write("trace shape (root loop IR)\n")
io.write("implementation             cmp call xload xstore hload fload\n")
for _, row in ipairs(rows) do
    local value = row[2]
    io.write(
        (
            "%-25s %3d %4d %5d %6d %5d %5d\n"
        ):format(row[1], value.compare, value.call, value.xload, value.xstore, value.hload, value.fload)
    )
end

assert(rows[2][2].xload > 0 and rows[2][2].xstore > 0, "OPT-6 trace contains no external memory operations")
assert(rows[2][2].compare <= rows[1][2].compare, "OPT-6 introduced comparison IR")

local function inspectAcquisition(name, operation)
    local values = ffi.new("float[8]")
    local traces = {}

    local function event(what, number, fn)
        if what == "stop" and fn == operation then
            traces[number] = true
        end
    end

    jit.flush()
    jit.opt.start("hotloop=1", "hotexit=1")
    jit.attach(event, "trace")
    for _ = 1, 12 do
        operation(values, 8, 128)
    end
    jit.attach(event)
    local total = {compare = 0, call = 0, xload = 0, xstore = 0, hload = 0, fload = 0, newref = 0, tdup = 0, tnew = 0,}
    for trace in pairs(traces) do
        for key, value in pairs(counts(trace)) do
            total[key] = total[key] + value
        end
    end
    assert(next(traces), "LuaJIT recorded no acquisition trace for " .. name)

    return total
end

local roots = {
    {"materialized shared root", inspectAcquisition("materialized root", matrixDisabled.sharedRoot)},
    {"virtual shared root", inspectAcquisition("virtual root", matrixEnabled.sharedRoot)},
    {"virtual dirty root", inspectAcquisition("virtual dirty root", matrixEnabled.tecsDirtyRoot)},
}
io.write("\ntrace shape (root acquisition IR)\n")
io.write("implementation             call newref tdup tnew hload fload xload\n")
for _, row in ipairs(roots) do
    local value = row[2]
    io.write(
        (
            "%-25s %4d %6d %4d %4d %5d %5d %5d\n"
        ):format(row[1], value.call, value.newref, value.tdup, value.tnew, value.hload, value.fload, value.xload)
    )
end
for index = 2, #roots do
    local value = roots[index][2]
    assert(
        value.newref == 0 and value.tdup == 0 and value.tnew == 0,
        roots[index][1] .. " trace still allocates a view"
    )
end
