-- Safepoints in compiled code: graph-stage code charges the budget and polls
-- where the interpreter's handlers do, because it is their graphs composed,
-- and it has written the frame window back before each charge. Run in short
-- slices, a task parks at the same pc with the same window and remaining
-- budget as the shipped interpreter at every slice, and resumes from there:
-- in the code compiled for that instruction, since a function has one graph
-- for each instruction it is entered at, or in the interpreter where the
-- instruction has no handler graph.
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

local harness = lazy(function()
    return dofile(paths.tests .. "/compiler/pe/codeharness.lua")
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
local function agree(compiled, interpreted, label)
    test.eq(#compiled, #interpreted, label .. ": programs")
    for p = 1, #interpreted do
        test.eq(#compiled[p], #interpreted[p], ("%s program %d: slices"):format(label, p))
        for r = 1, #interpreted[p] do
            for f, field in ipairs(harness.FIELDS) do
                test.eq(
                    compiled[p][r][f],
                    interpreted[p][r][f],
                    ("%s program %d slice %d %s"):format(label, p, r, field)
                )
            end
        end
    end
end

-- `programs` as the shipped interpreter runs them and as compiled code
-- does, each run starting in the code compiled for the instruction it
-- starts at. Answers the compiled runs, and how many of them started in
-- compiled code.
local function both(programs, label, options)
    local s = harness.built()
    local dir = scratch()
    local interpreted = harness.runInterpreted(s, programs, dir)
    local started = 0
    local compiled = harness.runCompiled(s, programs, dir, function(program, entry)
        local code = harness.compiled(s, {code = program.code, entry = entry}, options)
        started = started + (code and 1 or 0)
        return code
    end)
    agree(compiled, interpreted, label)
    os.execute("rm -rf " .. quote(dir))

    return compiled, started
end

-- Entered at each of its instructions in turn, a program runs as the
-- interpreter dispatched there runs it.
function M.compiledCodeIsEnteredAtAnyInstruction()
    -- Compiled code is ARM64. On Windows this built the runtime's units for
    -- 414 s to check entries the ARM64 legs already check.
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
    local _, started = both(programs, "entry")
    test(started > #programs // 2, "most entries have compiled code, not " .. started .. " of " .. #programs)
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
    for _, options in ipairs({false, {speculate = true}}) do
        local label = options and "speculating loop" or "loop"
        local compiled = both({program}, label, options or nil)[1]
        test(#compiled > 4, label .. ": the loop ran in several slices")
        for r, row in ipairs(compiled) do
            test.eq(row[4], harness.QUANTUM_STATUS, label .. ": slice " .. r .. " parked")
            test.eq(row[17], 3, label .. ": slice " .. r .. " parked at the back edge")
            test.eq(row[2], 0, label .. ": slice " .. r .. " spent its budget")
        end
        test(compiled[1][10] ~= compiled[2][10], label .. ": consecutive iterations left different windows")
    end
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
    local compiled = both(programs, "slices")
    local parked = 0
    for _, rows in ipairs(compiled) do
        if #rows > 1 then
            parked = parked + 1
        end
    end
    test(parked >= 5, "several programs parked and resumed, not " .. parked)
    both(programs, "speculating slices", {speculate = true})
end

return M
