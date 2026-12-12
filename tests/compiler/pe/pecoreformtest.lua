-- The partial evaluator's core form: the corpus desugared from checked syntax,
-- then each function interpreted with every input known and compared with the
-- shipped interpreter running the same source.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("helpers.fragment")
local environment = require("nupp.compiler.project.env")
local paths = require("helpers.paths")
local program = require("program")
local coreform = require("nupp.compiler.pe.coreform")
local interpret = require("nupp.compiler.pe.interpret")

local PATH = paths.tests .. "/compiler/pe/corpus/scalar.nupp"
local NAME = "pecorpus"
local env = environment.new(paths.root)
local M = {}

local function source()
    local file = assert(io.open(PATH, "rb"))
    local text = file:read("a")
    file:close()
    return text
end

local function checked()
    local parsed = parser.parse(source(), NAME .. ".nupp")
    test.eq(#parsed.errors, 0, "corpus syntax")
    for _, diagnostic in ipairs(checker.check(parsed, NAME .. ".nupp", env)) do
        test(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.msg)
    end

    return parsed
end

local core = coreform.desugar(checked().root, NAME .. ".nupp")
local MAX = math.maxinteger

-- Inputs for every corpus function, each a full argument list.
local SAMPLES = {
    mul = {{6, 7}, {-4, 3}, {5, 0}, {MAX, 2}},
    sumTo = {{0}, {1}, {10}, {19}},
    clamp = {{-5, 0, 100}, {50, 0, 100}, {250, 0, 100}, {3, 3, 3}},
    sign = {{-9}, {0}, {12}},
    gcd = {{12, 18}, {7, 13}, {100, 4}, {21, 14}},
    run = {{1, 2, 3, 5}, {2, 2, 1, 7}, {3, 3, 3, -1}, {0, 9, 1, 4}},
    inRange = {{5, 1, 9}, {0, 1, 9}, {10, 1, 9}},
    exclusive = {{true, true}, {true, false}, {false, true}, {false, false}},
    countIn = {{10, 3, 7}, {0, 1, 2}, {16, -1, 20}},
    maxOf = {{3, 8}, {8, 3}, {-1, -1}},
    spread = {{1, 5, 3}, {9, 2, 4}, {-3, -7, -5}},
    fib = {{0}, {1}, {10}, {15}},
    countdown = {{10, 1}, {10, 3}, {0, 1}, {7, 7}},
    pairsBelow = {{0}, {10}, {30}},
    nearTop = {{0}, {3}},
    nearBottom = {{0, 1}, {10, 3}, {10, 4}, {5, 6}},
    quarters = {{0}, {1}, {4}},
    collatz = {{1}, {6}, {27}},
    fibPair = {{0}, {1}, {20}, {93}},
    iterate = {{0}, {1}, {12}},
    listed = {{2, 3}, {-1, 5}, {0, 0}},
    tally = {{0, 1}, {5, 2}, {9, -3}},
    textual = {{0}, {2}, {5}}
}

local function shown(values)
    local out = {}
    for i = 1, values.n do
        out[i] = tostring(values[i]) .. ":" .. tostring(math.type(values[i]) or type(values[i]))
    end

    return table.concat(out, ", ")
end

function M.everyCorpusFunctionMatchesTheShippedInterpreter()
    local shipped = program.run(checked(), NAME)
    local compared = 0
    for name, run in pairs(shipped) do
        local samples = SAMPLES[name]
        test(samples ~= nil, "no samples for corpus function " .. name)
        for _, args in ipairs(samples) do
            local want = table.pack(run(table.unpack(args)))
            local got = interpret.run(core, name, args)
            local label = name .. "(" .. shown(table.pack(table.unpack(args))) .. ")"
            test.eq(shown(got), shown(want), label)
            compared = compared + 1
        end
    end
    for name in pairs(SAMPLES) do
        test(shipped[name] ~= nil, "samples for a function the corpus does not answer: " .. name)
    end
    test(compared >= 60, "the corpus ran only " .. compared .. " cases")
end

-- The constructs the core form is made of, and nothing the surface had.
local EXPRESSIONS = {
    const = true,
    var = true,
    global = true,
    unop = true,
    binop = true,
    cond = true,
    let = true,
    call = true,
    prim = true,
    index = true,
    new = true,
    table = true
}
local STATEMENTS = {
    bind = true,
    set = true,
    store = true,
    eval = true,
    ["if"] = true,
    loop = true,
    fornum = true,
    forin = true,
    ["break"] = true,
    continue = true,
    ["return"] = true
}

local function walk(node, visit)
    if type(node) ~= "table" or node.definition ~= nil or node.tag ~= nil then
        return
    end
    if node.kind then
        visit(node)
    end
    -- A checked node rides along as a type does; it is not a construct.
    for key, child in pairs(node) do
        if key ~= "type" and key ~= "effects" and key ~= "signature" and key ~= "node" then
            walk(child, visit)
        end
    end
end

function M.theCoreFormIsOnlyItsOwnConstructs()
    local kinds = {}
    for _, fn in ipairs(core.functions) do
        walk(fn.body, function(node)
            test(EXPRESSIONS[node.kind] or STATEMENTS[node.kind], fn.name .. " holds " .. tostring(node.kind))
            kinds[node.kind] = true
            if node.kind == "binop" then
                test(node.op ~= "and" and node.op ~= "or" and node.op ~= "~=", fn.name .. " keeps " .. node.op)
            end
        end)
    end
    -- The corpus reaches every construct.
    for kind in pairs(EXPRESSIONS) do
        test(kinds[kind], "the corpus never desugars to " .. kind)
    end
    for kind in pairs(STATEMENTS) do
        test(kinds[kind], "the corpus never desugars to " .. kind)
    end
end

function M.variablesAreNumberedByTheirCheckedDefinitions()
    -- The functions' numbering and the module initializer's own, each once.
    local numbered, initialized = {}, {}
    for n, v in ipairs(core.vars) do
        local seen = v.owner == coreform.INITIALIZER and initialized or numbered
        if v.definition then
            test(seen[v.definition] == nil, "definition " .. v.name .. " numbered twice")
            seen[v.definition] = n
            test.eq(v.definition.name, v.name, "variable " .. n .. " names its definition")
        end
    end
    -- Every name the checker resolved reads its definition's number, and every
    -- read of a temporary or parameter belongs to the function reading it.
    local parsed = checked()
    local fresh = coreform.desugar(parsed.root, NAME .. ".nupp")
    for _, fn in ipairs(fresh.functions) do
        for _, n in ipairs(fn.params) do
            test.eq(fresh.vars[n].owner, fn.index, fn.name .. " parameter " .. fresh.vars[n].name)
            test(fresh.vars[n].definition ~= nil, fn.name .. " parameter without a definition")
        end
        walk(fn.body, function(node)
            if node.kind == "var" then
                local v = fresh.vars[node.var]
                test(v.owner == nil or v.owner == fn.index, fn.name .. " reads another function's variable")
            end
        end)
    end
    local gcd = fresh.byName.gcd
    local a = fresh.vars[gcd.params[1]]
    test.eq(a.name, "a")
    test.eq(a.type.tag, "int64")
    -- `a = a - b` writes the parameter's own number.
    local writes = 0
    walk(gcd.body, function(node)
        if node.kind == "set" and node.var == gcd.params[1] then
            writes = writes + 1
        end
    end)
    test.eq(writes, 1)
end

function M.typesAndEffectsRideAlong()
    local fib = core.byName.fib
    test(fib.effects ~= nil and fib.effects.top ~= true, "fib carries its effect summary")
    test.eq(fib.effects.yields, false)
    test.eq(fib.signature.tag, "func")
    local calls = 0
    walk(fib.body, function(node)
        if node.kind == "call" then
            calls = calls + 1
            test(node.effects == fib.effects, "a direct call carries its callee's effects")
        end
        if node.kind == "binop" then
            test(node.type ~= nil, "binop without its checked type")
        end
    end)
    test.eq(calls, 2)
    -- The record method call resolves statically; the string one reads its member.
    local static, dynamic = 0, 0
    walk(core.byName.tally.body, function(node)
        if node.kind == "call" and node.callee.kind == "var" then
            local method = core.vars[node.callee.var].name
            test(method == "bump" or method == "reset", "tally calls " .. method)
            test.eq(node.args[1].kind, "var", "the receiver is passed first")
            static = static + 1
        end
    end)
    walk(core.byName.textual.body, function(node)
        if node.kind == "call" and node.callee.kind == "index" then
            dynamic = dynamic + 1
        end
    end)
    test.eq(static, 3, "record methods resolve to their definitions")
    test.eq(dynamic, 2)
end

function M.unsupportedSyntaxIsRefusedByName()
    local parsed = parser.parse(
        "local function f(x: integer): integer\n    goto done\n    ::done::\n    return x\nend\nreturn f\n",
        "pegoto.nupp"
    )
    checker.check(parsed, "pegoto.nupp", env)
    local ok, problem = pcall(coreform.desugar, parsed.root, "pegoto.nupp")
    test(not ok, "goto desugared")
    test(tostring(problem):find("unsupported goto other than to the end of its loop at 2:5", 1, true), tostring(problem))
end

return M
