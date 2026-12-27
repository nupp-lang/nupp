-- The partial evaluator's policy layer and specialization cache: budgets that
-- stop unrolling, inlining and evaluation-time work deterministically and fall
-- back to residual code (or report NUPP2412 under the all-known comptime
-- profile), cache keys that keep signed zeros apart, bounded retention,
-- byte-identical builds, and safepoints that keep every logical charge.
--
-- A native leaf graph cannot charge the runtime's budget or park: the leaf
-- ABI holds no VM state. The short-slice cases therefore run the evaluator's
-- graphs on a model of the runtime's budget that charges at the graph's
-- safepoints, beside all-known interpretation charging at calls and taken
-- back edges, and compare where each parks and what it sees there.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("helpers.fragment")
local environment = require("nupp.compiler.project.env")
local paths = require("helpers.paths")
local program = require("program")
local graph = require("nupp.compiler.vm.graph")
local coreform = require("nupp.compiler.pe.coreform")
local interpret = require("nupp.compiler.pe.interpret")
local evaluate = require("nupp.compiler.pe.evaluate")
local numeric = require("nupp.compiler.pe.numeric")
local cache = require("nupp.compiler.pe.cache")
local M = {}

local CORPUS = paths.tests .. "/compiler/pe/corpus/"
local env = environment.new(paths.root)
local MIN = math.mininteger

