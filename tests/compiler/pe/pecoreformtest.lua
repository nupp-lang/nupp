-- The partial evaluator's core form: the corpus desugared from checked syntax,
-- then each function interpreted with every input known and compared with the
-- shipped interpreter running the same source.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("tests.helpers.fragment")
local environment = require("nupp.compiler.project.env")
local paths = require("tests.helpers.paths")
local program = require("tests.program")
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
        test(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.message)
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
    -- Neither is the checked assignment a write of several is part of.
    for key, child in pairs(node) do
        if key ~= "type" and key ~= "effects" and key ~= "signature" and key ~= "node" and key ~= "assigned" then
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

local INITIALIZED = [[
local record Shelf
    count: integer

    record Label
        text: string
    end
end

local limits = {}
const limits.HIGH = 9

local settled: integer = do
    local low = limits.HIGH - 8
    if low > 1 then
        yield low
    end
    yield limits.HIGH
end

local function chosen(flag: boolean): integer
    return do
        if flag then
            yield 1
        end
        yield 2
    end
end

return settled + chosen(true)
]]

-- A module initializer's nested records, constant fields and do expressions,
-- and a function's do expression, are core statements: nothing is refused.
function M.theInitializerReadsNestedRecordsConstantFieldsAndDoExpressions()
    local parsed = parser.parse(INITIALIZED, "peinitialized.nupp")
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
    for _, diagnostic in ipairs(checker.check(parsed, "peinitialized.nupp", env)) do
        test(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.message)
    end
    local refused = {}
    local made = coreform.desugar(parsed.root, "peinitialized.nupp", refused)
    test.eq(next(refused), nil, "a function was refused")
    test.eq(made.initializerRefused, nil, table.concat(made.initializerRefused or {}, "; "))
    local body = made.initializer.body
    -- The nested record is declared before the record that publishes it.
    local records = {}
    for _, s in ipairs(body) do
        if s.kind == "record" then
            records[#records + 1] = made.vars[s.var].name
            test.eq(made.vars[s.var].owner, coreform.INITIALIZER)
        end
    end
    test.eq(table.concat(records, " "), "Label Shelf")
    -- The constant field is a store of its value.
    local stored
    for _, s in ipairs(body) do
        if s.kind == "store" and s.key.value == "HIGH" then
            stored = s
        end
    end
    test(stored ~= nil, "no store of limits.HIGH")
    test.eq(stored.value.value, 9)
    -- The do expression's yields set one variable, each ending its path, and
    -- the local binds that variable; its block opens and closes a scope.
    local sets, opens, closes, result = 0, 0, 0, nil
    walk(body, function(node)
        if node.kind == "set" and made.vars[node.var].name == "" then
            sets = sets + 1
            result = node.var
        end
        opens, closes = opens + (node.opens or 0), closes + (node.closes or 0)
        test(node.kind ~= "refused", "the initializer holds a refusal")
    end)
    test.eq(sets, 2, "one set for each yield")
    test.eq(opens, 1)
    test.eq(closes, 1)
    local bound
    for _, s in ipairs(body) do
        if s.kind == "bind" and made.vars[s.vars[1]].name == "settled" then
            bound = s
        end
    end
    test(bound ~= nil, "settled is not bound")
    test.eq(bound.values[1].var, result)
    -- `return do ... end` returns from each yield.
    local returns = 0
    walk(made.byName.chosen.body, function(node)
        if node.kind == "return" then
            returns = returns + 1
        end
    end)
    test.eq(returns, 2)
end

-- `t[k] = do ... end` holds the table and the key it names from before the
-- do expression's statements, which may assign them: the store reads
-- temporaries bound first.
function M.aDoExpressionAssignedToAFieldHoldsItsPlaceFirst()
    local source = "local function f(a: {[integer]: integer}, b: {[integer]: integer}): nil\n"
        .. "    local t = a\n    local k: integer = 1\n    t[k] = do\n        t = b\n        k = k + 1\n"
        .. "        yield 7\n    end\nend\nreturn f\n"
    local parsed = parser.parse(source, "peplaced.nupp")
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
    for _, diagnostic in ipairs(checker.check(parsed, "peplaced.nupp", env)) do
        test(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.message)
    end
    local made = coreform.desugar(parsed.root, "peplaced.nupp")
    local body = made.byName.f.body
    local order = {}
    local held = {}
    local stored
    for i, s in ipairs(body) do
        if s.kind == "bind" and made.vars[s.vars[1]].name == "" and s.values[1].kind == "var" then
            held[s.vars[1]] = made.vars[s.values[1].var].name
            order[held[s.vars[1]]] = i
        elseif s.kind == "set" and made.vars[s.var].name ~= "" then
            order["set " .. made.vars[s.var].name] = i
        elseif s.kind == "store" then
            stored = s
            order.store = i
        end
    end
    test(stored ~= nil, "no store")
    test.eq(held[stored.object.var], "t")
    test.eq(held[stored.key.var], "k")
    test(order.t < order["set t"] and order.k < order["set k"], "the place is held after the body")
    test(order["set t"] < order.store and order["set k"] < order.store, "the store runs before the body")
end

-- The core form of the checked module `source`; `refused` as `desugar` takes it.
local function desugared(source, filename, refused)
    local parsed = parser.parse(source, filename)
    test.eq(#parsed.errors, 0, parsed.errors[1] and parsed.errors[1].message)
    checker.check(parsed, filename, env)

    return coreform.desugar(parsed.root, filename, refused), parsed
end

-- Every `leave` under `x`, and the regions it stands in.
local function eachLeave(x, around, visit)
    for _, s in ipairs(x) do
        if s.kind == "leave" then
            visit(s, around)
        end
        for _, field in ipairs({"body", "step", "yes", "no", "desugared"}) do
            if s[field] then
                around[#around + 1] = s
                eachLeave(s[field], around, visit)
                around[#around] = nil
            end
        end
    end
end

-- How many leaves function `fn` holds, each inside the region it names.
local function leaves(fn)
    local count = 0
    eachLeave(fn.body, {}, function(s, around)
        local inside = false
        for _, outer in ipairs(around) do
            inside = inside or outer == s.region
        end
        assert(inside, "a leave outside its region")
        count = count + 1
    end)

    return count
end

-- A yield that does not end its path through a do expression leaves the
-- region its statements are; the one that ends them does not.
function M.aYieldInsideALoopOfADoExpressionLeavesItsRegion()
    local core = desugared(
        "local function f(n: integer): integer\n    local x: integer = do\n"
        .. "        for i = 1, n do\n            yield i\n        end\n        yield 0\n    end\n"
        .. "    return x\nend\nreturn f\n",
        "peyield.nupp"
    )
    test.eq(leaves(core.byName.f), 1)
end

-- A goto to a label later in an enclosing block leaves a region that ends at
-- the label, and where two regions overlap one holds the other.
function M.aGotoLeavesTheRegionThatEndsAtItsLabel()
    local core = desugared(
        "local function f(a: boolean, b: boolean): integer\n    local n = 0\n"
        .. "    if a then goto one end\n    n = 1\n    if b then goto two end\n"
        .. "    ::one::\n    n = n + 2\n    ::two::\n    return n\nend\nreturn f\n",
        "pelabels.nupp"
    )
    test.eq(leaves(core.byName.f), 2)
end

-- What the core form refuses, with every refusal of a function's body; a
-- function inside what it refuses has a core function still.
function M.unsupportedSyntaxIsRefusedByName()
    local refused = {}
    local core, parsed = desugared(
        "local function f(x: integer): integer\n    if x < 1 then goto middle end\n"
        .. "    if x < 2 then goto middle end\n    ::again::\n    x = x + 1\n    ::middle::\n"
        .. "    local g = function(): integer return x end\n"
        .. "    if g() < 4 then goto again end\n    return x\nend\nreturn f\n",
        "pegoto.nupp",
        refused
    )
    local reasons = {}
    for _, list in pairs(refused) do
        for _, why in ipairs(list) do
            reasons[#reasons + 1] = why
        end
    end
    test.eq(#reasons, 2, table.concat(reasons, "; "))
    local what = "unsupported goto into statements another goto repeats at "
    assert(reasons[1]:find(what .. "2:19", 1, true), reasons[1])
    assert(reasons[2]:find(what .. "3:19", 1, true), reasons[2])
    local inner
    for _, fn in ipairs(core.functions) do
        if fn.name == "<function>" then
            inner = fn
        end
    end
    assert(inner, "the closure after a refused goto has no core function")
    assert(inner.body[1] and inner.body[1].kind == "return", "the closure's body is read")
    local ok, problem = pcall(coreform.desugar, parsed.root, "pegoto.nupp")
    test(not ok, "goto desugared")
    assert(tostring(problem):find(what .. "2:19", 1, true), tostring(problem))
end

return M
