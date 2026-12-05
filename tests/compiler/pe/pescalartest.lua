-- The partial evaluator's scalar semantics, through the spike's differential
-- harness: every corpus function is lowered by `functiongraph` (the native
-- leaf profile) and by the evaluator, both graphs verify, both run on sample
-- inputs beside all-known interpretation, and the evaluator's graph is
-- measured against `functiongraph`'s and the spike's recorded numbers. The
-- numeric rules are checked directly at the edges the runtime contracts name.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("helpers.fragment")
local environment = require("nupp.compiler.project.env")
local paths = require("helpers.paths")
local program = require("program")
local graph = require("nupp.compiler.vm.graph")
local lower = require("nupp.compiler.vm.lower")
local profile = require("nupp.compiler.vm.nativegraph")
local coreform = require("nupp.compiler.pe.coreform")
local interpret = require("nupp.compiler.pe.interpret")
local evaluate = require("nupp.compiler.pe.evaluate")
local numeric = require("nupp.compiler.pe.numeric")
local M = {}

local CORPUS = paths.tests .. "/compiler/pe/corpus/"
local baseline = dofile(CORPUS .. "spikebaseline.lua")
local env = environment.new(paths.root)
local MAX, MIN = math.maxinteger, math.mininteger
local TWO53 = 9007199254740992