local function source(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("a")
    file:close()
    return text
end

local function order(parsed)
    local out = {}
    for _, block in ipairs(parsed.root.blocks) do
        for _, stat in ipairs(block.stats) do
            if stat.kind == "localFuncStmt" then
                out[#out + 1] = stat.name.text
            end
        end
    end

    return out
end

-- A corpus file parsed, checked and desugared afresh: one build's input.
local function load(file, name, text)
    local parsed = parser.parse(text or source(CORPUS .. file), name .. ".nupp")
    test.eq(#parsed.errors, 0, (file or name) .. " syntax")
    for _, diagnostic in ipairs(checker.check(parsed, name .. ".nupp", env)) do
        test(diagnostic.severity ~= "error", diagnostic.code .. ": " .. diagnostic.message)
    end

    return {
        parsed = parsed,
        core = coreform.desugar(parsed.root, name .. ".nupp"),
        order = order(parsed),
        options = {module = name, path = name .. ".nupp"}
    }
end

local corpus = load("policy.nupp", "pepolicy")

local function options(profile, extra)
    local out = {module = corpus.options.module, path = corpus.options.path, profile = profile}
    for k, v in pairs(extra or {}) do
        out[k] = v
    end

    return out
end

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

local SIGNED = {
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
    ["=="] = SIGNED["=="],
    ["~="] = SIGNED["~="],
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

local function truncated(a, b)
    if b == 0 then
        return 0, 0
    end
    local q = a // b
    if q < 0 and q * b ~= a then
        q = q + 1
    end

    return q, a - q * b
end

local function opValue(op, a, values, kinds)
    local x, y = values[a[1]], values[a[2]]
    if op == "NativeConstant" then
        return math.tointeger(tonumber(a[1]))
    elseif op == "NativeBoolean" then
        return a[1]
    elseif op == "NativeFloatFromBits" then
        return fromBits(x)
    elseif op == "IAdd" or op == "FAdd" then
        return x + y
    elseif op == "ISub" or op == "FSub" then
        return x - y
    elseif op == "NativeIMul" or op == "FMul" then
        return x * y
    elseif op == "FDiv" then
        return x / y
    elseif op == "FNeg" then
        return -x
    elseif op == "NativeSDiv" then
        return (truncated(x, y))
    elseif op == "NativeSRem" then
        return select(2, truncated(x, y))
    elseif op == "NativeICmp" then
        return (kinds[a[1]] ~= "uint64" and SIGNED or UNSIGNED)[a[3]](x, y)
    elseif op == "NativeFCmp" then
        return SIGNED[a[3]](x, y)
    elseif op == "NativeSelect" then
        if x then
            return y
        end
        return values[a[3]]
    elseif op == "IAnd" then
        return kinds[a[1]] == "boolean" and (x and y) or (x & y)
    elseif op == "IOr" then
        return kinds[a[1]] == "boolean" and (x or y) or (x | y)
    elseif op == "IXor" then
        return kinds[a[1]] == "boolean" and (x ~= y) or (x ~ y)
    elseif op == "INot" then
        return ~x
    elseif op == "IShl" then
        return x << y
    elseif op == "IShrU" then
        return x >> y
    elseif op == "NativeIntToFloat" then
        return x + 0.0
    elseif op == "NativeWordCast" then
        return x
    end
    error("execute: " .. op)
end

-- Safepoints of a graph by where they are: after an instruction of a block
-- (0 before the first) or on an edge.
local function placed(g)
    local at, edges = {}, {}
    for _, sp in ipairs(g.safepoints or {}) do
        local tbl = sp.edge and edges or at
        local key = sp.block .. ":" .. (sp.edge or sp.after)
        tbl[key] = tbl[key] or {}
        table.insert(tbl[key], sp)
    end

    return at, edges
end

-- The value a stack map item names at a safepoint, and whether it is kept.
local function itemValue(sp, item, values)
    if item.known then
        return true, item.v
    end

    local function binding(var)
        local b = sp.values[var]
        if type(b) == "table" then
            return true, b.value
        elseif b == nil then
            return false
        end

        return true, values[b]
    end

    if item.presence then
        local ok, present = binding(item.presence)
        if not ok then
            return false
        elseif not present then
            return true, nil
        end
    end
    if item.value == nil then
        return false
    end

    return binding(item.value)
end

-- The frames visible at charge `j` of a safepoint, outermost first.
local function framesAt(sp, j, values, prefix)
    local out = {}
    for _, f in ipairs(prefix) do
        out[#out + 1] = f
    end
    local layout = {}
    for _, f in ipairs(sp.info.frames) do
        layout[#layout + 1] = f
    end
    if sp.info.charges then
        for _, f in ipairs(sp.info.charges[j].frames) do
            layout[#layout + 1] = f
        end
    end
    for _, f in ipairs(layout) do
        local vars = {}
        for n, item in pairs(f.vars) do
            local kept, v = itemValue(sp, item, values)
            if kept then
                vars[n] = {v = v}
            end
        end
        out[#out + 1] = {fn = f.fn, vars = vars}
    end

    return out
end

-- Runs a graph on the model: `budget.remaining` charges, each safepoint
-- charging what the runtime would there. Raises `{park = ...}` where the
-- budget is out; answers the result otherwise.
local function execute(g, args, graphs, budget, prefix)
    prefix = prefix or {}
    local at, edges = placed(g)
    local values = {}
    for i, v in ipairs(args) do
        values[i] = v
    end
    local lastCall

    local function charge(list)
        for _, sp in ipairs(list or {}) do
            local n = sp.info.charges and #sp.info.charges or 1
            if sp.info.kind == "call" and not sp.info.removed then
                lastCall = sp
            end
            for j = 1, n do
                if budget.remaining == 0 then
                    error({park = {index = budget.count + 1, frames = framesAt(sp, j, values, prefix)}}, 0)
                end
                budget.remaining = budget.remaining - 1
                budget.count = budget.count + 1
            end
        end
    end

    local block = g.blocks[1]
    local steps = 0
    while true do
        charge(at[block.id .. ":0"])
        for i, op in ipairs(block.op) do
            local a = block.args[i]
            local result
            if op == "NativeLeafCall" then
                local callee = assert(graphs[a[1].name], "no graph for " .. a[1].name)
                local operands = {}
                for j = 2, #a do
                    operands[j - 1] = values[a[j]]
                end
                local inner = {}
                local frames = framesAt(lastCall, 1, values, prefix)
                for k = 1, #frames - 1 do
                    inner[k] = frames[k]
                end
                result = execute(callee, operands, graphs, budget, inner)
            else
                result = opValue(op, a, values, g.exactTypes)
            end
            values[block.dst[i]] = result
            charge(at[block.id .. ":" .. i])
        end
        local term = block.term
        if term.kind == "return" then
            return values[term.value]
        end
        local which = 1
        if term.kind == "branch" and not values[term.value] then
            which = 2
        end
        local edge = term.edges[which]
        charge(edges[block.id .. ":" .. which])
        local target = g.blocks[edge.target]
        local incoming = {}
        for i, arg in ipairs(edge.args) do
            incoming[i] = values[arg]
        end
        for i, param in ipairs(target.params) do
            values[param] = incoming[i]
        end
        block = target
        steps = steps + 1
        assert(steps < 1000000, "execute: step limit")
    end
end

-- All-known interpretation under the same budget, charging at calls and
-- taken back edges. The root's own call is its caller's charge, as the
-- graph has none for it.
local function interpretUnder(core, name, full, budget)
    local state
    local hook = function(kind)
        if kind == "call" and #state.stack == 1 then
            return
        end
        if budget.remaining == 0 then
            local frames = {}
            for i, f in ipairs(state.stack) do
                local vars = {}
                for n, box in pairs(f.values) do
                    if box[1] ~= nil then
                        vars[n] = {v = box[1]}
                    end
                end
                frames[i] = {fn = f.fn.index, vars = vars}
            end
            error({park = {index = budget.count + 1, frames = frames}}, 0)
        end
        budget.remaining = budget.remaining - 1
        budget.count = budget.count + 1
    end
    state = interpret.instance(core)
    state.charge = hook
    local args = {n = #full}
    for i, v in ipairs(full) do
        args[i] = v
    end
    local fn = core.byName[name]
    local done, out = pcall(interpret.apply, state, fn, args)
    if done then
        return out[1]
    end
    error(out, 0)
end

local function run(f, ...)
    local ok, result = pcall(f, ...)
    if ok then
        return {value = result}
    elseif type(result) == "table" and result.park then
        return {park = result.park}
    end
    error(result, 0)
end

local function same(a, b)
    if a == nil or b == nil then
        return a == b
    end
    return numeric.same(a, b)
end

-- Every slice from zero charges up to past the last one parks the graph at
-- the interpreter's charge, with the same frames and, for every variable the
-- stack map keeps, the same value. Answers the variables compared.
local function slices(label, g, graphs, name, full, args)
    local compared, parked = 0, 0
    local limit = 0
    while true do
        local want = run(interpretUnder, corpus.core, name, full, {remaining = limit, count = 0})
        local got = run(execute, g, args, graphs, {remaining = limit, count = 0})
        local at = string.format("%s, slice %d", label, limit)
        if want.park == nil then
            test(got.park == nil, at .. ": the graph parks where interpretation finishes")
            test(same(got.value, want.value), at .. ": result")
            break
        end
        test(got.park ~= nil, at .. ": interpretation parks at charge " .. want.park.index .. ", the graph does not")
        test.eq(got.park.index, want.park.index, at .. ": the charge it parks at")
        test.eq(#got.park.frames, #want.park.frames, at .. ": visible frames")
        for i, f in ipairs(got.park.frames) do
            local w = want.park.frames[i]
            test.eq(f.fn, w.fn, at .. ": frame " .. i)
            for n, item in pairs(f.vars) do
                local wv = w.vars[n] and w.vars[n].v
                test(
                    same(item.v, wv),
                    string.format("%s: variable %d is %s, want %s", at, n, tostring(item.v), tostring(wv))
                )
                compared = compared + 1
            end
        end
        parked = parked + 1
        limit = limit + 1
        assert(limit < 10000, "no end to the slices")
    end
    test(parked > 0 and compared > 0, label .. " compared nothing")

    return parked
end

local function specialize(name, known, profile, extra)
    return evaluate.specialize(corpus.core, name, known, options(profile, extra))
end

local function generic(profile, extra)
    local graphs = {}
    for _, name in ipairs({"descend", "step", "twice"}) do
        evaluate.compileAll(corpus.core, name, options(profile, extra), graphs)
    end
    for _, g in pairs(graphs) do
        graph.verify(g)
    end

    return graphs
end

local function size(g)
    local ops, calls, loops = 0, 0, 0
    for _, b in ipairs(g.blocks) do
        ops = ops + #b.op
        for _, op in ipairs(b.op) do
            if op == "NativeLeafCall" then
                calls = calls + 1
            end
        end
        for _, e in ipairs(b.term.edges or {}) do
            if e.target <= b.id then
                loops = loops + 1
            end
        end
    end

    return ops, #g.blocks, calls, loops
end

local function safepoints(g, kind, removed)
    local n = 0
    for _, sp in ipairs(g.safepoints) do
        if sp.info.kind == kind and sp.info.removed == removed then
            n = n + 1
        end
    end

    return n
end

local function interpreted(name, full)
    return interpret.run(corpus.core, name, full)[1]
end

-- base-passes: This phase preserves the orders across the switch to shared evaluation.
function M.pairsUsesTheOrderOfItsEvaluationEnvironment()
    local loop = [[
    local keys = ""
    for key in pairs({zebra = 1, apple = 2, mango = 3}) do
        keys ..= key
    end
    return keys
]]
    local text = "local function collect(): string\n"
        .. loop
        .. "end\n"
        .. "local function collectedAtComptime(): string\n"
        .. "    return comptime do\n"
        .. loop
        .. "    end\nend\n"
    local loaded = load(nil, "pepairsonly", text)
    local options = {module = loaded.options.module, path = loaded.options.path, profile = "build"}
    local explicit = loaded.parsed.root.blocks[1].stats[2].body.body.stats[1].exprs[1]
    test.eq(require("nupp.core.bytecode.frozen").decode(explicit.comptimeValue), "applemangozebra")
    test.eq(evaluate.specialize(loaded.core, "collect", {}, options).values[1], "zebraapplemango")
end

-- base-passes: The existing ban on build-time initializers must survive the migration.
function M.foldingNeverRunsTheModuleInitializer()
    local loaded = load(
        nil,
        "peinitializer",
        [[
local function initialize(): number
    error("the module initializer ran")
end

local state = initialize()

local function independent(): number
    return 41
end

local function dependent(): number
    return state
end
]]
    )
    local options = {module = loaded.options.module, path = loaded.options.path, profile = "build"}
    test.eq(evaluate.specialize(loaded.core, "independent", {}, options).values[1], 41)
    local ok, problem = pcall(evaluate.specialize, loaded.core, "dependent", {}, options)
    test(not ok, "module state cannot become a build-time value")
    test(tostring(problem):find("read of module state state", 1, true), tostring(problem))
end

-- Bullet 1: budgets bound unrolling, inlining and evaluation-time work; the
-- build and JIT profiles fall back to residual code, comptime reports NUPP2412.
function M.budgetsStopWorkAndFallBackToResidualCode()
    -- An endless loop with every input known.
    for _, profile in ipairs({"build", "jit"}) do
        local r = specialize("forever", {1}, profile)
        test(r.graph ~= nil, profile .. ": forever(1) falls back to a graph")
        graph.verify(r.graph)
        local _, _, _, loops = size(r.graph)
        test(loops > 0, profile .. ": the rest of the endless loop stays a loop")
        test(r.stats.exhausted, profile .. ": the work budget ran out")
    end
    local d = specialize("forever", {1}, "comptime")
    test(d.diagnostics and d.diagnostics[1].code == "NUPP2412", "comptime reports an endless loop")
    test(d.diagnostics[1].message:find("100000 steps", 1, true), d.diagnostics[1].message)
    local deep = specialize("descend", {200}, "comptime")
    test(deep.diagnostics and deep.diagnostics[1].code == "NUPP2412", "comptime bounds recursion")
    test(deep.diagnostics[1].message:find("128 frames", 1, true), deep.diagnostics[1].message)
    test.eq(specialize("descend", {100}, "comptime").values[1], 0, "within the frame limit comptime answers")
    local fallback = specialize("descend", {200}, "build")
    graph.verify(fallback.graph)
    test(fallback.calls.descend, "past the frame limit the build profile calls the generic version")
    test(fallback.fallback, "the residual graph takes the known arguments")
    test.eq(execute(fallback.graph, {200}, generic("build"), {remaining = -1, count = 0}), 0)

    -- A loop run now stops exactly at the work budget; the rest is a loop
    -- that starts where it stopped.
    local stopped = specialize("countTo", {nil, 20}, "build", {limits = {work = 5}})
    graph.verify(stopped.graph)
    test.eq(safepoints(stopped.graph, "backedge", true), 6, "six iterations ran now, the sixth over budget")
    local _, _, _, loops = size(stopped.graph)
    test.eq(loops, 1, "the other fourteen are a loop")
    test.eq(execute(stopped.graph, {7}, {}, {remaining = -1, count = 0}), 27)
    local whole = specialize("countTo", {nil, 20}, "build")
    test.eq(select(4, size(whole.graph)), 0, "within the budget the loop runs now")

    -- Unrolling: never at build time, within the JIT's iteration and code
    -- budgets, the rest a loop.
    local built = specialize("sumTimes", {nil, 4}, "build")
    test.eq(select(4, size(built.graph)), 1, "build time leaves a loop that emits code a loop")
    local unrolled = specialize("sumTimes", {nil, 4}, "jit")
    graph.verify(unrolled.graph)
    test.eq(select(4, size(unrolled.graph)), 0, "the JIT unrolls four iterations")
    test.eq(safepoints(unrolled.graph, "backedge", true), 4, "each unrolled back edge keeps its safepoint")
    local partial = specialize("sumTimes", {nil, 40}, "jit")
    graph.verify(partial.graph)
    test.eq(select(4, size(partial.graph)), 1, "past sixteen iterations the rest is a loop")
    test.eq(safepoints(partial.graph, "backedge", true), 16)
    local tight = specialize("sumTimes", {nil, 40}, "jit", {limits = {unrollCode = 5}})
    test(safepoints(tight.graph, "backedge", true) < 16, "the code budget stops unrolling first")
    for _, r in ipairs({built, unrolled}) do
        for _, x in ipairs({0, 3, -7, math.maxinteger}) do
            test.eq(execute(r.graph, {x}, {}, {remaining = -1, count = 0}), interpreted("sumTimes", {x, 4}))
        end
    end
    for _, r in ipairs({partial, tight}) do
        test.eq(execute(r.graph, {5}, {}, {remaining = -1, count = 0}), interpreted("sumTimes", {5, 40}))
    end
    for _, x in ipairs({0, 1, 2, 3, 6, 11, -2}) do
        local g = specialize("firstAbove", {nil, 6}, "jit").graph
        graph.verify(g)
        test.eq(execute(g, {x}, {}, {remaining = -1, count = 0}), interpreted("firstAbove", {x, 6}), "firstAbove " .. x)
    end

    -- Inlining: a branching callee is called at build time and inlined by the
    -- JIT, and the inline budgets send it back to a call.
    local graphs = generic("build")
    local calls = {build = 1, jit = 0}
    for profile, want in pairs(calls) do
        local g = specialize("walk", nil, profile).graph
        graph.verify(g)
        test.eq(select(3, size(g)), want, profile .. ": calls in walk")
        for _, args in ipairs({{3, 0}, {3, 5}, {-4, 9}}) do
            test.eq(execute(g, args, graphs, {remaining = -1, count = 0}), interpreted("walk", args))
        end
    end
    local tested = specialize("countPositive", nil, "build").graph
    graph.verify(tested)
    test.eq(select(3, size(tested)), 0, "build time inlines a branching callee that is a branch's test")
    for _, args in ipairs({{0, 3}, {5, 9}, {-2, 4}}) do
        test.eq(execute(tested, args, graphs, {remaining = -1, count = 0}), interpreted("countPositive", args))
    end
    local shallow = specialize("walk", nil, "jit", {limits = {inlineDepth = 0}})
    test.eq(select(3, size(shallow.graph)), 1, "an exhausted inline depth calls")
    local small = specialize("walk", nil, "jit", {limits = {inlineSize = 2}})
    test.eq(select(3, size(small.graph)), 1, "a callee past the inline size is called")
end

-- Bullet 2: keys hold body and dependency identity and compare known values
-- by kind and bits; a warm cache keeps both signed zeros' infinities.
function M.cacheKeysKeepSignedZerosAndIdentities()
    local c = cache.new({entries = 16, bytes = 1 << 20})
    for _, sequence in ipairs({{0.0, -0.0, 0.0, -0.0}, {-0.0, 0.0, -0.0, 0.0}}) do
        for _, zero in ipairs(sequence) do
            local r = specialize("reciprocalSign", {zero}, "build", {cache = c})
            graph.verify(r.graph)
            local want = 1.0 / zero > 0 and 9 or -9
            test.eq(
                execute(r.graph, {9}, {}, {
                    remaining = -1,
                    count = 0
                }),
                want,
                "reciprocalSign on " .. string.format("%a", zero)
            )
            local values = specialize("reciprocal", {zero}, "build", {cache = c}).values
            test.eq(values[1], 1.0 / zero, "reciprocal of " .. string.format("%a", zero))
        end
    end
    local s = cache.stats(c)
    test.eq(s.stored, 4, "one entry per signed zero per function")
    test.eq(s.hits, 12, "the other requests hit")
    local fn = corpus.core.byName.countTo
    test(
        cache.key(c, corpus.core, fn, {nil, 1}, "build") ~= cache.key(c, corpus.core, fn, {nil, 1.0}, "build"),
        "integers and floats never share a key"
    )
    test(
        cache.key(c, corpus.core, fn, {nil, 1}, "build") ~= cache.key(c, corpus.core, fn, {nil, 1}, "jit"),
        "profiles never share a key"
    )
    local nan1, nan2 = 0.0 / 0.0, -(0.0 / 0.0)
    test.eq(
        cache.key(c, corpus.core, fn, {nil, nan1}, "build"),
        cache.key(c, corpus.core, fn, {nil, numeric.canonical(nan2)}, "build")
    )
    -- A rebuild of the same source has the same keys; a changed callee
    -- changes its caller's key, though the caller's text did not change.
    local text = source(CORPUS .. "policy.nupp")
    local again = load(nil, "pepolicy", text)
    local walk = corpus.core.byName.walk
    test.eq(
        cache.key(
            cache.new({
                entries = 1,
                bytes = 1
            }),
            again.core,
            again.core.byName.walk,
            {},
            "build"
        ),
        cache.key(c, corpus.core, walk, {}, "build")
    )
    local changed = load(nil, "pepolicy", (text:gsub("return a %- b\n", "return a - b - 1\n", 1)))
    test(
        cache.key(
            c,
            changed.core,
            changed.core.byName.walk,
            {},
            "build"
        ) ~= cache.key(c, corpus.core, walk, {}, "build"),
        "the dependency identity changes with the callee"
    )
    test.eq(
        cache.key(c, changed.core, changed.core.byName.countTo, {}, "build"),
        cache.key(c, corpus.core, fn, {}, "build"),
        "an unrelated function keeps its key"
    )
end

-- A result is reused only by a request told the same: the limits it ran under,
-- and the path its residual calls declare.
function M.cacheKeysHoldWhatAnEvaluationIsTold()
    local c = cache.new({entries = 16, bytes = 1 << 20})
    local shallow = specialize("walk", nil, "jit", {cache = c, limits = {inlineDepth = 0}})
    local whole = specialize("walk", nil, "jit", {cache = c})
    test.eq(cache.stats(c).hits, 0, "limits are part of the key")
    local _, _, shallowCalls = size(shallow.graph)
    local _, _, wholeCalls = size(whole.graph)
    assert(shallowCalls > wholeCalls, "the limits decide what is inlined")
    specialize("walk", nil, "jit", {cache = c, limits = {inlineDepth = 0}})
    test.eq(cache.stats(c).hits, 1, "equal limits are one key")

    local function declared(g)
        for _, block in ipairs(g.blocks) do
            for at, op in ipairs(block.op) do
                if op == "NativeLeafCall" then
                    return block.args[at][1].source.path
                end
            end
        end
    end

    test.eq(declared(shallow.graph), corpus.options.path)
    local moved = specialize("walk", nil, "jit", {cache = c, limits = {inlineDepth = 0}, path = "moved.nupp"})
    test.eq(declared(moved.graph), "moved.nupp", "a residual call declares the path it was asked for")
end

-- Whether `first` and `second`, one function `f` each, share a cache entry, and
-- that each answers the graph it gets on its own.
local function sharesAnEntry(first, second)
    local c = cache.new({entries = 8, bytes = 1 << 20})
    for _, text in ipairs({first, second}) do
        local core = load(nil, "zz", text).core
        local alone = evaluate.specialize(core, "f", nil, {module = "zz", path = "zz.nupp", profile = "build"})
        local kept = evaluate.specialize(core, "f", nil, {
            module = "zz",
            path = "zz.nupp",
            profile = "build",
            cache = c
        })
        test.eq(cache.encode(kept.graph or kept.values), cache.encode(alone.graph or alone.values), text)
    end

    return cache.stats(c).hits > 0
end

-- The rules read the checked type of an expression, not only of a variable: a
-- constant's says whether its bits are a signed or an unsigned word.
function M.cacheKeysHoldTheTypesOfExpressions()
    -- The same bits at the same columns.
    local signed = "local function f(x: int64): boolean\n    return 0xffffffffffffffff    < 0x1\nend\nreturn f\n"
    local unsigned = "local function f(x: int64): boolean\n    return 0xffffffffffffffffULL < 0x1ULL\nend\nreturn f\n"
    test(sharesAnEntry(signed, signed), "equal bodies share an entry")
    test(not sharesAnEntry(signed, unsigned), "a literal's type is part of the key")

    local constants = "const K: %s = 0xffffffffffffffff%s\nconst L: %s = 0x1%s\n"
        .. "local function f(x: int64): boolean\n    return K < L\nend\nreturn f\n"
    test(
        not sharesAnEntry(
            constants:format("int64 ", "   ", "int64 ", "   "),
            constants:format("uint64", "ULL", "uint64", "ULL")
        ),
        "a module constant's type is part of the key"
    )
    local callee = "local function g(x: int64): boolean return 0xffffffffffffffff%s < 0x1%s end\n"
        .. "local function f(x: int64): boolean\n    return g(x)\nend\nreturn f\n"
    test(
        not sharesAnEntry(callee:format("   ", "   "), callee:format("ULL", "ULL")),
        "so is the type of a constant in a function it calls"
    )
end

-- A graph starts at its function's place, which its body's places do not say.
function M.cacheKeysHoldWhereAFunctionIs()
    local body = "    return x + 1\nend\nreturn f\n"
    local header = "local function f(x: int64): int64\n"
    test(not sharesAnEntry(header .. "\n" .. body, "\n" .. header .. body), "a moved function is another key")
end

-- A record's methods and defaults reach a body that only names the record.
function M.cacheKeysHoldTheRecordsABodyNames()
    local text = "local record Pair\n    left: integer\n    function sum(self): integer return self.left + %d end\nend\n"
        .. "local function f(x: integer): integer\n    return Pair(left = x).left\nend\nreturn f\n"
    local c = cache.new({entries = 4, bytes = 1 << 20})

    local function keyed(by)
        local core = load(nil, "zz", text:format(by)).core
        return cache.key(c, core, core.byName.f, {}, "build")
    end

    test.eq(keyed(1), keyed(1), "equal modules are one key")
    test(keyed(1) ~= keyed(2), "a method of a record the body names is part of the key")
end

-- A function a body makes has a body of its own, which the making does not hold.
function M.cacheKeysHoldTheFunctionsABodyMakes()
    local text = "local function f(x: integer): integer\n"
        .. "    local function g(y: integer): integer return y + %d end\n    return g(x)\nend\nreturn f\n"
    local c = cache.new({entries = 4, bytes = 1 << 20})

    local function keyed(by)
        local core = load(nil, "zz", text:format(by)).core
        return cache.key(c, core, core.byName.f, {}, "build")
    end

    test.eq(keyed(1), keyed(1), "equal functions are one key")
    test(keyed(1) ~= keyed(2), "the body of a function it makes is part of the key")
end

-- What a caller does to its graph does not reach what the cache retains.
function M.aRetainedGraphIsTheCachesOwn()
    local c = cache.new({entries = 4, bytes = 1 << 20})
    local first = specialize("sumTimes", nil, "build", {cache = c})
    local want = cache.encode(first.graph)
    first.graph.blocks[1].term = nil
    local second = specialize("sumTimes", nil, "build", {cache = c})
    test.eq(cache.encode(second.graph), want, "the caller that stored it changed its own graph")
    second.graph.blocks[1].op[1] = "Changed"
    test.eq(cache.encode(specialize("sumTimes", nil, "build", {cache = c}).graph), want, "so did one it answered")
    test.eq(cache.stats(c).hits, 2)
end

-- Bullet 3: retention stays under the bounds while fresh keys stream past.
function M.retentionStaysBoundedUnderFreshKeys()
    local first = specialize("sumTimes", {nil, 1}, "build")
    local one = #cache.encode(first.graph)
    local limits = {entries = 3, bytes = one * 3}
    local c = cache.new(limits)
    for n = 1, 40 do
        local r = specialize("sumTimes", {nil, n}, "build", {cache = c})
        test.eq(execute(r.graph, {3}, {}, {remaining = -1, count = 0}), interpreted("sumTimes", {3, n}))
        local s = cache.stats(c)
        test(
            s.entries <= limits.entries and s.bytes <= limits.bytes,
            string.format("after %d keys: %d entries, %d bytes", n, s.entries, s.bytes)
        )
    end
    local s = cache.stats(c)
    test.eq(s.stored, 40)
    test(s.evicted >= 37, "the least recently used entries went")
    test.eq(s.stored - s.evicted, s.entries, "every entry not retained was evicted")
    -- An entry past the byte bound is not retained; the caller keeps its
    -- result.
    local tiny = cache.new({entries = 8, bytes = one - 1})
    for _ = 1, 3 do
        local r = specialize("sumTimes", {nil, 2}, "build", {cache = tiny})
        test.eq(execute(r.graph, {4}, {}, {remaining = -1, count = 0}), 12)
    end
    local t = cache.stats(tiny)
    test.eq(t.entries, 0)
    test.eq(t.refused, 3, "each request falls back to computing it")
    -- Recency, not insertion, decides: a key kept warm survives.
    local warm = cache.new({entries = 2, bytes = 1 << 20})
    cache.store(warm, "a", {}, 1)
    cache.store(warm, "b", {}, 1)
    cache.lookup(warm, "a")
    cache.store(warm, "c", {}, 1)
    test(cache.lookup(warm, "a") ~= nil and cache.lookup(warm, "b") == nil, "the least recently used entry is evicted")
end

-- Bullet 4: two builds are byte-identical, and inlined calls still charge.
function M.twoBuildsAreByteIdenticalAndInlinedCallsCharge()
    local function build(loaded)
        local parts = {}
        for _, profile in ipairs({"build", "jit"}) do
            local graphs = {}
            for _, name in ipairs(loaded.order) do
                local ok = pcall(
                    evaluate.compileAll,
                    loaded.core,
                    name,
                    {module = "pepolicy", path = "pepolicy.nupp", profile = profile},
                    graphs
                )
                if not ok then
                    graphs[name] = nil
                end
            end
            for _, name in ipairs(loaded.order) do
                parts[
                    #parts + 1
                ] = profile .. "/" .. name .. "=" .. (graphs[name] and cache.encode(graphs[name]) or "-")
            end
            for _, case in ipairs({{"sumTimes", {nil, 6}}, {"countTo", {nil, 9}}, {"firstAbove", {nil, 5}}}) do
                local r = evaluate.specialize(loaded.core, case[1], case[2], {
                    module = "pepolicy",
                    path = "pepolicy.nupp",
                    profile = profile
                })
                parts[#parts + 1] = cache.encode(r.graph)
            end
        end

        return table.concat(parts, "\n")
    end

    local text = source(CORPUS .. "policy.nupp")
    local a = build(load(nil, "pepolicy", text))
    local b = build(load(nil, "pepolicy", text))
    test(#a > 1000, "the build encodes its graphs")
    test(a == b, "two builds of the same input are byte-identical")

    local g = specialize("quad", nil, "build").graph
    test.eq(select(3, size(g)), 0, "twice is inlined")
    test.eq(safepoints(g, "call", true), 2, "each inlined call keeps its charge")
    for _, x in ipairs({0, 5, -3}) do
        local budget = {remaining = -1, count = 0}
        test.eq(execute(g, {x}, {}, budget), interpreted("quad", {x}))
        local charges = {remaining = -1, count = 0}
        interpretUnder(corpus.core, "quad", {x}, charges)
        test.eq(budget.count, charges.count, "the graph charges what the interpreter does")
        test.eq(budget.count, 2)
    end
end

-- Bullet 5: unrolled loops, loops run now and inlined calls charge and poll
-- per original iteration and call; on every short slice the graph parks at
-- the interpreter's charge with the same visible state.
function M.shortSlicesParkWhereTheInterpreterDoes()
    local cases = {
        {"jit unrolled", "sumTimes", {nil, 5}, "jit", {{2}, {-3}}},
        {"jit partly unrolled", "sumTimes", {nil, 20}, "jit", {{1}}},
        {"jit unrolled break", "firstAbove", {nil, 6}, "jit", {{2}, {3}, {0}}},
        {"build residual loop", "sumTimes", {nil, nil}, "build", {{2, 4}}},
        {"build run now", "countTo", {nil, 6}, "build", {{5}}},
        {"build run now past the budget", "countTo", {nil, 9}, "build", {{5}}, {limits = {work = 3}}},
        {"build inlined", "quad", {nil}, "build", {{4}}},
        {"jit inlined branching callee", "walk", {nil, nil}, "jit", {{3, 4}}},
        {"build called branching callee", "walk", {nil, nil}, "build", {{3, 4}}},
        {"build inlined test", "countPositive", {nil, nil}, "build", {{3, 5}}},
        {"build residual recursion", "descend", {nil}, "build", {{4}}}
    }
    local graphs = generic("build")
    local parked = 0
    for _, case in ipairs(cases) do
        local label, name, known, profile, inputs, extra = table.unpack(case)
        local knownArgs = {}
        for i, v in pairs(known) do
            knownArgs[i] = v
        end
        local r = specialize(name, knownArgs, profile, extra)
        graph.verify(r.graph)
        for _, dynamic in ipairs(inputs) do
            local full, j = {}, 0
            local arity = #corpus.core.byName[name].params
            for i = 1, arity do
                if knownArgs[i] ~= nil then
                    full[i] = knownArgs[i]
                else
                    j = j + 1
                    full[i] = dynamic[j]
                end
            end
            parked = parked + slices(label, r.graph, graphs, name, full, dynamic)
        end
    end
    test(parked >= 60, "the slices parked only " .. parked .. " times")
end

return M
