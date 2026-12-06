-- Records and tables through the partial evaluator: each function owner of a
-- checked program is built by the evaluator into the tagged guest graph
-- `functiongraph` builds through the tagged profile, the program compiles and
-- verifies whole, and the allocation-elimination graph passes remove the
-- records that do not escape from the evaluator's output as they do from
-- `functiongraph`'s.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local recordfactory = require("helpers.recordfactory")
local paths = require("helpers.paths")
local tagged = require("nupp.compiler.vm.taggedprofile")
local graph = require("nupp.compiler.vm.graph")
local contracts = require("nupp.compiler.vm.coregraphcontracts")
local semantic = require("nupp.compiler.vm.coregraphverify")
local coreform = require("nupp.compiler.pe.coreform")
local interpret = require("nupp.compiler.pe.interpret")
local evaluate = require("nupp.compiler.pe.evaluate")
local M = {}

local NAME = "perecords"
local PATH = "=" .. NAME .. ".nupp"

local SOURCE = [[
local record Pair
    left: integer
    right: integer

    function sum(self): integer
        return self.left + self.right
    end
end

-- Records each function makes alone, so no other instance can expose their
-- class (localrecord's admission).
local record Point
    x: integer
    y: integer
end

local record Slot
    value: integer
    spare: integer
end

local record CheckedSlot
    value: integer
    spare: integer
end

local record Mark
    seen: integer
    count: integer
end

-- Built, read and dropped: no allocation survives.
local function local_sum(a: integer, b: integer): integer
    local p = Point(x = a, y = b)
    return p.x * 10 + p.y
end

-- An initialized numeric field supplies runtime evidence for the alias store.
local function aliased(a: integer): integer
    local p = Slot(value = a, spare = 0)
    local q = p
    q.spare = q.spare + 8
    return p.spare + q.value
end

-- Arithmetic over a tagged argument can invoke a metamethod. A static
-- parameter type alone cannot remove the record's runtime write check.
local function checked_store(a: integer): integer
    local p = CheckedSlot(value = a, spare = 0)
    local q = p
    q.spare = a * 2
    return p.spare + q.value
end

-- Returned, so it escapes and keeps its allocation.
local function publish(a: integer, b: integer): Pair
    local p = Pair(left = a, right = b)
    p.left = p.left + 1
    return p
end

-- A method call takes the record as its receiver.
local function method(a: integer, b: integer): integer
    local p = Pair(left = a, right = b)
    return p:sum() + publish(a, b):sum()
end

-- Two constructions are two identities.
local function distinct(a: integer): boolean
    local p = Pair(left = a, right = a)
    local q = Pair(left = a, right = a)
    return p == q
end

-- A table keeps its positional and named entries.
local function tables(a: integer): number
    local t = {a, a + 1, x = a}
    t.y = t[1] + t.x
    t[3] = t.y * 2
    return t.y + t[2] + #t
end

-- A test the evaluator decides leaves one arm, and the record one block.
local function chosen(a: integer): integer
    local m = Mark(seen = a, count = 1)
    local limit = 3
    if limit > 2 then
        m.count = m.count + 7
    else
        return type(m) == "table" and 0 or 1
    end
    return m.count + m.seen
end

-- Branches and a loop, which the core loads as any other blocks.
local function pick(a: integer, flag: boolean): integer
    local p = Pair(left = a, right = a + 1)
    if flag then
        return p.left
    end
    return p.right
end

local function stored(n: integer): {Pair}
    local list: {Pair} = {}
    local i: integer = 1
    while i <= n do
        list[i] = Pair(left = i, right = i * i)
        i = i + 1
    end
    return list
end

local flag: integer = pick(1, true) + #stored(3)
if distinct(1) then
    flag = 1
end
return local_sum(2, 3) + aliased(4) + method(1, 2) + tables(5) + chosen(6) + flag
]]

local function checked(text, name, path)
    name, path = name or NAME, path or PATH
    local parsed = parser.parse(text, path)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, path, env, {
        moduleName = name,
        strict = false,
        lints = {["unused-binding"] = "off"}
    })
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", tostring(diagnostic.line) .. ": " .. diagnostic.msg)
    end

    return {name = name, path = path, parsed = parsed, diagnostics = diagnostics}
end

-- The program compiled twice from one checked parse: through the tagged
-- profile alone, and with its function owners built by the evaluator.
local function compiled(text)
    local input = checked(text)
    local core = coreform.desugar(input.parsed.root, PATH)
    local lowered = program.compile(recordfactory.describe({input}, NAME), tagged.forVersion(8))
    local evaluated = {}
    local p = recordfactory.describe({input}, NAME)
    local profile = evaluate.programProfile(core, {module = NAME, path = PATH}, evaluated)
    local built = program.compile(p, profile)

    return {core = core, lowered = lowered, built = built, evaluated = evaluated, catalog = p}
