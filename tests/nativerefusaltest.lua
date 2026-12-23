-- The native lowering refuses a function with no requested ABI, a call
-- whose declaration carries no contract, and a function, callee or statement
-- that is not what was checked. The handlers lowered here are
-- tests/fixtures/nativerefusal, which uses the runtime's own declarations.
local regex = require("regex")
local HEREPATTERN = regex.compile([=[(?s)^@(.*)[/\\]]=])

local HERE = assert(HEREPATTERN:find(debug.getinfo(1, "S").source)?.:get(1))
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
local units = require("nupp.compiler.pe.units")
local nativegraph = require("nupp.compiler.vm.nativegraph")
local unitoptions = require("helpers.unitoptions")
local M = {}

local function read(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("*a")
    file:close()
    return text
end

-- The fixture's functions as the lowering takes them, each export a handler
-- and `later` a leaf function, and the options that admit its helper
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
    local scope = {name = MODULE, path = path, parsed = parsed, functions = {}}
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
                    nativeABI = node.kind == "funcStmt" and "handler" or "leaf"
                }
            end
        end
    end

    local options = {helperModules = {[HELPERS] = "nupp_rt_"}}

    return scope.functions, options, function(fn)
        return units.graph(fn, unitoptions.of(fn, options), nativegraph)
    end
end

local function refuses(compile, fn, message)
    local ok, raised = pcall(compile, fn)
    assert(not ok and tostring(raised):has(message), tostring(raised))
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
    local functions, options, compile = checked()
    local fn = functions.Load
    graph.verify(compile(fn))
    fn.nativeABI = nil
    assert(nativegraph.admits(fn), "a checked owner is independent of its ABI request")
    refuses(compile, fn, "unsupported nil ABI unit")
    fn.nativeABI = "invalid"
    refuses(compile, fn, "unsupported invalid ABI unit")
end

function M.aProgramLoadNeedsItsDeclaredContract()
    local functions, options, compile = checked()
    local fn = functions.Load
    local call = fn.body.body.stats[1].exprs[1]
    assert(call.kind == "call" and call.obj.name.text == "readByte")
    local definition = call.obj.name.definition
    local annotations = definition.annotations
    assert(#annotations == 1 and annotations[1].name == "vmProgramLoad")
    definition.annotations = {}
    refuses(compile, fn, "program load readByte has no declared contract")
    definition.annotations = annotations
    local g = compile(fn)
    graph.verify(g)
    assert(count(g, "ProgramLoad") == 2, "the fixture's two loads were not lowered as program loads")
end

function M.aHelperCallNeedsItsDeclaredEffects()
    local functions, options, compile = checked()
    local fn = functions.Note
    local call = fn.body.body.stats[2].expr
    assert(call.kind == "call" and call.obj.name.text == "note")
    local definition = call.obj.name.definition
    local annotations = definition.annotations
    assert(#annotations == 1 and annotations[1].name == "vmHelperEffects")
    definition.annotations = {}
    refuses(compile, fn, "helper note has no declared effects")
    definition.annotations = annotations
    local g = compile(fn)
    graph.verify(g)
    assert(count(g, "NativeHelperCall") == 1)
    options.helperModules = {}
    assert(not pcall(compile, fn), "unadmitted helper bypassed the frontend")
end

function M.aFunctionKeepsItsCheckedParameterKinds()
    local functions, options, compile = checked()

    -- A leaf's entry is made here, without its body.
    local function opens(fn)
        return nativegraph.initialize(fn, options)
    end

    for _, case in ipairs({
        {"Load", 1, compile, "checked native parameter kind"},
        {"later", 2, opens, "native leaf checked parameter kind"}
    }) do
        local fn, lower = functions[case[1]], case[3]
        lower(fn)
        local kind = fn.paramKinds[case[2]]
        assert(kind == "voidptr")
        fn.paramKinds[case[2]] = "uint64"
        refuses(lower, fn, case[4])
        fn.paramKinds[case[2]] = kind
        lower(fn)
    end
end

function M.aCalleeIsItsCheckedDeclarationWithItsCheckedKinds()
    local functions, options, compile = checked()
    local fn, callee = functions.Transfer, functions.later
    local g = compile(fn)
    graph.verify(g)
    local called
    for at, op in ipairs(g.blocks[1].op) do
        called = op == "NativeLeafCall" and g.blocks[1].args[at][1] or called
    end
    assert(called and called.name == "later")
    callee.paramKinds[3] = "int64"
    refuses(compile, fn, "call parameter kind differs from its contract")
    callee.paramKinds[3] = "uint64"
    local definition = callee.node.name.definition
    callee.node.name.definition = {}
    refuses(compile, fn, "unsupported module binding later")
    callee.node.name.definition = definition
    graph.verify(compile(fn))
end

function M.aStatementTheLoweringDoesNotKnowIsRefused()
    local functions, options, compile = checked()
    for _, name in ipairs({"Load", "Note"}) do
        local fn = functions[name]
        local stat = fn.body.body.stats[1]
        local kind = stat.kind
        stat.kind = "unsupportedCheckedStmt"
        refuses(compile, fn, "unsupported statement unsupportedCheckedStmt")
        stat.kind = kind
        graph.verify(compile(fn))
    end
end

return M
