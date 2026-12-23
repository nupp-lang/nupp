-- Allocations the tagged graph no longer makes: a `pairs` loop keeps its
-- key as the loop's control rather than a state table, an empty
-- constructor whose value is only read stands for the one frozen empty
-- table (nupp.compiler.vm.emptytables), and a function returning a
-- library call's every result leaves them in the scope's one result pack.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local recordfactory = require("helpers.recordfactory")
local route = require("nupp.compiler.pe.route")
local graph = require("nupp.compiler.vm.graph")
local corelibrary = require("nupp.compiler.vm.corelibrary")
local coreform = require("nupp.compiler.pe.coreform")
local interpret = require("nupp.compiler.pe.interpret")
local graphops = require("helpers.graphops")
local M = {}

local NAME = "peemptytables"
local PATH = "=" .. NAME .. ".nupp"

local SOURCE = [[
local type Node = {
    items: {integer}?,
    names: {[string]: integer}?
}

local function store(t: {integer}): nil
end

-- Read by ipairs: no allocation.
local function listed(node: Node): integer
    local sum: integer = 0
    for _, item in ipairs(node.items or {}) do
        sum = sum + item
    end
    return sum
end

-- Read by `#` and an index: no allocation.
local function counted(node: Node): integer
    local items = node.items or {}
    return #items + (items[1] or 0)
end

-- Read by pairs: neither the empty table nor a state table.
local function keyed(node: Node): integer
    local sum: integer = 0
    for _, value in pairs(node.names or {}) do
        sum = sum + value
    end
    return sum
end

-- Stored into: the table is the function's own.
local function written(node: Node): integer
    local items = node.items or {}
    items[1] = 4
    return items[1]
end

-- Returned: the caller may store into it.
local function returned(node: Node): {integer}
    return node.items or {}
end

-- Passed to a call, which may keep it.
local function passed(node: Node): nil
    store(node.items or {})
end

-- A pairs loop over a table that has entries, with its key reassigned in
-- the body, which does not move the loop on.
local function walked(t: {[string]: integer}): integer
    local sum: integer = 0
    for key, value in pairs(t) do
        sum = sum + value + #key
        key = "x"
    end
    return sum
end

-- Every result of a library call, returned.
local function found(s: string, pattern: string): ...any
    return string.find(s, pattern, 1, true)
end

local a, b = found("hello", "ll")
return listed({items = {1, 2}}) + listed({}) + counted({items = {5}}) + counted({}) + keyed({names = {x = 3}})
    + keyed({}) + written({}) + #returned({}) + walked({ab = 1, c = 2}) + a + b
]]

local function checked(text)
    local parsed = parser.parse(text, PATH)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, PATH, env, {
        moduleName = NAME,
        strict = false,
        lints = {["unused-binding"] = "off", ["unused-assignment"] = "off"}
    })
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", tostring(diagnostic.line) .. ": " .. diagnostic.msg)
    end

    return {name = NAME, path = PATH, parsed = parsed, diagnostics = diagnostics}
end

local input = checked(SOURCE)
local built = program.compile(recordfactory.describe({input}, NAME), route.profile())
local graphs = graphops.named(built, NAME)

-- How many of `g`'s library calls call `id`.
local function calls(g, id)
    local n = 0
    for _, block in ipairs(g.blocks) do
        for at, op in ipairs(block.op) do
            if op == "LibCall" and block.args[at][1] == id then
                n = n + 1
            end
        end
    end

    return n
end

-- base-passes: the fixture's graphs verified before; this holds the new forms to the
-- same.
function M.graphsVerify()
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
end

function M.readOnlyEmptyConstructorsAllocateNothing()
    graphops.hold(graphs, {"NewTable"}, {
        listed = "0",
        counted = "0",
        keyed = "0",
        written = "1",
        returned = "1",
        passed = "1",
        walked = "0"
    })
    local empty = corelibrary.id("EMPTY_TABLE")
    test.eq(calls(graphs.listed, empty), 1)
    test.eq(calls(graphs.counted, empty), 1)
    test.eq(calls(graphs.keyed, empty), 1)
    test.eq(calls(graphs.written, empty), 0)
end

function M.pairsLoopsStepByKey()
    test.eq(calls(graphs.walked, corelibrary.id("NEXT_STEP")), 0)
    test.eq(calls(graphs.walked, corelibrary.id("PAIRS_NEXT")), 1)
end

function M.returnedLibraryResultsFillTheScopePack()
    test.eq(calls(graphs.found, corelibrary.id("STRING_FIND_FILL")), 1)
    test.eq(calls(graphs.found, corelibrary.id("STRING_FIND_ALL")), 0)
end

-- base-passes: the program answered the same before; this holds the new forms to that
-- answer.
function M.interpretationAnswersTheProgram()
    local core = coreform.desugar(input.parsed.root, PATH)
    local state = interpret.instance(core)

    local function run(name, ...)
        return interpret.apply(state, core.byName[name], table.pack(...))[1]
    end

    test.eq(run("listed", {items = {1, 2}}), 3)
    test.eq(run("counted", {}), 0)
    test.eq(run("keyed", {names = {x = 3, y = 4}}), 7)
    test.eq(run("walked", {ab = 1, c = 2}), 6)
end

return M
