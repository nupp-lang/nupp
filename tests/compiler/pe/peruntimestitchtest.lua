-- Run-time stitching (partial-evaluation compiler, Decision 11): the bundle
-- runtime carries the per-opcode code templates built from the step function
-- and a table of the runtime functions they call, and the runtime's typed
-- stitcher (nupp.runtime.core.stitcher), run on the bridge as a runtime unit
-- (runtimestitch/nupp/core/runtimestitchunits.nupp), makes from that table
-- the same words the compiler-process stitcher and `place` do, veneers
-- included, on generated programs.
local test = require("assert")
local paths = require("helpers.paths")
local runner = require("nupp.core.unitrunner")
local sharedcache = require("nupp.core.sharedcache")
local fs = require("nupp.compiler.fs")
local guestbuild = require("nupp.core.guestbuild")
local producer = require("nupp.core.guestprogramproducer")
local arm = require("nupp.compiler.s0.arm64")
local codetemplate = require("nupp.compiler.pe.codetemplate")
local loader = require("nupp.compiler.pe.templateloader")
local stitcher = require("nupp.compiler.pe.stitch")
local context = require("nupp.runtime.core.context")
local harness = dofile(paths.tests .. "/compiler/pe/stitchharness.lua")
local M = {}

local opcode, quote = harness.opcode, harness.quote
local CASE = "boolean"
local SCRATCH = 1048576
local TEMPLATED = {"Move", "Nil", "Not", "Jmp", "JmpIf", "JmpIfNot", "GetCell"}
local HEAD_WORDS = 16
-- runtimestitchunits.nupp's answer per case that differs.
local CASE_UNIT, LENGTH, FRAME = 1 << 32, 1000000, 2000000

local held

-- The bundle for CASE, its linked code and where its table is, and the
-- templates it carries, published as the compiler-process stitcher takes
-- them.
local function bundle()
    if held then
        return held
    end
    local cache = sharedcache.directory("kernels")
    local source = guestbuild.guest(CASE, "normal", cache, false)
    local output = producer.selectUnits(CASE, "normal", tostring(SCRATCH), cache)
    local callees = {}
    for _, name in ipairs(source.templates.callees) do
        callees[name] = true
    end
    local handles = {}
    for op, t in pairs(source.templates.templates) do
        handles[op] = loader.loadCode(t, {opcode = op, callees = callees})
    end
    held = {source = source, output = output, handles = handles}

    return held
end

