-- Emit both allocator variants from the same checked machine function.
-- Run from the repository root with an existing output directory:
--   ./bin/nupp run bench/compare/x64-allocator-ir.lua OUTPUT x86_64-unknown-linux-gnu > OUTPUT/counts.tsv
-- report-x64-allocation.py reads that directory and counts the arena traffic.
local guestbuild = require("nupp.core.guestbuild")
local cleanup = require("nupp.compiler.vm.nativecleanup")
local units = require("nupp.compiler.pe.units")
local nativegraph = require("nupp.compiler.vm.nativegraph")
local service = require("nupp.compiler.vm.nativeservice")
local handlers = require("nupp.compiler.pe.handlers")
local machine = require("nupp.compiler.s0.nativegraph")
local allocate = require("nupp.compiler.s0.allocate")
local selector = require("nupp.compiler.s0.x64select")
local check = require("nupp.compiler.s0.allocationcheck")
local x64target = require("nupp.compiler.s0.x64target")

local output = assert(arg[1], "output directory required")
local triple = assert(arg[2], "x64 target triple required")
local systemV = triple == "x86_64-unknown-linux-gnu"
assert(systemV or triple == "x86_64-pc-windows-msvc", "expected Linux x64 or Win64")
local root = assert(os.getenv("NUPP_COMPILER_ROOT"))

local function snapshot(value)
    if type(value) ~= "table" then
        return value
    end
    local copy = {}
    for key, item in pairs(value) do
        copy[key] = snapshot(item)
    end

    return copy
end

local function equal(left, right)
    if type(left) ~= "table" or type(right) ~= "table" then
        return left == right
    end
    for key, item in pairs(left) do
        if not equal(item, right[key]) then
            return false
        end
    end
    for key in pairs(right) do
        if left[key] == nil then
            return false
        end
    end

    return true
end

local function resolvedGraphs(built, handlerABI)
    local owners = {}
    for _, owner in ipairs(service.owners(built.catalog)) do
        local key = owner.scope.name .. "." .. owner.name
        owner.nativeABI = handlerABI[key] and "handler" or "leaf"
        owners[key] = owner
    end
    local scoped = cleanup.profile(nativegraph)

    return setmetatable({}, {
        __index = function(cache, name)
            local owner = owners[name]
            if owner == nil then
                return nil
            end
            local options = service.options(built.catalog, owner)
            local profile = service.needsCleanup(service.signature(owner, options)) and scoped or nativegraph
            local item = {owner = owner, graph = units.graph(owner, options, profile)}
            rawset(cache, name, item)

            return item
        end
    })
end

local function writeVariants(label, f)
    local original = snapshot(f)
    local baseline
    for _, name in ipairs({"baseline", "packed"}) do
        local target = x64target.allocator(systemV)
        target.reuseSpills = name == "packed"
        assert(target.saveAcrossCalls ~= true, "call preservation must be disabled")
        local allocation = allocate.run(f, target)
        assert(check.run(f, target, allocation), "allocation check failed")
        if baseline then
            for value, location in ipairs(baseline) do
                local packed = allocation.location[value]
                assert(location == packed or (location < 0 and packed < 0), "register decision changed")
            end
        else
            baseline = snapshot(allocation.location)
        end
        local result = selector.run(f, systemV, allocation)
        assert(equal(original, f), "selection changed the checked machine IR")
        local ordinary = {}
        local ordinaryCount = 0
        for value, location in ipairs(allocation.location) do
            if location < 0 and not ordinary[-location] then
                ordinary[-location] = true
                ordinaryCount = ordinaryCount + 1
            end
            assert(allocation.saveSlot[value] == 0, "unexpected call-save slot")
        end
        assert(allocation.spillSlots == ordinaryCount, "spill slot count disagrees with locations")
        local path = output .. "/" .. label .. "-" .. name .. ".bin"
        local file = assert(io.open(path, "wb"))
        assert(file:write(result.bytes))
        assert(file:close())
        print(
            table.concat(
                {label, name, result.frameBytes, #result.bytes, allocation.spillSlots, 0, ordinaryCount, 0},
                "\t"
            )
        )
    end
end

local fixtures, roots, handlerABI = guestbuild.runtimeUnits(root, false)
local built = service.buildUnits(fixtures, roots, handlerABI, triple)
local runtime = resolvedGraphs(built, handlerABI)
local step = assert(runtime[handlers.STEP_MODULE .. ".step"])
local context = built.session.module("nupp.runtime.core.context")
-- The records workload indexes the array and both fields through GetIdx.
for _, name in ipairs({"CallK", "GetIdx"}) do
    local graph = handlers.dispatched(built, name)
    writeVariants(name, machine.compilerGraph(graph, name, step.owner, runtime, context, triple).machine)
end

local charge = assert(runtime["nupp.runtime.core.guestops.charge"])
local lowered = machine.compilerGraph(charge.graph, "charge", charge.owner, runtime, nil, triple)
writeVariants("guestops.charge", lowered.machine)
