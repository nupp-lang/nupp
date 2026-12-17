-- The partial evaluator's graph builder: on-demand SSA, closed blocks, known
-- values across joins, structured region identities and linear build time.
-- A small semantics over a test-only statement form drives the builder as
-- the semantics layer will, and each graph runs against a direct
-- interpretation of the same program.
local test = require("assert")
local builder = require("nupp.compiler.pe.builder")
local graph = require("nupp.compiler.vm.graph")
local graphimage = require("nupp.compiler.vm.graphimage")
local regions = require("nupp.compiler.vm.regions")
local M = {}

-- Known values are boxed, so a number is always a graph value id.
local function K(v)
    return {k = v}
end

local NATIVE = {
    kindOf = function(known)
        return type(known.k) == "boolean" and "boolean" or "int64"
    end,
    same = function(a, b)
        return a.k == b.k
    end,
    materialize = function(b, known)
        if type(known.k) == "boolean" then
            return builder.emit(b, "NativeBoolean", {known.k}, "boolean")
        end
        return builder.emit(b, "NativeConstant", {tostring(known.k)}, "int64")
    end
}

local ARITHMETIC = {["+"] = "IAdd", ["-"] = "ISub", ["*"] = "NativeIMul"}
local GUEST = {["+"] = "Add", ["-"] = "Sub", ["*"] = "Mul", ["<"] = "Lt"}