local function source(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("a")
    file:close()
    return text
end

-- A corpus file checked, desugared, and set up for `functiongraph` as the
-- spike's harness does: every top-level local function with its checked
-- parameter and result kinds and the leaf ABI.
local function load(file, name)
    local parsed = parser.parse(source(CORPUS .. file), name .. ".nupp")
    test.eq(#parsed.errors, 0, file .. " syntax")
    for _, diagnostic in ipairs(checker.check(parsed, name .. ".nupp", env)) do
        test(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.msg)
    end
    local scope = {name = name, path = name .. ".nupp", functions = {}}
    local order = {}
    for _, block in ipairs(parsed.root.blocks) do
        for _, stat in ipairs(block.stats) do
            if stat.kind == "localFuncStmt" then
                local body, kinds = stat.body, {}
                for i, param in ipairs(body.params) do
                    kinds[i] = param.type.resolvedType.tag
                end
                local result = body.signatureType.rets[1]
                scope.functions[
                    stat.name.text
                ] = {
                    name = stat.name.text,
                    node = stat,
                    body = body,
                    scope = scope,
                    paramKinds = kinds,
                    resultKind = result and result.tag or "nil",
                    nativeABI = "leaf"
                }
                order[#order + 1] = stat.name.text
            end
        end
    end

    return {
        parsed = parsed,
        core = coreform.desugar(parsed.root, name .. ".nupp"),
        scope = scope,
        order = order,
        options = {module = name, path = name .. ".nupp"}
    }
end

local scalar = load("scalar.nupp", "pecorpus")
local numbers = load("numeric.nupp", "penumeric")

-- A float from its IEEE bits.
local function fromBits(w)
    local negative = w < 0
    local exponent = (w >> 52) & 0x7ff
    local fraction = w & 0xfffffffffffff
    local magnitude
    if exponent == 0x7ff then
        magnitude = fraction == 0 and math.huge or 0.0 / 0.0
    elseif exponent == 0 then
        magnitude = fraction * 2.0 ^ -1074
    else
        magnitude = (1 + fraction * 2.0 ^ -52) * 2.0 ^ (exponent - 1023)
    end

    return negative and -magnitude or magnitude
end

local function below(a, b)
    return (a ~ MIN) < (b ~ MIN)
end

local COMPARE = {
    ["=="] = function(a, b)
        return a == b
    end,
    ["~="] = function(a, b)
        return a ~= b
    end,
    ["<"] = function(a, b)
        return a < b
    end,
    ["<="] = function(a, b)
        return a <= b
    end,
    [">"] = function(a, b)
        return a > b
    end,
    [">="] = function(a, b)
        return a >= b
    end
}

local UNSIGNED = {
    ["=="] = function(a, b)
        return a == b
    end,
    ["~="] = function(a, b)
        return a ~= b
    end,
    ["<"] = function(a, b)
        return below(a, b)
    end,
    ["<="] = function(a, b)
        return not below(b, a)
    end,
    [">"] = function(a, b)
        return below(b, a)
    end,
    [">="] = function(a, b)
        return not below(a, b)
    end
}

local function truncatedDivision(a, b)
    if b == 0 then
        return 0, 0
    end
    local q = a // b
    if q < 0 and q * b ~= a then
        q = q + 1
    end

    return q, a - q * b
end

-- Runs a native graph, the check on compiled output. Calls run the graph
-- `graphs` holds under the callee's name. Answers the result and the
-- instructions run: terminators and callees included, constants not, as the
-- spike counted them.
local function execute(g, args, graphs)
    local values = {}
    for i, v in ipairs(args) do
        values[i] = v
    end
    local kinds = g.exactTypes
    local block = g.blocks[1]
    local steps = 0
    while true do
        for i, op in ipairs(block.op) do
            if op ~= "NativeConstant" and op ~= "NativeBoolean" then
                steps = steps + 1
            end
            local a = block.args[i]
            local x, y = values[a[1]], values[a[2]]
            local result
            if op == "NativeConstant" then
                result = math.tointeger(tonumber(a[1]))
            elseif op == "NativeBoolean" then
                result = a[1]
            elseif op == "NativeFloatFromBits" then
                result = fromBits(x)
            elseif op == "IAdd" or op == "FAdd" then
                result = x + y
            elseif op == "ISub" or op == "FSub" then
                result = x - y
            elseif op == "NativeIMul" or op == "FMul" then
                result = x * y
            elseif op == "FDiv" then
                result = x / y
            elseif op == "FNeg" then
                result = -x
            elseif op == "NativeSDiv" then
                result = truncatedDivision(x, y)
            elseif op == "NativeSRem" then
                local _, r = truncatedDivision(x, y)
                result = r
            elseif op == "NativeICmp" then
                local signed = kinds[a[1]] ~= "uint64"
                result = (signed and COMPARE or UNSIGNED)[a[3]](x, y)
            elseif op == "NativeFCmp" then
                result = COMPARE[a[3]](x, y)
            elseif op == "NativeSelect" then
                if x then
                    result = y
                else
                    result = values[a[3]]
                end
            elseif op == "IAnd" then
                result = kinds[a[1]] == "boolean" and (x and y) or (x & y)
            elseif op == "IOr" then
                result = kinds[a[1]] == "boolean" and (x or y) or (x | y)
            elseif op == "IXor" then
                result = kinds[a[1]] == "boolean" and (x ~= y) or (x ~ y)
            elseif op == "INot" then
                result = ~x
            elseif op == "IShl" then
                result = x << y
            elseif op == "IShrU" then
                result = x >> y
            elseif op == "NativeIntToFloat" then
                result = x + 0.0
            elseif op == "NativeWordCast" then
                result = x
            elseif op == "NativeLeafCall" then
                local callee = assert(graphs and graphs[a[1].name], "execute: no graph for " .. a[1].name)
                local operands = {}
                for j = 2, #a do
                    operands[j - 1] = values[a[j]]
                end
                local ran
                result, ran = execute(callee, operands, graphs)
                steps = steps + ran
            else
                error("execute: " .. op)
            end
            values[block.dst[i]] = result
        end
        local term = block.term
        steps = steps + 1
        if term.kind == "return" then
            return values[term.value], steps
        end
        local edge = term.edges[1]
        if term.kind == "branch" and not values[term.value] then
            edge = term.edges[2]
        end
        local target = g.blocks[edge.target]
        local incoming = {}
        for i, arg in ipairs(edge.args) do
            incoming[i] = values[arg]
        end
        for i, param in ipairs(target.params) do
            values[param] = incoming[i]
        end
        block = target
        assert(steps < 10000000, "execute: step limit")
    end
end

local function size(g)
    local ops = 0
    for _, b in ipairs(g.blocks) do
        ops = ops + #b.op
    end

    return ops, #g.blocks
end

local function shown(v)
    return tostring(v) .. ":" .. tostring(math.type(v) or type(v))
end

-- Whether a graph's answer is the interpreter's: the same kind and, for a
-- float, the same bits, so a lost signed zero is a mismatch.
local function agree(got, want)
    if want == nil then
        return got == nil
    end
    return got ~= nil and numeric.same(got, want)
end

local function lowered(corpus)
    local graphs, refused = {}, {}
    for _, name in ipairs(corpus.order) do
        local ok, g = pcall(lower.functionGraph, corpus.scope.functions[name], {abi = "leaf"}, profile)
        if ok then
            graph.verify(g)
            graphs[name] = g
        else
            refused[name] = tostring(g)
        end
    end

    return graphs, refused
end

local function evaluated(corpus)
    local graphs, refused = {}, {}
    for _, name in ipairs(corpus.order) do
        local ok, problem = pcall(evaluate.compileAll, corpus.core, name, corpus.options, graphs)
        if not ok then
            refused[name] = tostring(problem)
        end
    end
    for name in pairs(refused) do
        graphs[name] = nil
    end
    for _, g in pairs(graphs) do
        graph.verify(g)
    end

    return graphs, refused
end

local lowerer, lowererRefused = lowered(scalar)
local evaluator, evaluatorRefused = evaluated(scalar)

-- The spike's samples and its adjustments that keep loops finite.
local SPIKE_SAMPLES = {{6, 7, 1, 2}, {0, 3, 3, 5}, {-4, 2, 9, 1}, {12, 18, 2, 7}, {100, 4, 1, 3}, {21, 14, 3, 0}}

local function spikeInputs(corpus, name, sample)
    local fn = corpus.scope.functions[name]
    local args = {}
    for i, kind in ipairs(fn.paramKinds) do
        args[i] = sample[i]
        if kind == "boolean" then
            args[i] = sample[i] % 2 == 0
        end
    end
    if name == "gcd" then
        args[1], args[2] = math.abs(args[1]) + 1, math.abs(args[2]) + 1
    elseif name == "mul" or name == "sumTo" then
        args[#args] = math.abs(args[#args]) % 20
    elseif name == "countIn" or name == "fib" then
        args[1] = math.abs(args[1]) % 16
    end

    return args
end

-- Inputs for the corpus functions the spike did not have.
local SAMPLES = {
    countdown = {{10, 1}, {10, 3}, {0, 1}, {7, 7}},
    pairsBelow = {{0}, {10}, {30}},
    nearTop = {{0}, {3}},
    nearBottom = {{0, 1}, {10, 3}, {10, 4}, {5, 6}},
    quarters = {{0}, {1}, {4}},
    collatz = {{1}, {6}, {27}},
    fibPair = {{0}, {1}, {20}, {93}},
    upTo = {{3, 1}, {3, 3}},
    iterate = {{0}, {1}, {12}},
    listed = {{2, 3}, {-1, 5}, {0, 0}},
    tally = {{0, 1}, {5, 2}, {9, -3}},
    textual = {{0}, {2}, {5}}
}

local function samplesFor(corpus, name)
    if baseline.functions[name] then
        local out = {}
        for i, sample in ipairs(SPIKE_SAMPLES) do
            out[i] = spikeInputs(corpus, name, sample)
        end
        return out
    end

    return assert(corpus.samples and corpus.samples[name] or SAMPLES[name], "no samples for " .. name)
end

-- Runs `g` on every input beside interpretation; answers the instructions run.
local function agrees(label, corpus, g, name, inputs, known, graphs)
    local ran = 0
    for _, full in ipairs(inputs) do
        local args = {}
        for i, value in ipairs(full) do
            if known and known[i] ~= nil then
                full[i] = known[i]
            else
                args[#args + 1] = value
            end
        end
        local want = interpret.run(corpus.core, name, full)[1]
        local got, steps = execute(g, args, graphs)
        local shownArgs = {}
        for i, v in ipairs(full) do
            shownArgs[i] = shown(v)
        end
        test(
            agree(got, want),
            string.format(
                "%s %s(%s): got %s, want %s",
                label,
                name,
                table.concat(shownArgs, ", "),
                shown(got),
                shown(want)
            )
        )
        ran = ran + steps
    end

    return ran
end

-- The corpus functions the evaluator leaves to later tasks, by what refuses
-- them: tables, records, strings, a result with no native kind, and numeric
-- loops with an unknown step.
local REFUSED = {
    listed = "expression table",
    tally = "expression new",
    textual = "index of an unknown value",
    upTo = "result of upTo",
    quarters = "result of quarters",
    countdown = "unknown step",
    nearBottom = "unknown step"
}

local measured = {}

function M.everyScalarFunctionAgreesWithInterpretationAndFunctiongraph()
    local compared = 0
    for _, name in ipairs(scalar.order) do
        local want = REFUSED[name]
        if want then
            test(evaluatorRefused[name] ~= nil, name .. " is no longer refused; move it into the corpus")
            test(evaluatorRefused[name]:find(want, 1, true), name .. ": " .. tostring(evaluatorRefused[name]))
        else
            test(evaluatorRefused[name] == nil, name .. ": " .. tostring(evaluatorRefused[name]))
            local inputs = samplesFor(scalar, name)
            local ran = agrees("evaluator", scalar, evaluator[name], name, inputs, nil, evaluator)
            local ops, blocks = size(evaluator[name])
            local entry = {ops = ops, blocks = blocks, ran = ran}
            if lowerer[name] then
                local lran = agrees(
                    "functiongraph",
                    scalar,
                    lowerer[name],
                    name,
                    samplesFor(scalar, name),
                    nil,
                    lowerer
                )
                local lops, lblocks = size(lowerer[name])
                entry.lowerer = {ops = lops, blocks = lblocks, ran = lran}
            end
            measured[name] = entry
            compared = compared + #inputs
        end
    end
    test(compared >= 80, "the corpus ran only " .. compared .. " cases")
end

-- The spec's third bullet: "On ops, blocks and instructions run, every
-- function is at or under `functiongraph`, and at or under the spike's
-- recorded numbers except where the spike traded one measure for another by
-- unrolling, inlining or branch-free logic." Those trades are named here, and
-- the traded measure is held to `functiongraph` instead: the spike computed
-- `inRange` and `exclusive` branch-free with `IAnd`/`IOr`, inlined the
-- branching callee of `spread`, which the evaluator's build profile calls as
-- `functiongraph` does (it inlines `countIn`'s, a branch's test), and
-- unrolled `run`'s loop.
local SPIKE_TRADES = {
    inRange = {blocks = true},
    exclusive = {blocks = true, ran = true},
    countIn = {ran = true},
    spread = {ran = true},
    run = {ran = true}
}

local function bounded(name, entry, label, base, other, waived)
    for _, measure in ipairs({"ops", "blocks", "ran"}) do
        if base[measure] then
            local limit = base[measure]
            local against = label
            if waived and waived[measure] then
                limit, against = other[measure], "the other baseline"
            end
            test(
                entry[measure] <= limit,
                string.format("%s: %d %s against %s's %d", name, entry[measure], measure, against, limit)
            )
        end
    end
end

function M.noGraphIsLargerOrSlowerThanFunctiongraphOrTheSpike()
    if next(measured) == nil then
        M.everyScalarFunctionAgreesWithInterpretationAndFunctiongraph()
    end
    local rows = {}
    for _, name in ipairs(scalar.order) do
        local entry = measured[name]
        if entry then
            local spike = baseline.functions[name]
            local l = entry.lowerer
            rows[
                #rows + 1
            ] = string.format(
                "%-11s evaluator %3d ops %3d blocks %5d ran | functiongraph %s | spike %s",
                name,
                entry.ops,
                entry.blocks,
                entry.ran,
                l and string.format("%3d ops %3d blocks %5d ran", l.ops, l.blocks, l.ran) or "refused",
                spike and string.format("%3d ops %3d blocks %5d ran", spike.ops, spike.blocks, spike.ran) or "-"
            )
        end
    end
    io.stderr:write("\n" .. table.concat(rows, "\n") .. "\n")
    for _, name in ipairs(scalar.order) do
        local entry = measured[name]
        local spike = baseline.functions[name]
        local traded = SPIKE_TRADES[name]
        if entry and entry.lowerer then
            bounded(name, entry, "functiongraph", entry.lowerer, nil, nil)
        end
        if entry and spike then
            bounded(name, entry, "the spike", spike, entry.lowerer, traded)
        end
    end
    for name in pairs(SPIKE_TRADES) do
        test(measured[name] ~= nil, "a trade for a function the corpus does not measure: " .. name)
    end
end

-- The spike's specializations: known arguments fold through the body, a call
-- whose arguments are all known is interpreted, and the graph agrees with
-- interpretation on the spike's samples.
function M.spikeSpecializationsAgreeWithInterpretation()
    local rows = {}
    for _, case in ipairs(baseline.specialized) do
        local name, inputs = case[1], case[2]
        local known, shownArgs = {}, {}
        for i, value in ipairs(inputs) do
            if value ~= "?" then
                known[i] = value
            end
            shownArgs[i] = tostring(value)
        end
        local label = name .. "(" .. table.concat(shownArgs, ", ") .. ")"
        local result = evaluate.specialize(scalar.core, name, known, scalar.options)
        if case.value then
            test(result.graph == nil, label .. " is interpreted")
            test.eq(result.values[1], case.value, label)
            rows[#rows + 1] = string.format("%-20s interpreted -> %s", label, tostring(result.values[1]))
        else
            graph.verify(result.graph)
            local ran = agrees("specialized", scalar, result.graph, name, samplesFor(scalar, name), known, evaluator)
            local ops, blocks = size(result.graph)
            rows[
                #rows + 1
            ] = string.format(
                "%-20s evaluator %3d ops %3d blocks %5d ran | spike %3d ops %3d blocks %5d ran",
                label,
                ops,
                blocks,
                ran,
                case.ops,
                case.blocks,
                case.ran
            )
        end
    end
    io.stderr:write("\n" .. table.concat(rows, "\n") .. "\n")
end

-- The runtime contracts' numeric rules, as folding applies them.
function M.foldingWrapsKeepsFloatsSignedZeroAndTheCanonicalNaN()
    local binary, unary, bits = numeric.binary, numeric.unary, numeric.bits
    test.eq(binary("+", MAX, 1), MIN)
    test.eq(binary("-", MIN, 1), MAX)
    test.eq(binary("*", MIN, -1), MIN)
    test.eq(binary("*", MAX, 2), -2)
    test.eq(unary("-", MIN), MIN)
    test.eq(math.type(binary("/", 4, 2)), "float")
    test.eq(math.type(binary("+", 1.0, 1)), "float")
    test.eq(math.type(binary("//", 7, 2)), "integer")
    test.eq(math.type(binary("//", 7.0, 2)), "float")
    test.eq(binary("%", -7, 2), 1)
    test.eq(bits(unary("-", 0.0)), MIN, "negating zero keeps the sign")
    test.eq(bits(binary("*", -1.0, 0.0)), MIN)
    test(not numeric.same(0.0, -0.0), "signed zeros are different values")
    test(binary("==", 0.0, -0.0), "signed zeros compare equal")
    local canonical = 0x7ff8000000000000
    test.eq(bits(binary("-", math.huge, math.huge)), canonical)
    test.eq(bits(unary("-", binary("/", 0.0, 0.0))), canonical, "a negated NaN is the canonical one")
    test(numeric.same(binary("/", 0.0, 0.0), binary("*", math.huge, 0.0)))
    test(not binary("==", numeric.nan, numeric.nan))
    test(not binary("==", TWO53 + 1, TWO53 + 0.0), "2^53 + 1 is not 2^53")
    test(binary("<", TWO53 + 0.0, TWO53 + 1))
    test(binary("<", MAX, 2.0 ^ 63))
    test(not binary("==", MAX, 2.0 ^ 63))
    for _, x in ipairs({
        0.0,
        -0.0,
        1.5,
        -2.75,
        5e-324,
        -5e-324,
        2.0 ^ -1022,
        1.7976931348623157e308,
        math.huge,
        -math.huge,
        0.1
    }) do
        test(numeric.same(fromBits(bits(x)), x), "bits of " .. string.format("%a", x))
    end
    test.eq(bits(1.0), 0x3ff0000000000000)
    test.eq(bits(-2.0), -0x4000000000000000)
    test.eq(bits(5e-324), 1)
end

local INTEGERS = {MIN, MIN + 1, -TWO53 - 1, -TWO53, -1, 0, 1, 2, TWO53 - 1, TWO53, TWO53 + 1, TWO53 + 2, MAX - 1, MAX}
local FLOATS = {
    -math.huge,
    -2.0 ^ 63,
    -2.0 ^ 62,
    -TWO53 - 2.0,
    -TWO53 + 0.0,
    -1.5,
    -1.0,
    -0.0,
    0.0,
    0.5,
    1.0,
    2.5,
    TWO53 + 0.0,
    TWO53 + 2.0,
    2.0 ^ 62,
    2.0 ^ 63 - 1024.0,
    2.0 ^ 63,
    math.huge,
    numeric.nan
}
local ORDERS = {"==", "<", "<=", ">", ">="}

-- An unknown side compared with a known one of the other kind becomes an
-- exact comparison within one kind, at every edge the contracts name.
function M.mixedComparisonsAreExactAgainstEitherKnownSide()
    for _, op in ipairs(ORDERS) do
        local holds = function(a, b)
            return numeric.binary(op, a, b)
        end
        for _, f in ipairs(FLOATS) do
            local constant, answer, n = numeric.integerAgainstFloat(op, f)
            for _, x in ipairs(INTEGERS) do
                local got = answer
                if not constant then
                    got = numeric.binary(answer, x, n)
                end
                test.eq(got, holds(x, f), string.format("%d %s %a", x, op, f))
            end
        end
        for _, i in ipairs(INTEGERS) do
            local constant, answer, d = numeric.floatAgainstInteger(op, i)
            for _, x in ipairs(FLOATS) do
                local got = answer
                if not constant then
                    got = numeric.binary(answer, x, d)
                end
                test.eq(got, holds(x, i), string.format("%a %s %d", x, op, i))
            end
        end
    end
end

local NAN = numeric.nan
numbers.samples = {
    wraps = {{0}, {1}, {MAX}, {-1}},
    product = {{MAX, 2}, {MIN, -1}, {3, 4}, {TWO53 + 1, 3}},
    negated = {{MIN}, {0}, {5}},
    flipped = {{0}, {1}, {-1}, {MIN}},
    signedZero = {{1}, {-1}, {0}},
    differsFromNaN = {{1}, {0}, {MIN}},
    pastTwo53 = {{TWO53}, {TWO53 + 1}, {MAX}, {MIN}},
    floorPair = {{7, 2}, {-7, 2}, {7, -2}, {-7, -2}, {MIN, 3}},
    bits = {{5, 1}, {-1, 3}, {MAX, 0}, {6, 63}},
    either = {{true, true}, {true, false}, {false, true}, {false, false}},
    powers = {{0}, {5}, {41}},
    triangle = {{0}, {10}, {100}},
    upFrom = {{MAX}, {MAX - 5}, {MAX - 4}, {MAX - 1}}
}

-- Functions specialized on a known argument, the other unknown: a float
-- (which a leaf cannot take) for each comparison past 2^53, at signed zero,
-- NaN and infinity, or the integer an unknown float meets. `refused` is why
-- the generic version is not a leaf graph.
local QUARTERS = {}
for i, x in ipairs(INTEGERS) do
    QUARTERS[i] = x
end
for _, x in ipairs({4 * TWO53 + 4, 4 * TWO53 + 8, -4 * TWO53 - 4, 6, -6, 10}) do
    QUARTERS[#QUARTERS + 1] = x
end
local MIXED = {
    belowFloat = {position = 2, known = FLOATS, others = INTEGERS, refused = "float parameter"},
    atMostFloat = {position = 2, known = FLOATS, others = INTEGERS, refused = "float parameter"},
    equalsFloat = {position = 2, known = FLOATS, others = INTEGERS, refused = "float parameter"},
    halved = {position = 2, known = FLOATS, others = INTEGERS, refused = "float parameter"},
    scaled = {
        position = 1,
        known = {1.5, -0.0, 0.75, NAN, math.huge, 2.0 ^ -1074},
        others = {0, 1, 2, -1, MAX},
        refused = "float parameter"
    },
    quartersBelow = {
        position = 2,
        known = {0.1, 1.25, 1.26, 30.0, NAN},
        others = {0, 1, 4},
        refused = "float parameter"
    },
    quarterAbove = {
        position = 2,
        known = {TWO53 + 1, TWO53, MAX, MIN, 1, -2},
        others = QUARTERS,
        refused = "unknown integer with an unknown float"
    },
    quarterBelow = {
        position = 2,
        known = {TWO53 + 1, TWO53, MAX, MIN, 1, -2},
        others = QUARTERS,
        refused = "unknown integer with an unknown float"
    },
    quarterEquals = {
        position = 2,
        known = {TWO53 + 1, TWO53, MAX, MIN, 1, -2},
        others = QUARTERS,
        refused = "unknown integer with an unknown float"
    }
}

function M.numericCorpusFoldsAndEmitsWithTheContractsRules()
    local shipped = program.run(numbers.parsed, "penumeric")
    local graphs, refused = evaluated(numbers)
    local cases = 0
    for _, name in ipairs(numbers.order) do
        local mixed = MIXED[name]
        if mixed then
            test(
                refused[name] ~= nil and refused[name]:find(mixed.refused, 1, true),
                name .. ": " .. tostring(refused[name])
            )
            local position = mixed.position
            for _, k in ipairs(mixed.known) do
                local result = evaluate.specialize(numbers.core, name, {[position] = k}, numbers.options)
                graph.verify(result.graph)
                local inputs = {}
                for i, x in ipairs(mixed.others) do
                    inputs[i] = position == 1 and {k, x} or {x, k}
                    local want = shipped[name](table.unpack(inputs[i]))
                    test.eq(interpret.run(numbers.core, name, inputs[i])[1], want, name .. " interpreted")
                end
                agrees("evaluator", numbers, result.graph, name, inputs, {[position] = k}, graphs)
                cases = cases + #inputs
            end
        else
            test(refused[name] == nil, name .. ": " .. tostring(refused[name]))
            local inputs = numbers.samples[name]
            for _, args in ipairs(inputs) do
                local want = shipped[name](table.unpack(args))
                test(
                    agree(interpret.run(numbers.core, name, args)[1], want),
                    name .. ": interpretation and the shipped interpreter"
                )
            end
            agrees("evaluator", numbers, graphs[name], name, inputs, nil, graphs)
            cases = cases + #inputs
        end
    end
    test(cases >= 300, "the numeric corpus ran only " .. cases .. " cases")
end

-- Folding inside a graph: known operands compute, so a known edge value
-- reaches the graph as one constant with its exact bits.
function M.knownOperandsFoldToConstantsWithExactBits()
    local wraps = evaluate.specialize(numbers.core, "wraps", nil, numbers.options).graph
    local constants = {}
    for _, b in ipairs(wraps.blocks) do
        for i, op in ipairs(b.op) do
            if op == "NativeConstant" then
                constants[#constants + 1] = b.args[i][1]
            end
        end
    end
    test.eq(table.concat(constants, ","), tostring(MIN), "maxinteger + 1 folds to the wrapped constant")
    local zero = evaluate.specialize(numbers.core, "signedZero", nil, numbers.options).graph
    local words = {}
    for _, b in ipairs(zero.blocks) do
        for i, op in ipairs(b.op) do
            if op == "NativeConstant" then
                words[#words + 1] = b.args[i][1]
            end
        end
    end
    test(table.concat(words, ","):find("0x8000000000000000", 1, true), "-0.0 keeps its sign bit")
    local nan = evaluate.specialize(numbers.core, "differsFromNaN", nil, numbers.options).graph
    local found = {}
    for _, b in ipairs(nan.blocks) do
        for i, op in ipairs(b.op) do
            if op == "NativeConstant" then
                found[#found + 1] = b.args[i][1]
            end
        end
    end
    test(table.concat(found, ","):find("0x7ff8000000000000", 1, true), "a computed NaN is the canonical one")
    -- Every input known: interpreted, and 3^41 wraps.
    local all = evaluate.specialize(numbers.core, "powers", {41}, numbers.options)
    local wrapped = 1
    for _ = 1, 41 do
        wrapped = wrapped * 3
    end
    test(all.graph == nil)
    test.eq(all.values[1], wrapped)
    test(wrapped < 0, "3^41 wraps past the 64-bit range")
end

return M