end

local function byName(complete)
    local out = {}
    for index, g in ipairs(complete.graphs) do
        local owner = complete.catalog.owners[index]
        if owner.kind == "function" and owner.scope.name == NAME then
            out[owner.name] = g
        end
    end

    return out
end

local function count(g, op)
    local n = 0
    for _, block in ipairs(g.blocks) do
        for _, name in ipairs(block.op) do
            if name == op then
                n = n + 1
            end
        end
    end

    return n
end

local function size(g)
    local n = 0
    for _, block in ipairs(g.blocks) do
        n = n + #block.op
    end

    return n, #g.blocks
end

local fixture = compiled(SOURCE)

function M.everyFunctionOwnerIsBuiltByTheEvaluator()
    for _, owner in ipairs(fixture.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == NAME then
            test.eq(fixture.evaluated[owner.id], true, owner.name .. ": " .. tostring(fixture.evaluated[owner.id]))
        end
    end
end

function M.evaluatedProgramVerifiesAsTheCoreLoadsIt()
    for _, g in ipairs(fixture.built.graphs) do
        graph.verify(g)
    end
    semantic.semantic(contracts.normalize(fixture.built, 8))
end

function M.nonEscapingRecordsLoseTheirAllocation()
    local built, lowered = byName(fixture.built), byName(fixture.lowered)
    -- What escapes keeps its allocation and what does not loses it. Where
    -- the evaluator decides the test, `chosen`'s record stays in one block
    -- and goes too, where functiongraph's branch keeps it.
    local expected = {
        local_sum = {0, 0},
        aliased = {0, 0},
        checked_store = {1, 1},
        publish = {1, 1},
        method = {1, 1},
        distinct = {2, 2},
        chosen = {0, 1}
    }
    for name, allocations in pairs(expected) do
        test.eq(count(built[name], "NewTable"), allocations[1], name .. " evaluated")
        test.eq(count(lowered[name], "NewTable"), allocations[2], name .. " lowered")
    end
    -- The pass is what removed them: without it the evaluator's graph
    -- allocates the record.
    local input = checked(SOURCE)
    local options = {module = NAME, path = PATH, keepRecords = true}
    local evaluated = {}
    local profile = evaluate.programProfile(coreform.desugar(input.parsed.root, PATH), options, evaluated)
    local kept = program.compile(recordfactory.describe({input}, NAME), profile)
    local owner = program.select(kept.catalog, NAME, "local_sum")
    test.eq(evaluated[owner.id], true)
    test.eq(count(byName(kept).local_sum, "NewTable"), 1)
end

function M.evaluatedGraphsAreNoLargerThanFunctiongraphs()
    local built, lowered = byName(fixture.built), byName(fixture.lowered)
    for name, g in pairs(built) do
        local ops, blocks = size(g)
        local wantOps, wantBlocks = size(lowered[name])
        assert(ops <= wantOps, name .. ": " .. ops .. " ops against " .. wantOps)
        assert(blocks <= wantBlocks, name .. ": " .. blocks .. " blocks against " .. wantBlocks)
    end
end

-- The core guest that runs evaluated records under collection stress
-- (tests/core/catalog-pe-records.nupp, case peRecords) is the evaluator's
-- whole, and its private record is gone.
function M.coreGuestFixtureIsEvaluatedAndLosesItsLocalRecord()
    local path = paths.tests .. "/core/catalog-pe-records.nupp"
    local file = assert(io.open(path, "rb"))
    local text = file:read("a")
    file:close()
    local name = "nupp.core.catalogperecords"
    local input = checked(text, name, path)
    local evaluated = {}
    local core = coreform.desugar(input.parsed.root, path)
    local profile = evaluate.programProfile(core, {module = name, path = path}, evaluated)
    local complete = program.compile(recordfactory.describe({input}, name), profile)
    local functions = 0
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "function" and owner.scope.name == name then
            functions = functions + 1
            test.eq(evaluated[owner.id], true, owner.name .. ": " .. tostring(evaluated[owner.id]))
            if owner.name == "localSum" then
                test.eq(count(complete.graphs[index], "NewTable"), 0)
            end
        end
    end
    assert(functions >= 10, "the fixture's functions")
end

function M.interpretationAnswersTheFixture()
    local state = interpret.instance(fixture.core)

    local function run(name, ...)
        return interpret.apply(state, fixture.core.byName[name], table.pack(...))[1]
    end

    test.eq(run("local_sum", 2, 3), 23)
    test.eq(run("aliased", 4), 12)
    test.eq(run("checked_store", 4), 12)
    test.eq(run("method", 1, 2), 7)
    test.eq(run("distinct", 1), false)
    test.eq(run("tables", 5), 19)
    test.eq(run("chosen", 6), 14)
end

return M
