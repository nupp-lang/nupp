-- The native lowering refuses a function with no requested ABI, a call
-- whose declaration carries no contract, and a function, callee or statement
-- that is not what was checked. The handlers lowered here are
-- tests/fixtures/nativerefusal, which uses the runtime's own declarations.
local HERE = assert(debug.getinfo(1, "S").source:match("^@(.*)[/\\]"))
local ROOT = HERE .. "/.."
local FIXTURE = "tests/fixtures/nativerefusal"
local MODULE = "nupp.test.refusal"
local HELPERS = "nupp.runtime.vm.refusalhelpers"
local parser = require("nupp.compiler.syntax.parser")
local checker = require("nupp.compiler.check")
local environment = require("nupp.compiler.project.env")
local trivia = require("nupp.compiler.syntax.triviaarena")
local provider = require("nupp.compiler.syntax.triviaarena.table")
local graph = require("nupp.compiler.vm.graph")
local nativegraph = require("nupp.compiler.vm.nativegraph")
local M = {}

local function read(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("*a")
    file:close()
    return text
end

-- The fixture's functions as the lowering takes them, each export a handler
-- and `noteSlow` a support function, and the options that admit its helper
-- module.
local function checked()
    trivia.installDefault(provider)
    local path = ROOT .. "/" .. FIXTURE .. "/nupp/test/refusal.nupp"
    local env = environment.new(ROOT, {cache = false, config = {include = {"src", FIXTURE}}})
    local parsed = parser.parse(read(path), path)
    assert(#parsed.errors == 0, "refusal fixture did not parse")
    for _, diagnostic in ipairs(checker.check(parsed, path, env, {})) do
        assert(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.msg)
    end
    assert(parsed.declaredModuleName == MODULE, "checked fixture module identity")
    local scope = {name = MODULE, path = path, functions = {}}
    for _, block in ipairs(parsed.root.blocks) do
        for _, stat in ipairs(block.stats) do
            local node = stat.kind == "exportStmt" and stat.stat or stat
            if node and (node.kind == "funcStmt" or node.kind == "localFuncStmt") then
                local body = node.body
                local name = node.kind == "funcStmt" and node.name.base.text or node.name.text
                local kinds = {}
                for index, parameter in ipairs(body.params) do
                    kinds[index] = parameter.type.resolvedType.tag
                end
                scope.functions[
                    name
                ] = {
                    name = name,
                    node = node,
                    body = body,
                    scope = scope,
                    paramKinds = kinds,
                    resultKind = body.signatureType.rets[1].tag,
                    nativeABI = node.kind == "funcStmt" and "handler" or "support"
                }
            end
        end
    end

    return scope.functions, {modules = {[MODULE] = scope}, helperModules = {[HELPERS] = "nupp_rt_"}}
end

local function refuses(fn, options, message)
    local ok, raised = pcall(nativegraph.compile, fn, options)
    assert(not ok and tostring(raised):find(message, 1, true), tostring(raised))
end

local function count(g, wanted)
    local found = 0
    for _, block in ipairs(g.blocks) do
        for _, op in ipairs(block.op) do
            if op == wanted then
                found = found + 1
            end
        end
    end

    return found
end

function M.aCheckedFunctionNeedsAnExplicitNativeABI()
    local functions, options = checked()
    local fn = functions.Load
    graph.verify(nativegraph.compile(fn, options))
    fn.nativeABI = nil
    assert(nativegraph.admits(fn), "a checked owner is independent of its ABI request")
    refuses(fn, options, "explicit native ABI required")
    fn.nativeABI = "invalid"
    refuses(fn, options, "explicit native ABI required")
end

function M.aProgramLoadNeedsItsDeclaredContract()
    local functions, options = checked()
    local fn = functions.Load
    local call = fn.body.body.stats[1].exprs[1]
    assert(call.kind == "call" and call.obj.name.text == "readByte")
    local definition = call.obj.name.definition
    local annotations = definition.annotations
    assert(#annotations == 1 and annotations[1].name == "vmProgramLoad")
    definition.annotations = {}
    refuses(fn, options, "program load readByte has no declared contract")
    definition.annotations = annotations
    local g = nativegraph.compile(fn, options)
    graph.verify(g)
    assert(count(g, "ProgramLoad") == 2, "the fixture's two loads were not lowered as program loads")
end

function M.aHelperCallNeedsItsDeclaredEffects()
    local functions, options = checked()
    local fn = functions.Note
    local call = fn.body.body.stats[2].expr
    assert(call.kind == "call" and call.obj.name.text == "note")
    local definition = call.obj.name.definition
    local annotations = definition.annotations
    assert(#annotations == 1 and annotations[1].name == "vmHelperEffects")
    definition.annotations = {}
    refuses(fn, options, "helper note has no declared effects")
    definition.annotations = annotations
    local g = nativegraph.compile(fn, options)
    graph.verify(g)
    assert(count(g, "NativeHelperCall") == 1)
    options.helperModules = {}
    assert(not pcall(nativegraph.compile, fn, options), "unadmitted helper bypassed the frontend")
end

function M.aFunctionKeepsItsCheckedParameterKinds()
    local functions, options = checked()
    for _, case in ipairs({{"Load", 1}, {"noteSlow", 2}}) do
        local fn = functions[case[1]]
        graph.verify(nativegraph.compile(fn, options))
        local kind = fn.paramKinds[case[2]]
        assert(kind == "voidptr")
        fn.paramKinds[case[2]] = "uint64"
        refuses(fn, options, "checked native parameter kind")
        fn.paramKinds[case[2]] = kind
        graph.verify(nativegraph.compile(fn, options))
    end
end

function M.aCalleeIsItsCheckedDeclarationWithItsCheckedKinds()
    local functions, options = checked()
    local fn, callee = functions.Transfer, functions.noteSlow
    local g = nativegraph.compile(fn, options)
    graph.verify(g)
    local term = g.blocks[1].term
    assert(term.kind == "nativeTail" and term.callee.name == "noteSlow")
    callee.paramKinds[3] = "int64"
    refuses(fn, options, "call parameter kind differs from its contract")
    callee.paramKinds[3] = "uint64"
    local definition = callee.node.name.definition
    callee.node.name.definition = {}
    refuses(fn, options, "composed call must name its checked declaration")
    callee.node.name.definition = definition
    graph.verify(nativegraph.compile(fn, options))
end

function M.aStatementTheLoweringDoesNotKnowIsRefused()
    local functions, options = checked()
    for _, name in ipairs({"Load", "noteSlow"}) do
        local fn = functions[name]
        local stat = fn.body.body.stats[1]
        local kind = stat.kind
        stat.kind = "unsupportedCheckedStmt"
        refuses(fn, options, "unsupported checked statement unsupportedCheckedStmt")
        stat.kind = kind
        graph.verify(nativegraph.compile(fn, options))
    end
end

return M
