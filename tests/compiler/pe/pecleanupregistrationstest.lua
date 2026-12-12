-- Cleanup registrations through the partial evaluator: a function a type
-- names as its cleanup is set in the core's registry, under its checked key,
-- by the statement that declares it, and a drop anywhere in the program
-- finds it there. The evaluator builds the module initializer, so it sets
-- every key `functiongraph` sets for the same program: a local function's,
-- an exported function's, whose cell is hoisted, as `nupp.array`'s
-- destructor is, a function stored in a table's and another record's
-- method's; and, in a function, a local function's.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local program = require("nupp.compiler.vm.programgraph")
local corelibrary = require("nupp.compiler.vm.corelibrary")
local recordfactory = require("helpers.recordfactory")
local graph = require("nupp.compiler.vm.graph")
local coreform = require("nupp.compiler.pe.coreform")
local evaluate = require("nupp.compiler.pe.evaluate")
local tagged = require("nupp.compiler.vm.taggedprofile")
local M = {}

local NAME = "pecleanupregistrations"
local PATH = "=" .. NAME .. ".nupp"

local SOURCE = [[
module pecleanupregistrations

local closed: integer = 0

local record Token
    n: integer
end

local function release(takes token: Token): nil
    closed = closed + token.n
end

export function discard(takes token: Token): nil
    closed = closed + token.n * 10
end


local record Closer
    function shut(takes token: Token): nil
        closed = closed + token.n * 1000
    end
end

local tools = {}
function tools.spend(takes token: Token): nil
    closed = closed + token.n * 10000
end

local type Released = affine(Token, release)
local type Discarded = affine(Token, discard)
local type Shut = affine(Token, Closer.shut)
local type Spent = affine(Token, tools.spend)

local function scoped(n: integer): integer
    local function end_(takes token: Token): nil
        closed = closed + token.n * 100000
    end
    do
        local held = @unsafe own.adopt<affine(Token, end_)>(Token(n = n))
    end

    return closed
end

do
    local a = @unsafe own.adopt<Released>(Token(n = 1))
    local b = @unsafe own.adopt<Discarded>(Token(n = 1))
    local d = @unsafe own.adopt<Shut>(Token(n = 1))
    local e = @unsafe own.adopt<Spent>(Token(n = 1))
end

export const result = scoped(1)
]]

local function checked()
    local parsed = parser.parse(SOURCE, PATH)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].msg)
    local env = environment.new(".", {memoryOnly = true, cache = false, nativeCompilerServices = false})
    local diagnostics = checker.check(parsed, PATH, env, {
        moduleName = NAME,
        strict = false,
        lints = {["unused-binding"] = "off"}
    })
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.severity ~= "error", tostring(diagnostic.line) .. ": " .. diagnostic.msg)
    end

    return {name = NAME, path = PATH, parsed = parsed, diagnostics = diagnostics}
end

local input = checked()
local refused = {}
local core = coreform.desugar(input.parsed.root, PATH, refused)
local evaluated = {}
local built = program.compile(
    recordfactory.describe({input}, NAME),
    evaluate.programProfile(core, {module = NAME, path = PATH}, evaluated)
)
local lowered = program.compile(recordfactory.describe({checked()}, NAME), tagged.forVersion(8))

local SET = corelibrary.id("CLEANUP_SET")

-- The registry keys graph `g` sets, each with how many times it sets it.
local function keysSet(g)
    local constant = {}
    for _, block in ipairs(g.blocks) do
        for index, op in ipairs(block.op) do
            if op == "K" then
                constant[block.dst[index]] = g.constants[block.args[index][1] + 1]
            end
        end
    end
    local keys = {}
    for _, block in ipairs(g.blocks) do
        for index, op in ipairs(block.op) do
            local args = block.args[index]
            if op == "LibCall" and args[1] == SET then
                local key = assert(constant[args[2]], "a registration's key is a constant")
                test.eq(key.kind, "str")
                keys[key.value] = (keys[key.value] or 0) + 1
            end
        end
    end

    return keys
end

-- The keys each owner of `complete` sets, by the owner's kind and name.
local function byOwner(complete)
    local out = {}
    for index, owner in ipairs(complete.catalog.owners) do
        if owner.scope.name == NAME then
            local keys = keysSet(complete.graphs[index])
            if next(keys) ~= nil then
                out[owner.kind .. " " .. tostring(owner.name)] = keys
            end
        end
    end

    return out
end

local function moduleOwner(complete)
    for _, owner in ipairs(complete.catalog.owners) do
        if owner.kind == "module" and owner.scope.name == NAME then
            return owner
        end
    end
    error("the program has no module owner")
end

local function suffixes(keys)
    local out = {}
    for key in pairs(keys) do
        out[#out + 1] = key:match("#(.*)$") or key
    end
    table.sort(out)

    return table.concat(out, " ")
end

function M.theEvaluatorBuildsTheInitializerAndTheFunction()
    local owner = moduleOwner(built)
    test.eq(evaluated[owner.id], true, "initializer: " .. tostring(evaluated[owner.id]))
    for _, candidate in ipairs(built.catalog.owners) do
        if candidate.kind == "function" and candidate.name == "scoped" then
            test.eq(evaluated[candidate.id], true, "scoped: " .. tostring(evaluated[candidate.id]))
        end
    end
    for _, g in ipairs(built.graphs) do
        graph.verify(g)
    end
end

function M.theInitializerRegistersEveryDeclaredCleanup()
    local keys = byOwner(built)["module " .. tostring(moduleOwner(built).name)]
    assert(keys ~= nil, "the evaluated initializer registers no cleanup")
    test.eq(suffixes(keys), "Closer.shut discard release tools.spend")
    for key, count in pairs(keys) do
        test.eq(count, 1, key)
    end
end

function M.aNestedLocalFunctionIsRegisteredWhereItIsDeclared()
    local keys = byOwner(built)["function scoped"]
    assert(keys ~= nil, "the evaluated function registers no cleanup")
    test.eq(suffixes(keys), "end_")
end

function M.everyOwnerRegistersWhatFunctiongraphRegisters()
    local expected, actual = byOwner(lowered), byOwner(built)
    assert(next(expected) ~= nil, "functiongraph registers no cleanup")
    for owner, keys in pairs(expected) do
        assert(actual[owner] ~= nil, owner .. " registers nothing through the evaluator")
        for key, count in pairs(keys) do
            test.eq(actual[owner][key], count, owner .. " " .. key)
        end
    end
    for owner, keys in pairs(actual) do
        for key in pairs(keys) do
            assert(expected[owner] and expected[owner][key], owner .. " registers " .. key .. " only when evaluated")
        end
    end
end

return M
