local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local trivia = require("nupp.compiler.syntax.triviaarena")
local graph = require("nupp.compiler.vm.graph")
local units = require("nupp.compiler.pe.units")
local native = require("nupp.compiler.vm.nativegraph")
local fs = require("nupp.compiler.fs")

local regex = require("regex")
local ROOTPATTERN = regex.compile([=[(?s)^@(.*)[/\\]]=])
local ROOT = fs.absolute(assert(ROOTPATTERN:find(debug.getinfo(1, "S").source)?.:get(1)) .. "/..")
local unitoptions = require("helpers.unitoptions")
local M = {}

local function checked(text)
    trivia.installDefault(require("nupp.compiler.syntax.triviaarena.table"))
    local path = ROOT .. "/src/nupp/test/nativegraphswitch.nupp"
    local parsed = parser.parse("module nupp.test.nativegraphswitch\n" .. text, path)
    assert(#parsed.errors == 0, "switch fixture parse")
    local env = environment.new(ROOT, {cache = false, config = {include = {"src"}}})
    local diagnostics = checker.check(parsed, path, env, {})
    local scope = {name = "nupp.test.nativegraphswitch", path = path, parsed = parsed, functions = {}}
    for _, block in ipairs(parsed.root.blocks) do
        for _, stat in ipairs(block.stats) do
            if stat.kind == "localFuncStmt" then
                local kinds = {}
                for index, param in ipairs(stat.body.params) do
                    kinds[index] = param.type.resolvedType.tag
                end
                local owner = {
                    name = stat.name.text,
                    node = stat,
                    body = stat.body,
                    scope = scope,
                    paramKinds = kinds,
                    resultKind = stat.body.signatureType.rets[1].tag,
                    nativeABI = "leaf"
                }
                scope.functions[owner.name] = owner
            end
        end
    end

    return scope.functions, diagnostics
end

local function valid(text)
    local owners, diagnostics = checked(text)
    for _, item in ipairs(diagnostics) do
        assert(item.severity ~= "error", item.code .. ": " .. item.msg)
    end

    local g = units.graph(assert(owners.dispatch), unitoptions.of(assert(owners.dispatch), {abi = "leaf"}), native)
    graph.verify(g)

    return g
end

local function run(g, ...)
    local values, block = {...}, g.blocks[1]
    local steps = 0
    while true do
        steps = steps + 1
        assert(steps < 100, "switch graph did not terminate")
        for at, op in ipairs(block.op) do
            local args, dst = block.args[at], block.dst[at]
            if op == "NativeConstant" then
                values[dst] = assert(tonumber(args[1]))
            elseif op == "NativeBoolean" then
                values[dst] = args[1]
            elseif op == "NativeICmp" then
                assert(args[3] == "==")
                values[dst] = values[args[1]] == values[args[2]]
            else
                error("unexpected switch test operation: " .. op)
            end
        end
        local term = block.term
        if term.kind == "return" then
            return values[term.value]
        end
        local edge = term.kind == "jump" and term.edges[1]
            or term.kind == "branch" and term.edges[values[term.value] and 1 or 2]
        assert(edge, "unexpected switch test terminator")
        local target = g.blocks[edge.target]
        local incoming = {}
        for at, parameter in ipairs(target.params) do
            incoming[at] = {parameter, values[edge.args[at]]}
        end
        for _, pair in ipairs(incoming) do
            values[pair[1]] = pair[2]
        end
        block = target
    end
end

function M.numericCasesMatchAndDefaultInOneGraph()
    local g = valid(
        [[
local function dispatch(code: uint64): uint64
    return switch code do
        case 0 -> 11ULL
        case 2 -> 22ULL
        case 3 -> 33ULL
        else -> 44ULL
    end
end
]]
    )
    assert(run(g, 0) == 11)
    assert(run(g, 2) == 22 and run(g, 3) == 33)
    assert(run(g, 1) == 44 and run(g, 99) == 44)
    local branches = 0
    for _, block in ipairs(g.blocks) do
        if block.term.kind == "branch" then
            branches = branches + 1
        end
    end
    assert(branches == 3, "bounded switch currently lowers to three ordered branches")
end

function M.guardsAndParenthesizedCasesMatchInOrder()
    local guarded = valid(
        [[
local function dispatch(code: uint64, flag: uint64): uint64
    return switch code do
        case 0 where flag == 0ULL -> 11ULL
        case 0 -> 22ULL
        else -> 44ULL
    end
end
]]
    )
    for _, case in ipairs({{0, 0, 11}, {0, 1, 22}, {1, 0, 44}, {1, 1, 44}}) do
        test.eq(run(guarded, case[1], case[2]), case[3])
    end
    local grouped = valid(
        [[
local function dispatch(code: uint64): uint64
    return switch code do
        case (0) -> 11ULL
        else -> 44ULL
    end
end
]]
    )
    assert(run(grouped, 0) == 11 and run(grouped, 1) == 44)
end

return M