-- The numbers a guest graph's programs name, as its constant pool.
local function number(g, value)
    local constants = g.constants
    constants[#constants + 1] = {kind = "num", value = value}

    return {#constants - 1}
end

local FOLD = {
    ["+"] = function(a, b)
        return a + b
    end,
    ["-"] = function(a, b)
        return a - b
    end,
    ["*"] = function(a, b)
        return a * b
    end,
    ["<"] = function(a, b)
        return a < b
    end
}

-- The variables a statement list writes, nested lists included.
local function written(stats, into)
    for _, s in ipairs(stats) do
        if s[1] == "set" then
            into[s[2]] = true
        elseif s[1] == "if" then
            written(s[3], into)
            written(s[4] or {}, into)
        elseif s[1] == "while" or s[1] == "inline" then
            written(s[3], into)
        end
    end

    return into
end

-- Programs: expressions {"k", n}, {"p", i}, {"v", var}, {op, a, b} and
-- {"and", a, b}; statements {"set", var, e}, {"if", c, then, else},
-- {"while", c, body}, {"break"}, {"continue"} and {"return", e}.
local function compile(program, nparams, options)
    options = options or {}
    local kinds = {}
    for i = 1, nparams do
        kinds[i] = "int64"
    end
    -- A guest graph, for the graph image: every value is tagged and nothing
    -- is known, so a constant or parameter is an instruction.
    local guest = options.guest
    local g = guest and graph.new(0) or graph.newNative(kinds, options.result or "int64", "leaf")
    if guest then
        g.name = "guest"
    end
    local b = guest and builder.new(g) or builder.new(g, NATIVE)
    local loops = {}

    local function lift(v)
        if type(v) == "table" then
            return NATIVE.materialize(b, v)
        end
        return v
    end

    local eval
    eval = function(e)
        local tag = e[1]
        if guest and (tag == "k" or tag == "p") then
            return builder.emit(b, "K", number(g, tag == "k" and e[2] or 7 * e[2]))
        elseif tag == "k" then
            return K(e[2])
        elseif tag == "p" then
            return e[2]
        elseif tag == "v" then
            return builder.read(b, e[2])
        elseif tag == "and" then
            local left = eval(e[2])
            if type(left) == "table" then
                return left.k and eval(e[3]) or left
            end
            local join = builder.temp(b)
            builder.write(b, join, left)
            local sel = builder.select(b, left)
            builder.arm(b, sel, 1)
            builder.write(b, join, eval(e[3]))
            builder.join(b, sel)
            return builder.read(b, join)
        end
        local x, y = eval(e[2]), eval(e[3])
        if type(x) == "table" and type(y) == "table" then
            return K(FOLD[tag](x.k, y.k))
        end
        if guest then
            return builder.emit(b, GUEST[tag], {x, y})
        elseif ARITHMETIC[tag] then
            return builder.emit(b, ARITHMETIC[tag], {lift(x), lift(y)}, "int64")
        end

        return builder.emit(b, "NativeICmp", {lift(x), lift(y), tag}, "boolean")
    end

    local exec
    exec = function(stats)
        for _, s in ipairs(stats) do
            if not builder.reachable(b) then
                return
            end
            if s.line then
                builder.position(b, s.line, 1)
            end
            local tag = s[1]
            if tag == "set" then
                builder.write(b, s[2], eval(s[3]))
            elseif tag == "if" then
                local c = eval(s[2])
                if type(c) == "table" then
                    exec(c.k and s[3] or s[4] or {})
                else
                    local sel = builder.select(b, c)
                    if #s[3] > 0 then
                        builder.arm(b, sel, 1)
                        exec(s[3])
                    end
                    if s[4] and #s[4] > 0 then
                        builder.arm(b, sel, 2)
                        exec(s[4])
                    end
                    builder.join(b, sel)
                end
            elseif tag == "while" then
                local lp = builder.loop(b, written(s[3], {}))
                local c = eval(s[2])
                if type(c) ~= "table" then
                    builder.test(b, lp, c)
                elseif not c.k then
                    builder.breakLoop(b, lp)
                end
                loops[#loops + 1] = lp
                exec(s[3])
                loops[#loops] = nil
                builder.endLoop(b, lp)
            elseif tag == "break" then
                builder.breakLoop(b, loops[#loops])
            elseif tag == "continue" then
                builder.continueLoop(b, loops[#loops])
            elseif tag == "return" then
                builder.ret(b, s[2] and lift(eval(s[2])) or nil)
            elseif tag == "inline" then
                builder.enterFrame(b, s[2])
                exec(s[3])
                builder.leaveFrame(b)
            else
                error("statement " .. tostring(tag))
            end
        end
    end

    exec(program)
    if builder.reachable(b) then
        if options.result == "nil" then
            builder.ret(b, nil)
        elseif guest then
            builder.ret(b, builder.emit(b, "K", number(g, 0)))
        else
            builder.ret(b, lift(K(0)))
        end
    end
    builder.finish(b)
    graph.verify(g)

    return g, b
end

-- Direct interpretation, the oracle.
local function interpret(program, args)
    local vars = {}
    local eval
    eval = function(e)
        local tag = e[1]
        if tag == "k" then
            return e[2]
        elseif tag == "p" then
            return args[e[2]]
        elseif tag == "v" then
            assert(vars[e[2]] ~= nil, "unset variable")
            return vars[e[2]]
        elseif tag == "and" then
            return eval(e[2]) and eval(e[3])
        end

        return FOLD[tag](eval(e[2]), eval(e[3]))
    end
    local BREAK, CONTINUE, RETURN = {}, {}, {}
    local result
    local exec
    exec = function(stats)
        for _, s in ipairs(stats) do
            local tag = s[1]
            if tag == "set" then
                vars[s[2]] = eval(s[3])
            elseif tag == "if" then
                local out = exec(eval(s[2]) and s[3] or s[4] or {})
                if out then
                    return out
                end
            elseif tag == "while" then
                while eval(s[2]) do
                    local out = exec(s[3])
                    if out == BREAK then
                        break
                    elseif out == RETURN then
                        return out
                    end
                end
            elseif tag == "break" then
                return BREAK
            elseif tag == "continue" then
                return CONTINUE
            elseif tag == "return" then
                result = s[2] and eval(s[2]) or nil
                return RETURN
            elseif tag == "inline" then
                local out = exec(s[3])
                if out then
                    return out
                end
            end
        end
    end
    if exec(program) ~= RETURN then
        result = 0
    end

    return result
end

local COMPARE = {
    ["<"] = function(a, b)
        return a < b
    end
}

-- Runs a native graph over the operations the semantics above emits.
local function execute(g, args)
    local values = {}
    for i, v in ipairs(args) do
        values[i] = v
    end
    local block = g.blocks[1]
    local steps = 0
    while true do
        for i, op in ipairs(block.op) do
            local a = block.args[i]
            local result
            if op == "NativeConstant" then
                result = math.tointeger(tonumber(a[1]))
            elseif op == "NativeBoolean" then
                result = a[1]
            elseif op == "IAdd" then
                result = values[a[1]] + values[a[2]]
            elseif op == "ISub" then
                result = values[a[1]] - values[a[2]]
            elseif op == "NativeIMul" then
                result = values[a[1]] * values[a[2]]
            elseif op == "NativeICmp" then
                result = COMPARE[a[3]](values[a[1]], values[a[2]])
            else
                error("execute: " .. op)
            end
            values[block.dst[i]] = result
        end
        local term = block.term
        steps = steps + 1
        if term.kind == "return" then
            return values[term.value]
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
        assert(steps < 1000000, "execute: step limit")
    end
end

local function paramCount(g)
    local n = 0
    for _, b in ipairs(g.blocks) do
        n = n + #b.params
    end

    return n
end

local function instructions(g)
    local n = 0
    for _, b in ipairs(g.blocks) do
        n = n + #b.op
    end

    return n
end

-- Every parameter is one a later read needs: pruning the transport that no
-- block uses downstream finds nothing to remove.
local function minimal(g)
    local before = paramCount(g)
    graph.prune(g)
    graph.verify(g)
    test.eq(paramCount(g), before, "a block parameter nothing reads")
end

local function agrees(program, nparams, inputs)
    local g = compile(program, nparams)
    for _, args in ipairs(inputs) do
        test.eq(execute(g, args), interpret(program, args), "result for " .. table.concat(args, ","))
    end
    minimal(g)

    return g
end

local function v(n)
    return {"v", n}
end

local function p(n)
    return {"p", n}
end

local function k(n)
    return {"k", n}
end

function M.aJoinGetsParametersOnlyForWhatIsReadAfterIt()
    -- x differs by arm and is read after; y differs but is never read again;
    -- z is the same known value on both paths; the parameters travel nowhere.
    local program = {
        {"set", 1, p(1)},
        {"set", 2, k(5)},
        {"set", 3, k(7)},
        {
            "if",
            {"<", p(1), p(2)},
            {{"set", 1, {"+", v(1), k(1)}}, {"set", 2, p(2)}, {"set", 3, k(7)}},
            {{"set", 2, k(9)}}
        },
        {"return", {"+", v(1), v(3)}}
    }
    local g = agrees(program, 2, {{1, 2}, {3, 2}, {-4, -4}})
    test.eq(paramCount(g), 1, "only x needs a parameter at the join")
    local merge = g.blocks[g.blocks[1].region.merge]
    test.eq(#merge.params, 1)
    for _, b in ipairs(g.blocks) do
        if b.id ~= merge.id then
            test.eq(#b.params, 0, "parameters reach only the join")
        end
    end
end

function M.differingKnownValuesAreMaterializedOnTheirEdges()
    local program = {{"if", {"<", p(1), k(0)}, {{"set", 1, k(-1)}}, {{"set", 1, k(1)}}}, {"return", {"*", v(1), p(1)}}}
    local g = agrees(program, 1, {{-3}, {0}, {4}})
    local merge = g.blocks[g.blocks[1].region.merge]
    test.eq(#merge.params, 1)
    for _, b in ipairs(g.blocks) do
        if b.id ~= 1 and b.id ~= merge.id then
            test.eq(b.op[1], "NativeConstant", "each arm materializes its own value")
        end
    end
end

function M.loopsCarryOnlyTheVariablesTheyChange()
    -- i and s change; the bound is a function parameter, read directly; c is
    -- loop-invariant and known, so it stays known and travels nowhere.
    local program = {
        {"set", 1, k(0)},
        {"set", 2, k(0)},
        {"set", 3, k(3)},
        {"set", 4, k(100)},
        {"while", {"<", v(1), p(1)}, {{"set", 1, {"+", v(1), k(1)}}, {"set", 2, {"+", v(2), {"*", v(1), v(3)}}}}},
        {"return", v(2)}
    }
    local g = agrees(program, 1, {{0}, {1}, {10}})
    local header = g.blocks[2]
    test.eq(header.region.kind, "loop")
    test.eq(#header.params, 2, "the header carries i and s")
    -- Closed blocks: the body reads both from the header and the exit reads
    -- s, so each carries them in; nothing carries the bound, c or var 4.
    test.eq(#g.blocks[3].params, 2)
    test.eq(paramCount(g), 5)
end

function M.valuesUsedAcrossBlocksAreThreadedThroughTheBlocksBetween()
    -- t is computed before the short-circuit and read after its join, and
    -- before a loop and read inside and after it.
    local program = {
        {"set", 1, {"*", p(1), p(2)}},
        {"set", 2, {"and", {"<", p(1), p(2)}, {"<", p(2), k(10)}}},
        {"set", 3, k(0)},
        {"if", v(2), {{"set", 3, v(1)}}},
        {"set", 4, k(0)},
        {"while", {"<", v(4), k(3)}, {{"set", 4, {"+", v(4), k(1)}}, {"set", 3, {"+", v(3), v(1)}}}},
        {"return", {"+", v(3), v(1)}}
    }
    agrees(program, 2, {{1, 2}, {2, 1}, {3, 30}, {-2, 5}})
end

function M.breaksContinuesAndReturnsKeepTheirValues()
    local program = {
        {"set", 1, k(0)},
        {"set", 2, k(0)},
        {
            "while",
            {"<", v(1), p(1)},
            {
                {"set", 1, {"+", v(1), k(1)}},
                {"if", {"<", v(1), k(3)}, {{"continue"}}},
                {"if", {"<", p(2), v(1)}, {{"break"}}},
                {"set", 2, {"+", v(2), v(1)}},
                {"if", {"<", k(50), v(2)}, {{"return", {"-", k(0), v(2)}}}}
            }
        },
        {"return", {"+", {"*", v(2), k(1000)}, v(1)}}
    }
    agrees(program, 2, {{0, 0}, {5, 100}, {10, 6}, {20, 100}, {2, 0}})
end

function M.nestedLoopsAndLoopsThatNeverGoRound()
    local program = {
        {"set", 1, k(0)},
        {"set", 2, k(0)},
        {
            "while",
            {"<", v(1), p(1)},
            {
                {"set", 1, {"+", v(1), k(1)}},
                {"set", 3, k(0)},
                {"while", {"<", v(3), v(1)}, {{"set", 3, {"+", v(3), k(1)}}, {"set", 2, {"+", v(2), v(3)}}}},
                {"while", {"<", v(2), p(2)}, {{"set", 2, {"+", v(2), p(1)}}, {"break"}}}
            }
        },
        {"return", v(2)}
    }
    agrees(program, 2, {{0, 0}, {3, 0}, {4, 50}, {6, 1000}})
end

-- The loop region enclosing region `i` of tree `r`, or nil.
local function enclosingLoop(r, i)
    local at = r.parents[i]
    while at ~= 0 and r.kinds[at] ~= "loop" do
        at = r.parents[at]
    end

    return at ~= 0 and at or nil
end

-- The graph image's region tree and the GPU walk over the same graph: both
-- take it and name the same loops, arms, joins and exits. Returns the tree,
-- the events and a count of each kind of arm and event.
local function consumers(g)
    local r = graph.regions(g)
    local walked = regions.events(g)
    local seen = {}
    for i = 1, walked.count do
        seen[walked.kinds[i]] = (seen[walked.kinds[i]] or 0) + 1
    end
    -- Every block is in one region and walked once.
    local visited = {}
    for i = 1, walked.count do
        if walked.kinds[i] == "block" then
            local id = walked.blocks[i].id
            test(not visited[id], "a block the GPU walk visits twice")
            visited[id] = true
        end
    end
    for _, b in ipairs(g.blocks) do
        test(r.blockRegion[b.id] ~= nil and visited[b.id], "a block a consumer does not reach")
    end
    -- A loop is its header's test: the entry is the true edge, the merge the
    -- false edge, and the continue block the one back edge.
    local loops, nloops, arms = {}, 0, 0
    for i = 1, r.count do
        if r.kinds[i] == "loop" then
            local header = g.blocks[r.heads[i]]
            loops[header.id], nloops = i, nloops + 1
            test.eq(header.region.kind, "loop")
            test.eq(header.term.kind, "branch", "the header is the test")
            test.eq(r.entries[i], header.term.edges[1].target, "the entry is the test's true edge")
            test.eq(r.merges[i], header.term.edges[2].target, "the merge is the test's false edge")
            test.eq(r.merges[i], header.region.merge)
            test.eq(r.continues[i], header.region.continuing)
            local continuing = g.blocks[r.continues[i]]
            test.eq(continuing.term.kind, "jump")
            test.eq(continuing.term.edges[1].target, header.id, "the continue block is the back edge")
            test.eq(r.blockRegion[header.id], i)
            test.eq(r.blockRegion[continuing.id], i)
        elseif r.kinds[i] == "then" or r.kinds[i] == "else" then
            arms = arms + 1
            local head = g.blocks[r.heads[i]]
            local edge = head.term.edges[r.kinds[i] == "then" and 1 or 2]
            test.eq(r.merges[i], head.region.merge)
            if r.entries[i] == 0 then
                -- An empty arm's edge goes straight to the merge, or breaks or
                -- continues the innermost loop.
                local lp = enclosingLoop(r, i)
                local leaves = edge.target == head.region.merge
                    or lp ~= nil and (edge.target == r.merges[lp] or edge.target == r.continues[lp])
                test(leaves, "an empty arm that does not leave")
                seen.emptyArm = (seen.emptyArm or 0) + 1
            else
                test.eq(r.entries[i], edge.target, "an arm's entry is its edge's target")
                test.eq(r.blockRegion[edge.target], i)
            end
        end
    end
    test.eq(seen.loop or 0, nloops, "the walks name the same loops")
    test.eq(2 * (seen["if"] or 0), arms, "two arms for every if")
    test.eq(seen["if"] or 0, seen.endif or 0)
    for i = 1, walked.count do
        local kind, b = walked.kinds[i], walked.blocks[i]
        if kind == "loop" then
            test(loops[b.id] ~= nil, "a GPU loop the region tree does not name")
        elseif kind == "if" then
            test.eq(b.region.kind, "selection")
        elseif kind == "break" or kind == "continue" then
            -- The edge before leaves for the loop's exit or continue block.
            local lp = loops[b.id]
            test(lp ~= nil and walked.kinds[i - 1] == "edge", kind .. " names its loop after the edge")
            local target = walked.edges[i - 1].target
            test.eq(target, kind == "break" and r.merges[lp] or r.continues[lp])
        elseif kind == "return" then
            test.eq(b.term.kind, kind)
        end
    end

    return r, walked, seen
end

local function tree(g)
    return (consumers(g))
end

function M.regionsNameEveryJoinTerminalArmAndLoopIdentity()
    local program = {
        {"set", 1, k(0)},
        {"set", 2, k(0)},
        {
            "while",
            {"<", v(1), p(1)},
            {
                {"set", 1, {"+", v(1), k(1)}},
                {"if", {"and", {"<", v(1), k(3)}, {"<", p(2), v(1)}}, {{"set", 2, {"+", v(2), v(1)}}}}
            }
        },
        {"if", {"<", v(2), k(10)}, {{"return", v(2)}}},
        {"return", k(0)}
    }
    local g = agrees(program, 2, {{0, 0}, {5, 1}, {5, -9}, {2, -1}})
    local r = tree(g)
    -- body, the loop, its if's two arms, the short-circuit's two arms and the
    -- final if's two arms.
    local counts = {}
    for i = 1, r.count do
        counts[r.kinds[i]] = (counts[r.kinds[i]] or 0) + 1
    end
    test.eq(counts.loop, 1)
    test.eq(counts["then"], 3)
    test.eq(counts["else"], 3)
    for i = 1, r.count do
        if r.kinds[i] == "loop" then
            local header = g.blocks[r.heads[i]]
            test.eq(header.region.kind, "loop")
            test.eq(header.term.kind, "branch", "the header is the test")
            test.eq(r.entries[i], header.term.edges[1].target, "the entry is the test's true edge")
            test.eq(r.merges[i], header.term.edges[2].target)
            local continuing = g.blocks[r.continues[i]]
            test.eq(continuing.term.kind, "jump")
            test.eq(continuing.term.edges[1].target, header.id, "the continue block is the back edge")
        end
    end
    -- The short-circuit's false arm is empty: its edge goes straight to the
    -- join, which takes the left operand as its parameter.
    local emptyArms = 0
    for i = 1, r.count do
        if r.entries[i] == 0 then
            emptyArms = emptyArms + 1
            test.eq(g.blocks[r.heads[i]].region.merge, r.merges[i])
        end
    end
    test.eq(emptyArms, 3)
    -- The final if's then arm ends in a return instead of reaching its merge.
    local terminal = 0
    for i = 1, r.count do
        if r.kinds[i] == "then" and r.entries[i] ~= 0 and g.blocks[r.entries[i]].term.kind == "return" then
            terminal = terminal + 1
        end
    end
    test.eq(terminal, 1)
end

function M.armsThatBothReturnLeaveNoMerge()
    local program = {
        {"if", {"<", p(1), k(0)}, {{"return", k(-1)}}, {{"return", p(1)}}},
        {"set", 1, k(5)},
        {"return", v(1)}
    }
    local g = agrees(program, 1, {{-1}, {3}})
    test.eq(g.blocks[1].region.kind, "selection")
    test.eq(g.blocks[1].region.merge, 0, "no path reaches a merge")
    test.eq(#g.blocks, 3, "the entry and the two returning arms")
    -- The region tree ends at the selection: each arm holds its returning
    -- block, names merge 0, and nothing follows.
    local r = tree(g)
    test.eq(r.count, 3, "the body and the two arms")
    test.eq(r.kinds[2], "then")
    test.eq(r.kinds[3], "else")
    for i = 2, 3 do
        test.eq(r.parents[i], 1)
        test.eq(r.heads[i], 1)
        test.eq(r.merges[i], 0)
        test.eq(r.blockRegion[r.entries[i]], i)
        test.eq(g.blocks[r.entries[i]].term.kind, "return")
    end
    test.eq(r.blockRegion[1], 1)
end

function M.nestedSelectionsEndingAnArmShareTheEnclosingMerge()
    -- if a then x = 1 elseif b then x = 2 else x = 3 end: the inner
    -- selection ends the outer one's else arm, so both meet in one block.
    local program = {
        {"set", 1, k(0)},
        {
            "if",
            {"<", p(1), k(0)},
            {{"set", 1, k(1)}},
            {{"if", {"<", p(1), k(5)}, {{"set", 1, k(2)}}, {{"set", 1, k(3)}}}}
        },
        {"return", {"+", v(1), p(1)}}
    }
    local g = agrees(program, 1, {{-1}, {3}, {9}})
    local outer, inner = g.blocks[1].region, nil
    for _, b in ipairs(g.blocks) do
        if b.id ~= 1 and b.region then
            inner = b.region
        end
    end
    test(inner ~= nil, "the inner selection keeps its region")
    test.eq(inner.merge, outer.merge, "one merge for the chain")
    test.eq(#g.blocks[outer.merge].params, 1)
    -- entry, the first arm, the inner test, its two arms and the merge
    test.eq(#g.blocks, 6)
    tree(g)
end

function M.structuredLoopsAndSelectionsWalkForTheGpuConsumer()
    local program = {
        {"set", 1, k(0)},
        {"set", 2, k(0)},
        {
            "while",
            {"<", v(1), p(1)},
            {
                {"set", 1, {"+", v(1), k(1)}},
                {
                    "if",
                    {"and", {"<", v(1), k(3)}, {"<", p(1), k(9)}},
                    {{"set", 2, {"+", v(2), v(1)}}},
                    {{"set", 2, {"-", v(2), k(1)}}}
                }
            }
        }
    }
    local g = compile(program, 1, {result = "nil"})
    local events = regions.events(g)
    local seen = {}
    for i = 1, events.count do
        seen[events.kinds[i]] = (seen[events.kinds[i]] or 0) + 1
    end
    test.eq(seen.loop, 1)
    test.eq(seen.endloop, 1)
    test.eq(seen["if"], 2)
    test.eq(seen.endif, 2)
    test.eq(seen["return"], 1)
end

function M.guestGraphsEncodeThroughTheGraphImage()
    -- A guest graph, whose values are tagged: a counted loop built with no
    -- known values at all.
    local g = graph.new(0)
    g.name = "counted"
    local b = builder.new(g)
    builder.write(b, 1, builder.emit(b, "K", number(g, 0)))
    builder.write(b, 2, builder.emit(b, "K", number(g, 0)))
    local limit = builder.emit(b, "K", number(g, 10))
    local lp = builder.loop(b)
    builder.test(b, lp, builder.emit(b, "Lt", {builder.read(b, 1), limit}))
    local one = builder.emit(b, "K", number(g, 1))
    builder.write(b, 1, builder.emit(b, "Add", {builder.read(b, 1), one}))
    local sel = builder.select(b, builder.emit(b, "Lt", {builder.read(b, 1), builder.emit(b, "K", number(g, 5))}))
    builder.arm(b, sel, 1)
    builder.write(b, 2, builder.emit(b, "Add", {builder.read(b, 2), builder.read(b, 1)}))
    builder.join(b, sel)
    builder.endLoop(b, lp)
    builder.ret(b, builder.read(b, 2))
    builder.finish(b)
    graph.verify(g)
    local tree = graph.regions(g)
    test.eq(tree.count, 4)
    local encoder = graphimage.encoder()
    encoder.add(g)
    -- The loop's limit, defined before it, is carried through the header and
    -- the continue path rather than recomputed.
    test(paramCount(g) >= 3, "the header carries i, s and the limit")
    minimal(g)
end

function M.positionsAndInlinedFramesRideOnEveryInstruction()
    local program = {
        {"set", 1, p(1), line = 3},
        {"inline", {name = "helper"}, {{"set", 1, {"+", v(1), k(2)}, line = 40}}, line = 4},
        {"return", {"*", v(1), k(3)}, line = 5}
    }
    local g = agrees(program, 1, {{1}, {7}})
    test.eq(#g.frames, 1)
    test.eq(g.frames[1].callee.name, "helper")
    test.eq(g.frames[1].parent, 0)
    local entry = g.blocks[1]
    local inlined, outer = 0, 0
    for i = 1, #entry.op do
        local pos = g.positions[entry.pos[i]]
        if entry.frame[i] == 1 then
            inlined = inlined + 1
            test.eq(pos.line, 40)
        else
            outer = outer + 1
            test.eq(pos.line, 5)
        end
    end
    test(inlined > 0 and outer > 0)
    test.eq(g.positions[entry.term.pos].line, 5)
end

function M.readsBeforeWritesAndKindChangesAreRefused()
    local g = graph.newNative({"int64"}, "int64", "leaf")
    local b = builder.new(g, NATIVE)
    local ok, problem = pcall(builder.read, b, 9)
    test(not ok and tostring(problem):find("before", 1, true), tostring(problem))
    builder.write(b, 1, K(1))
    ok, problem = pcall(builder.write, b, 1, K(true))
    test(not ok and tostring(problem):find("changes kind", 1, true), tostring(problem))
end

-- A deterministic generator of programs: `chunks` runs of statements over `width`
-- variables, with nested selections, short-circuits and counted loops.
local function generate(chunks, width, seed)
    local state = seed

    local function rand(n)
        state = (state * 1103515245 + 12345) % 2147483648
        return state % n + 1
    end

    local counters = width

    local function expr(depth)
        local pick = rand(depth > 1 and 3 or 6)
        if pick == 1 then
            return v(rand(width))
        elseif pick == 2 then
            return p(rand(2))
        elseif pick == 3 then
            return k(rand(7) - 3)
        end
        local ops = {"+", "-", "*"}

        return {ops[rand(3)], expr(depth + 1), expr(depth + 1)}
    end

    local function cond()
        local c = {"<", expr(1), expr(1)}
        if rand(4) == 1 then
            return {"and", c, {"<", expr(1), expr(1)}}
        end

        return c
    end

    local function block(depth, budget, inLoop)
        local out = {}
        while budget > 0 do
            local pick = rand(depth < 4 and 10 or 6)
            if pick <= 5 then
                out[#out + 1] = {"set", rand(width), expr(1)}
                budget = budget - 1
            elseif pick == 6 and inLoop and rand(4) == 1 then
                out[#out + 1] = {"if", cond(), {{rand(2) == 1 and "break" or "continue"}}}
                budget = budget - 1
            elseif pick <= 8 then
                local share = math.max(1, budget // 3)
                out[
                    #out + 1
                ] = {
                    "if",
                    cond(),
                    block(depth + 1, share, inLoop),
                    rand(2) == 1 and block(depth + 1, share, inLoop) or nil
                }
                budget = budget - 2 * share
            else
                counters = counters + 1
                local c = counters
                local share = math.max(1, budget // 2)
                out[#out + 1] = {"set", c, k(0)}
                local body = {{"set", c, {"+", v(c), k(1)}}}
                for _, s in ipairs(block(depth + 1, share, true)) do
                    body[#body + 1] = s
                end
                out[#out + 1] = {"while", {"<", v(c), k(rand(3))}, body}
                budget = budget - share
            end
        end

        return out
    end

    local program = {}
    for i = 1, width do
        program[#program + 1] = {"set", i, i % 2 == 0 and p(1) or {"+", p(2), k(i)}}
    end
    -- Chunks of a fixed statement budget, so the code emitted grows with
    -- their number rather than with how one draw happens to nest.
    for _ = 1, chunks do
        for _, s in ipairs(block(1, 12, false)) do
            program[#program + 1] = s
        end
    end
    local sum = v(1)
    for i = 2, width do
        sum = {"+", sum, v(i)}
    end
    program[#program + 1] = {"return", sum}

    return program
end

function M.generatedProgramsAgreeWithInterpretation()
    for seed = 1, 40 do
        local program = generate(3, 6, seed)
        agrees(program, 2, {{0, 0}, {3, -2}, {-5, 7}})
    end
end

-- Encodes the guest graph of `program` through the graph image, whose region
-- tree is the one `consumers` checks, and returns what `consumers` found.
local function encodes(program, nparams)
    local g = compile(program, nparams, {guest = true})
    local _, _, seen = consumers(g)
    local encoder = graphimage.encoder()
    encoder.add(g)
    test(#encoder.finish({}) > 0)

    return seen
end

function M.armsThatBreakOrContinueEndAtTheirLoop()
    local program = {
        {"set", 1, k(0)},
        {"set", 2, k(0)},
        {
            "while",
            {"<", v(1), p(1)},
            {
                {"set", 1, {"+", v(1), k(1)}},
                -- An arm that only continues, and one that only breaks: each
                -- edge goes straight to the loop's continue or exit block.
                {"if", {"<", v(1), k(2)}, {{"continue"}}},
                {"if", {"<", p(2), v(1)}, {{"break"}}},
                -- Arms that both leave, one breaking and one continuing.
                {
                    "if",
                    {"and", {"<", v(2), k(20)}, {"<", k(3), v(1)}},
                    {{"set", 2, {"+", v(2), v(1)}}, {"continue"}},
                    {{"set", 2, {"-", v(2), k(1)}}, {"if", {"<", v(2), k(0)}, {{"break"}}, {{"continue"}}}}
                },
                {"set", 2, k(99)}
            }
        },
        {
            "while",
            {"<", v(2), k(40)},
            {{"set", 2, {"+", v(2), k(7)}}, {"if", {"<", p(1), v(2)}, {{"return", {"*", v(2), k(3)}}}}}
        },
        {"return", {"+", {"*", v(2), k(1000)}, v(1)}}
    }
    local g = agrees(program, 2, {{0, 0}, {5, 100}, {10, 6}, {20, 100}, {2, 0}, {9, 3}})
    local _, _, seen = consumers(g)
    test(seen["break"] >= 2, "arms that break")
    -- Only the first continue is one: the others end arms of selections
    -- whose arms all leave, which stop where the loop body does.
    test.eq(seen.continue, 1, "an arm that continues")
    test(seen["return"] >= 2, "a returning arm inside a loop and the function's return")
    test(seen.emptyArm >= 3, "arms whose edge leaves straight away")
    test.eq(seen.loop, 2)
    local guest = encodes(program, 2)
    test.eq(guest["break"], seen["break"])
    test.eq(guest.continue, seen.continue)
end

function M.generatedProgramsReachEveryConsumer()
    -- Seeded programs nest selections, short-circuits, loops, and arms that
    -- break, continue and return; every graph's regions reach the graph image
    -- and the GPU walk alike.
    local total = {}
    for seed = 1, 40 do
        local program = generate(3, 6, seed)
        local _, _, seen = consumers(compile(program, 2))
        -- The guest graph folds nothing, so its shape may differ.
        encodes(program, 2)
        for kind, count in pairs(seen) do
            total[kind] = (total[kind] or 0) + count
        end
    end
    -- A generated continue usually meets the selection's merge, the loop's
    -- continue block, so the walks see an empty arm rather than a continue;
    -- armsThatBreakOrContinueEndAtTheirLoop has one that is.
    for _, kind in ipairs({"loop", "if", "break", "return", "emptyArm"}) do
        test((total[kind] or 0) > 0, "no generated program has a " .. kind)
    end
end

local function timed(program)
    local best, g, b = math.huge, nil, nil
    for _ = 1, 3 do
        collectgarbage()
        local start = os.clock()
        g, b = compile(program, 2)
        best = math.min(best, os.clock() - start)
    end

    return best, g, b
end

function M.buildTimeGrowsLinearlyWithTheGraphEmitted()
    local rows = {}
    for _, size in ipairs({40, 80, 160, 320}) do
        local program = generate(size, 24, 7)
        local seconds, g, b = timed(program)
        local n = instructions(g)
        rows[#rows + 1] = {size = size, n = n, seconds = seconds, work = builder.stats(b).work}
    end
    local first, last = rows[1], rows[#rows]
    local shown = {}
    for _, row in ipairs(rows) do
        shown[
            #shown + 1
        ] = string.format("%d: %d instructions, %d work, %.1fms", row.size, row.n, row.work, row.seconds * 1e3)
    end
    test(
        last.n >= 6 * first.n,
        "the largest function emits several times the smallest's: " .. table.concat(shown, "; ")
    )
    -- The work the builder does per instruction emitted stays flat: nothing
    -- is copied per branch and no read walks more than the blocks it threads.
    local low, high = math.huge, 0
    for _, row in ipairs(rows) do
        local rate = row.work / row.n
        low, high = math.min(low, rate), math.max(high, rate)
    end
    test(high <= 1.5 * low, string.format("work per instruction ranges %.2f..%.2f", low, high))
    -- Time per instruction, generously bounded so a busy machine passes.
    local firstRate, lastRate = first.seconds / first.n, last.seconds / last.n
    test(
        lastRate <= 3 * firstRate,
        string.format(
            "time per instruction %.2fus at %d, %.2fus at %d",
            firstRate * 1e6,
            first.n,
            lastRate * 1e6,
            last.n
        )
    )
end

return M
