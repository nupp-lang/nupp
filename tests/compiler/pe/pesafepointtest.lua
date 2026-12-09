-- Safepoints in stitched code: it charges the budget and polls where the
-- interpreter's handlers do, because each instruction's code is its handler,
-- and it resumes at any instruction through per-instruction entries. Run in
-- short slices, a task parks at the same pc with the same window and remaining
-- budget as the shipped interpreter at every slice, and resumes from there.
local test = require("assert")
local paths = require("helpers.paths")
local M = {}

-- Loaded at the first case, not with the suite: the harness requires compiler
-- modules the compiler bundle does not carry, and every process that lists or
-- deals the shell cases loads this suite without running it.
local function lazy(load)
    local loaded = nil
    return setmetatable({}, {
        __index = function(_, key)
            loaded = loaded or load()
            return loaded[key]
        end
    })
end

local stitcher = lazy(function()
    return require("nupp.compiler.pe.stitch")
end)
local harness = lazy(function()
    return dofile(paths.tests .. "/compiler/pe/stitchharness.lua")
end)

local function opcode(...)
    return harness.opcode(...)
end

local function encode(...)
    return harness.encode(...)
end

local function quote(...)
    return harness.quote(...)
end

local TRUE, FALSE = 0x7ffb000000000000, 0x7ffa000000000000

local function supported()
    return harness.arm64() and package.config:sub(1, 1) ~= "\\"
end

local function scratch()
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. quote(dir)))
    return dir
end

-- Every run of every program agrees, field by field, slice by slice.
local function agree(stitched, interpreted, label)
    test.eq(#stitched, #interpreted, label .. ": programs")
    for p = 1, #interpreted do
        test.eq(#stitched[p], #interpreted[p], ("%s program %d: slices"):format(label, p))
        for r = 1, #interpreted[p] do
            for f, field in ipairs(harness.FIELDS) do
                test.eq(
                    stitched[p][r][f],
                    interpreted[p][r][f],
                    ("%s program %d slice %d %s"):format(label, p, r, field)
                )
            end
        end
    end
end

local function both(programs, label)
    local s = harness.built()
    local dir = scratch()
    local interpreted = harness.runInterpreted(s, programs, dir)
    local stitched = harness.runStitched(s, programs, dir)
    agree(stitched, interpreted, label)
    os.execute("rm -rf " .. quote(dir))

    return stitched
end

function M.everyStitchedInstructionIsAnEntry()
    -- Stitched code is ARM64. On Windows this built the runtime's units for
    -- 414 s to check entries the ARM64 legs already check.
    if not supported() then
        return
    end
    local s = harness.built()
    local code = encode({
        {op = opcode("Not"), a = 1, b = 0},
        {op = harness.HALT},
        {op = opcode("JmpIfNot"), a = 1, d = -3},
        {op = opcode("Move"), a = 2, b = 1},
        {op = harness.HALT}
    })
    local stitched = stitcher.stitch(s.handles, code, 0, 4, s.dispatch)
    test.eq(stitched.entries[0], stitched.entry)
    test(stitched.entries[2] ~= nil and stitched.entries[3] ~= nil, "each stitched instruction")
    test.eq(stitched.entries[1], nil, "an instruction no template covers")
    test.eq(stitched.entries[4], nil, "an instruction no template covers")
end

-- Entered at each of its instructions in turn, a program runs as the
-- interpreter dispatched there runs it.
function M.stitchedCodeResumesAtAnyInstruction()
    if not supported() then
        return
    end
    local programs = {}
    for _, program in ipairs(harness.generate(11, 12)) do
        for entry = 0, #program.code // 16 - 1 do
            programs[
                #programs + 1
            ] = {
                code = program.code,
                remaining = program.remaining,
                cancelled = program.cancelled,
                status = program.status,
                regs = program.regs,
                entry = entry
            }
        end
    end
    both(programs, "entry")
end

-- A loop that never ends on its own, run one charge at a time: every slice
-- parks at its back edge with the window the iteration left.
function M.aLoopParksAtItsBackEdgeEverySlice()
    if not supported() then
        return
    end
    local regs = {TRUE, FALSE, 0, 0, 0, 0, 0, 0}
    local program = {
        code = encode({
            {op = opcode("Not"), a = 1, b = 1},
            {op = opcode("Move"), a = 2, b = 1},
            {op = opcode("JmpIf"), a = 0, d = -3},
            {op = harness.HALT}
        }),
        remaining = 1,
        cancelled = 0,
        status = 0,
        regs = regs,
        slice = 1
    }
    local stitched = both({program}, "loop")[1]
    test(#stitched > 4, "the loop ran in several slices")
    for r, row in ipairs(stitched) do
        test.eq(row[4], harness.QUANTUM_STATUS, "slice " .. r .. " parked")
        test.eq(row[17], 3, "slice " .. r .. " parked at the back edge")
        test.eq(row[2], 0, "slice " .. r .. " spent its budget")
    end
    test(stitched[1][10] ~= stitched[2][10], "consecutive iterations left different windows")
end

-- Generated programs whose loops run in short slices of one to three charges.
function M.generatedProgramsParkAsTheInterpreterDoes()
    if not supported() then
        return
    end
    local programs = harness.generate(23, 60)
    for p, program in ipairs(programs) do
        program.slice = 1 + p % 3
        program.remaining = program.slice
        program.status, program.cancelled = 0, 0
    end
    local stitched = both(programs, "slices")
    local parked = 0
    for _, rows in ipairs(stitched) do
        if #rows > 1 then
            parked = parked + 1
        end
    end
    test(parked >= 5, "several programs parked and resumed, not " .. parked)
end

return M