-- The table as the bundle's code carries it.
local function carried(b)
    local at = assert(b.output.templatesAt, "the bundle carries no templates")
    return table.move(b.output.words, at + 1, at + #b.source.templates.words, 1, {})
end

function M.theBundleCarriesTheTemplatesAndTheirCallees()
    local b = bundle()
    local packed, names = b.source.templates.words, b.source.templates.callees
    local table_ = carried(b)
    local at = b.output.templatesAt
    test.eq(table_[1], codetemplate.TABLE_FORMAT)
    test.eq(table_[2], #names)
    for _, name in ipairs(TEMPLATED) do
        test(table_[3 + opcode(name)] ~= 0, name .. " has a template")
    end
    test(#b.source.templates.templates[opcode("Jmp")].continuations >= 2, "Jmp has its continuations")
    local dynamic = false
    for _, c in ipairs(b.source.templates.templates[opcode("Jmp")].continuations) do
        dynamic = dynamic or c.dynamic == true
    end
    test(dynamic, "Jmp resumes the frame a finalizer starts through a dynamic continuation")
    for i = 1, #packed do
        local slot = i - 1 - codetemplate.TABLE_CALLEES
        if slot >= 0 and slot < #names then
            -- Each callee's code, after the table, as the link placed it.
            local offset = table_[i]
            test(
                offset >= #packed * 4 and offset % 4 == 0 and at + offset // 4 < #b.output.words,
                names[slot + 1] .. " is linked after the table"
            )
        else
            test.eq(table_[i], packed[i], "table word " .. i)
        end
    end
    -- Every module's context is given the table's address.
    local found = 0
    for i = 1, at do
        local word = b.output.words[i]
        if word & 0x9f00001f == 0x10000010 and b.output.words[i + 1] == arm.str(8, 16, 19, context.TEMPLATES) then
            local imm = ((word >> 29) & 3) | (((word >> 5) & 0x7ffff) << 2)
            test.eq(i - 1 + imm // 4, at, "the context's table is the bundle's")
            found = found + 1
        end
    end
    test(found >= 1, "the entry stores the table in the context")
end

-- Deterministic programs over the templated opcodes, Jmp among them, with
-- exits to instructions no template covers.
local function programs(seed, count)
    local x = seed

    local function rand(n)
        x = (x * 1103515245 + 12345) % 2147483648
        return x % n
    end

    local out = {}
    for p = 1, count do
        local n = 3 + rand(24)
        local program = {}
        for i = 0, n - 2 do
            local pick = rand(#TEMPLATED + 1)
            if pick == #TEMPLATED then
                program[#program + 1] = {op = harness.HALT}
            else
                local name = TEMPLATED[pick + 1]
                local ins = {op = opcode(name), a = rand(8), b = rand(8)}
                if name:sub(1, 3) == "Jmp" then
                    ins.d = rand(n) - (i + 1)
                end
                program[#program + 1] = ins
            end
        end
        program[#program + 1] = {op = harness.HALT}
        -- Some stitch only part of the program, so they leave for
        -- instructions outside it.
        local first, last = 0, n - 1
        if rand(3) == 0 then
            first = rand(n)
            last = first + rand(n - first)
        end
        out[p] = {code = harness.encode(program), first = first, last = last}
    end

    return out
end

local function words32(values)
    local parts = {}
    for i, v in ipairs(values) do
        parts[i] = string.char(v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >> 24) & 255)
    end
    local text = table.concat(parts)

    return text .. string.rep("\0", -#text % 8)
end

-- One case of the unit's input: `table_` with `code` stitched from `first`
-- to `last`, placed at `codeAt` with instruction 0 at `bytecodeAt` and the
-- callees counted from `calleeBase`, expected to make `expected` (nil when
-- the stitcher should refuse) needing `frameBytes` of arena frame. `limits`,
-- when given, is `{capacity, workWords}` for the stitcher's buffers.
local function case(table_, code, first, last, codeAt, bytecodeAt, calleeBase, expected, frameBytes, limits)
    local head = {
        #table_,
        #code,
        first,
        last,
        context.DISPATCH_TABLE,
        codeAt,
        bytecodeAt,
        calleeBase,
        #(expected or {}),
        frameBytes or 0,
        limits and limits[1] or 0,
        limits and limits[2] or 0
    }
    for i = #head + 1, HEAD_WORDS do
        head[i] = 0
    end

    return harness.words(head) .. words32(table_) .. code .. string.rep("\0", -#code % 8) .. words32(expected or {})
end

local function unit(dir)
    local built = runner.build(
        {
            {
                moduleName = "nupp.core.runtimestitchunits",
                path = paths.root .. "/tests/compiler/pe/runtimestitch/nupp/core/runtimestitchunits.nupp",
                include = "tests/compiler/pe/runtimestitch"
            },
            {
                moduleName = "nupp.core.unitentry",
                path = paths.root .. "/tests/core/units/nupp/core/unitentry.nupp",
                include = "tests/core/units"
            }
        },
        {{"nupp.core.runtimestitchunits", "run", 1, "input"}},
        "normal",
        sharedcache.directory("kernels")
    )
    local path = dir .. "/runtimestitch.bundle"
    harness.write(path, built.bundle)

    return path
end

-- The unit's answer for `cases`: its entry, the first, is lent them.
local function answer(path, cases)
    harness.write(path .. ".in", harness.words({0, #cases}) .. table.concat(cases))
    local status, text = harness.shellRun(
        ("%s %s %s %s"):format(quote(harness.bridge()), quote(path), quote(path .. ".in"), quote(path .. ".out"))
    )
    test(status == 0, "the unit on the bridge: " .. text)
    local out = harness.unwords(harness.source(path .. ".out"))
    test.eq(out[2], 0, "the unit raised")

    return out[1]
end

local function describe(value)
    if value == 0 then
        return "the same code"
    end
    local c, detail = value // CASE_UNIT, value % CASE_UNIT
    if detail >= FRAME then
        return ("case %d reported %d frame bytes"):format(c, detail - FRAME)
    end
    if detail >= LENGTH then
        return ("case %d made %d words"):format(c, detail - LENGTH)
    end

    return ("case %d differs at word %d"):format(c, detail)
end

function M.runTimeStitchingMatchesTheCompilerProcessStitcher()
    if not harness.arm64() or package.config:sub(1, 1) == "\\" then
        return
    end
    local b = bundle()
    local table_ = carried(b)
    local names = b.source.templates.callees
    local dir = os.tmpname()
    os.remove(dir)
    assert(fs.mkdir(dir))
    local path = unit(dir)
    -- The bundle's own callee offsets, counted from where its table is, and
    -- the code placed near them, past `bl` range of all of them, and with
    -- half of them moved out of range.
    local bundleBase = 0x10000000
    local moved = table.move(table_, 1, #table_, 1, {})
    for i = 1, #names do
        if i % 2 == 0 then
            moved[codetemplate.TABLE_CALLEES + i] = (0x9000000 + i * 0x1000) & 0xffffffff
        end
    end
    local placements = {
        {table_, bundleBase, bundleBase + 0x200000},
        {table_, 0, 0x60000000},
        {moved, bundleBase, bundleBase + 0x100000}
    }
    local cases, veneered = {}, 0
    for _, program in ipairs(programs(7, 40)) do
        for _, placement in ipairs(placements) do
            local carriedTable, calleeBase, codeAt = placement[1], placement[2], placement[3]
            local s = stitcher.stitch(b.handles, program.code, program.first, program.last, context.DISPATCH_TABLE)
            local bytecodeAt = codeAt + 0x80000
            local symbols = {}
            for i, name in ipairs(names) do
                local offset = carriedTable[codetemplate.TABLE_CALLEES + i]
                if offset >= 1 << 31 then
                    offset = offset - (1 << 32)
                end
                symbols[name] = calleeBase + offset
            end
            local placed = stitcher.place(s, codeAt, bytecodeAt, symbols)
            if #placed > #s.words then
                veneered = veneered + 1
            end
            cases[
                #cases + 1
            ] = case(
                carriedTable,
                program.code,
                program.first,
                program.last,
                codeAt,
                bytecodeAt,
                calleeBase,
                placed,
                s.frameBytes
            )
        end
    end
    test(veneered > 0, "some calls go through veneers")
    test.eq(describe(answer(path, cases)), "the same code")
    -- An exit reaches its instruction four gigabytes either way, so code a
    -- gigabyte from its bytecode, as run-time code may be mapped, is made the
    -- same, and code farther is refused.
    local program = programs(3, 1)[1]
    local count = #program.code // 16
    local s = stitcher.stitch(b.handles, program.code, 0, count - 1, context.DISPATCH_TABLE)
    test(#s.exits > 0, "the program leaves through an exit")
    local near = {}
    for i, name in ipairs(names) do
        near[name] = table_[codetemplate.TABLE_CALLEES + i]
    end
    local far = stitcher.place(s, 0x100000, 0x40000000, near)
    local refused = {
        case(table_, program.code, 0, count - 1, 0x100000, 0x40000000, 0, far, s.frameBytes),
        case(table_, program.code, 0, count - 1, 0x100000, 0x140000000, 0, nil)
    }
    -- A `last` past the bytecode is refused, and so are buffers one word too
    -- small: the code's, the work buffer's head, and its exit list with no
    -- room left.
    local placed = stitcher.place(s, 0x100000, 0x180000, near)
    local head = 2 * count + #names
    refused[#refused + 1] = case(table_, program.code, 0, count, 0x100000, 0x180000, 0, nil)
    for _, limits in ipairs({{#placed - 1, 0}, {0, head - 1}, {0, head}}) do
        refused[#refused + 1] = case(table_, program.code, 0, count - 1, 0x100000, 0x180000, 0, nil, 0, limits)
    end
    -- With room to spare, the same program makes its code.
    refused[#refused + 1] = case(table_, program.code, 0, count - 1, 0x100000, 0x180000, 0, placed, s.frameBytes, {
        #placed,
        head + #s.exits
    })
    test.eq(describe(answer(path, refused)), "the same code")
    for _, name in ipairs({"runtimestitch.bundle", "runtimestitch.bundle.in", "runtimestitch.bundle.out"}) do
        os.remove(dir .. "/" .. name)
    end
    os.remove(dir)
end

return M
