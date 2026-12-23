-- Random programs for the partial evaluator's differential runs, and the
-- shrinker that reduces a failing one.
--
-- A program is a tree of the scalar constructs the evaluator supports --
-- integers, floats and Booleans, locals, `if`, numeric `for`, `while` and
-- `repeat` with `break` and `continue`, calls between functions and bounded
-- self-recursion -- rendered twice: as typed Nupp, which the real front end
-- checks and desugars into the core form, and as plain Lua 5.5, which the
-- reference interpreter runs. Every program terminates on every input: each
-- `while` and `repeat` carries a counter it steps first and stops at a
-- literal bound, each `for` has a literal step and a masked limit, a
-- recursive function's first argument is masked into 0..7 by its callers and
-- decreases by one at its only self-call, and functions call only those
-- declared before them. Integer divisors are never zero and shift counts stay
-- within the word, so nothing raises.
--
-- The tree is what the shrinker edits: `reductions(program)` lists smaller
-- programs, and `shrink` keeps the first that still fails until none does.
-- Loop counters and recursion guards are part of their nodes rather than
-- statements, so no reduction can make a program run forever.
local regex = require("regex")
local NUMBERPATTERN = regex.compile([=[[Een.]]=])

local M = {}

local MAX, MIN = math.maxinteger, math.mininteger

-- A Park-Miller generator, so a seed names the same program on every host.
local function chooser(seed)
    local state = seed % 2147483647
    if state <= 0 then
        state = state + 2147483646
    end

    return function(n)
        state = (state * 48271) % 2147483647
        return state % n + 1
    end
end

M.chooser = chooser

local INTEGERS = {0, 1, 2, 3, 5, 7, 10, 64, 255, 1000, 65536, 123456789, -1, -2, -5, -100, MAX, MIN}
local FLOATS = {0.0, -0.0, 0.5, 1.5, -2.25, 3.0, 1e300, -1e-300, 9007199254740992.0}
local INPUTS = {0, 1, 2, 3, 7, -1, -3, 8, 100, -100, 65535, 9007199254740993, MAX, MIN, MAX - 1, MIN + 1}

local INT_BINARY = {"+", "-", "*", "&", "|", "~", "+", "-", "*"}
local FLOAT_BINARY = {"+", "-", "*", "/"}
local ORDERS = {"==", "~=", "<", "<=", ">", ">="}

local function int(v)
    return {k = "int", v = v}
end

local function bool(v)
    return {k = "bool", v = v}
end

-- Kinds are "int", "float" and "bool"; functions take integers and Booleans
-- and answer one of them, since a native leaf passes no float.
function M.generate(seed, size)
    local pick = chooser(seed)
    size = size or 8
    local counter = 0

    local function fresh(prefix)
        counter = counter + 1
        return prefix .. counter
    end

    local function chance(n)
        return pick(n) == 1
    end

    local functions = {}

    -- The variables in scope, innermost last: name, kind, whether a
    -- statement may assign it.
    local scope

    local function visible(kind, assignable)
        local out = {}
        for _, v in ipairs(scope) do
            if v.t == kind and (not assignable or v.assignable) then
                out[#out + 1] = v
            end
        end

        return out
    end

    local expression

    local function literal(kind)
        if kind == "int" then
            return int(INTEGERS[pick(#INTEGERS)])
        elseif kind == "float" then
            return {k = "float", v = FLOATS[pick(#FLOATS)]}
        end

        return bool(chance(2))
    end

    local function leaf(kind)
        local vars = visible(kind)
        if #vars > 0 and not chance(4) then
            return {k = "var", name = vars[pick(#vars)].name, t = kind}
        end
        if kind == "int" and chance(8) then
            return {k = "global", text = chance(2) and "math.maxinteger" or "math.mininteger", t = "int"}
        end

        return literal(kind)
    end

    -- A call of a function declared earlier, or of the one being written
    -- when it recurses and has no self-call yet outside every loop.
    local function call(kind, depth, fn, loops)
        local candidates = {}
        for i, f in ipairs(functions) do
            if f.result == kind then
                candidates[#candidates + 1] = i
            end
        end
        local self = fn.recursive and fn.result == kind and not fn.selfCall and loops == 0
        if self and (#candidates == 0 or chance(2)) then
            fn.selfCall = true
            local args = {}
            for i = 2, #fn.params do
                args[i - 1] = expression(fn.params[i].t, depth + 1, fn, loops)
            end
            return {k = "call", fn = fn.name, self = true, args = args, t = kind}
        end
        if #candidates == 0 then
            return nil
        end
        local callee = functions[candidates[pick(#candidates)]]
        local args = {}
        for i, p in ipairs(callee.params) do
            args[i] = expression(p.t, depth + 1, fn, loops)
        end

        return {k = "call", fn = callee.name, recursive = callee.recursive, args = args, t = kind}
    end

    expression = function(kind, depth, fn, loops)
        if depth >= 4 or chance(depth + 2) then
            return leaf(kind)
        end
        local roll = pick(10)
        if roll == 1 then
            local c = call(kind, depth, fn, loops)
            if c then
                return c
            end
        end
        if kind == "int" then
            if roll <= 5 then
                local op = INT_BINARY[pick(#INT_BINARY)]
                return {
                    k = "bin",
                    op = op,
                    a = expression("int", depth + 1, fn, loops),
                    b = expression("int", depth + 1, fn, loops),
                    t = "int"
                }
            elseif roll == 6 then
                -- Never zero; -1 reaches the minimum's overflow.
                local divisor
                if chance(2) then
                    divisor = {k = "int", v = ({1, 2, 3, 7, -1, -2, -7, 16})[pick(8)], nonzero = true}
                else
                    divisor = {k = "divisor", a = expression("int", depth + 1, fn, loops), t = "int"}
                end
                return {
                    k = "bin",
                    op = chance(2) and "//" or "%",
                    a = expression("int", depth + 1, fn, loops),
                    b = divisor,
                    t = "int"
                }
            elseif roll == 7 then
                return {
                    k = "bin",
                    op = chance(2) and "<<" or ">>",
                    a = expression("int", depth + 1, fn, loops),
                    b = int(pick(64) - 1),
                    t = "int"
                }
            elseif roll == 8 then
                return {k = "un", op = chance(2) and "-" or "~", a = expression("int", depth + 1, fn, loops), t = "int"}
            end
        elseif kind == "float" then
            if roll <= 4 then
                local op = FLOAT_BINARY[pick(#FLOAT_BINARY)]
                return {
                    k = "bin",
                    op = op,
                    a = expression("float", depth + 1, fn, loops),
                    b = expression(chance(3) and "int" or "float", depth + 1, fn, loops),
                    t = "float"
                }
            elseif roll <= 7 then
                return {
                    k = "bin",
                    op = "/",
                    a = expression("int", depth + 1, fn, loops),
                    b = expression("int", depth + 1, fn, loops),
                    t = "float"
                }
            elseif roll == 8 then
                return {k = "un", op = "-", a = expression("float", depth + 1, fn, loops), t = "float"}
            end
        else
            if roll <= 4 then
                local op = ORDERS[pick(#ORDERS)]
                return {
                    k = "bin",
                    op = op,
                    a = expression("int", depth + 1, fn, loops),
                    b = expression("int", depth + 1, fn, loops),
                    t = "bool"
                }
            elseif roll == 5 then
                -- Floats meet floats, or a known float an integer.
                local op = ORDERS[pick(#ORDERS)]
                if chance(2) then
                    return {
                        k = "bin",
                        op = op,
                        a = expression("float", depth + 1, fn, loops),
                        b = expression("float", depth + 1, fn, loops),
                        t = "bool"
                    }
                end
                return {
                    k = "bin",
                    op = op,
                    a = expression("int", depth + 1, fn, loops),
                    b = literal("float"),
                    t = "bool"
                }
            elseif roll <= 7 then
                return {
                    k = "bin",
                    op = chance(2) and "and" or "or",
                    a = expression("bool", depth + 1, fn, loops),
                    b = expression("bool", depth + 1, fn, loops),
                    t = "bool"
                }
            elseif roll == 8 then
                return {k = "un", op = "not", a = expression("bool", depth + 1, fn, loops), t = "bool"}
            elseif roll == 9 then
                return {
                    k = "bin",
                    op = chance(2) and "==" or "~=",
                    a = expression("bool", depth + 1, fn, loops),
                    b = expression("bool", depth + 1, fn, loops),
                    t = "bool"
                }
            end
        end

        return leaf(kind)
    end

    local KINDS = {"int", "int", "int", "float", "bool"}
    local block

    local function statement(fn, depth, loops, budget)
        local roll = pick(12)
        if roll <= 3 then
            local kind = KINDS[pick(#KINDS)]
            local name = fresh(kind == "int" and "v" or kind == "float" and "x" or "b")
            local s = {k = "local", name = name, t = kind, e = expression(kind, 0, fn, loops)}
            scope[#scope + 1] = {name = name, t = kind, assignable = true}
            return s
        elseif roll <= 6 then
            local kind = KINDS[pick(#KINDS)]
            local targets = visible(kind, true)
            if #targets > 0 then
                return {k = "set", name = targets[pick(#targets)].name, e = expression(kind, 0, fn, loops)}
            end
        elseif roll <= 8 and depth < 3 then
            return {
                k = "if",
                c = expression("bool", 0, fn, loops),
                yes = block(fn, depth + 1, loops, budget // 2),
                no = chance(2) and block(fn, depth + 1, loops, budget // 2) or {}
            }
        elseif roll <= 11 and depth < 3 and loops < 2 then
            local shape = pick(3)
            local body
            if shape == 1 then
                local var = fresh("i")
                local step = ({1, 1, 2, 3, -1, -2})[pick(6)]
                local start = int(pick(7) - 3)
                local stop = {k = "bound", a = expression("int", 1, fn, loops + 1), t = "int"}
                local mark = #scope
                scope[#scope + 1] = {name = var, t = "int"}
                body = block(fn, depth + 1, loops + 1, budget // 2)
                for i = #scope, mark + 1, -1 do
                    scope[i] = nil
                end
                return {k = "for", var = var, start = start, stop = stop, step = step, body = body}
            end
            local counter = fresh("c")
            local bound = pick(6)
            local test = chance(2) and expression("bool", 1, fn, loops + 1) or nil
            body = block(fn, depth + 1, loops + 1, budget // 2)
            return {k = shape == 2 and "while" or "repeat", counter = counter, bound = bound, c = test, body = body}
        elseif loops > 0 and roll == 12 then
            return {k = chance(2) and "break" or "continue"}
        end
        if chance(3) then
            return {k = "return", e = expression(fn.result, 0, fn, loops)}
        end
        local kind = KINDS[pick(#KINDS)]
        local targets = visible(kind, true)
        if #targets > 0 then
            return {k = "set", name = targets[pick(#targets)].name, e = expression(kind, 0, fn, loops)}
        end

        return nil
    end

    -- A statement list; a `break`, `continue` or `return` ends it.
    block = function(fn, depth, loops, budget)
        local out = {}
        local mark = #scope
        local count = pick(math.max(1, math.min(budget, 5)))
        for _ = 1, count do
            local s = statement(fn, depth, loops, budget)
            if s then
                out[#out + 1] = s
                if s.k == "break" or s.k == "continue" or s.k == "return" then
                    break
                end
            end
        end
        for i = #scope, mark + 1, -1 do
            scope[i] = nil
        end

        return out
    end

    local count = pick(3)
    for i = 1, count do
        local fn = {name = "f" .. i, params = {}, result = chance(4) and "bool" or "int"}
        fn.recursive = i < count and chance(2)
        local arity = pick(3)
        for j = 1, arity do
            local kind = (j == 1 or not chance(4)) and "int" or "bool"
            fn.params[j] = {name = (j == 1 and fn.recursive) and "n" or fresh("p"), t = kind}
        end
        if i == count then
            fn.result = chance(4) and "bool" or "int"
        end
        scope = {}
        for j, p in ipairs(fn.params) do
            scope[j] = {name = p.name, t = p.t, assignable = not (j == 1 and fn.recursive)}
        end
        if fn.recursive then
            fn.base = expression(fn.result, 1, fn, 1)
        end
        fn.body = block(fn, 0, 0, size)
        local last = fn.body[#fn.body]
        if not last or last.k ~= "return" then
            fn.body[#fn.body + 1] = {k = "return", e = expression(fn.result, 0, fn, 0)}
        end
        fn.selfCall = nil
        functions[i] = fn
    end

    return {seed = seed, functions = functions, entry = functions[#functions].name}
end

-- Inputs for the entry's parameters: `count` vectors drawn from the edges.
function M.inputs(program, seed, count)
    local pick = chooser(seed * 7919 + 13)
    local entry = program.functions[#program.functions]
    local out = {}
    for i = 1, count do
        local args = {}
        for j, p in ipairs(entry.params) do
            if p.t == "bool" then
                args[j] = pick(2) == 1
            else
                args[j] = INPUTS[pick(#INPUTS)]
            end
        end
        out[i] = args
    end

    return out
end

-- Rendering. Every compound expression is parenthesized, so the two
-- languages' precedence never matters.

local function number(v)
    if math.type(v) == "integer" then
        if v == MIN then
            return "math.mininteger"
        end
        return v < 0 and "(" .. tostring(v) .. ")" or tostring(v)
    end
    local text = string.format("%.17g", v)
    if not NUMBERPATTERN:test(text) then
        text = text .. ".0"
    end
    if v < 0 or (v == 0 and 1 / v < 0) then
        return "(-" .. text:cutprefix("-") .. ")"
    end

    return text
end

local renderExpression

local function renderCall(e, lua, fn)
    local args = {}
    local callee = e.fn
    if e.self then
        args[1] = "(n - 1)"
        for i, a in ipairs(e.args) do
            args[i + 1] = renderExpression(a, lua, fn)
        end
    else
        for i, a in ipairs(e.args) do
            local text = renderExpression(a, lua, fn)
            if i == 1 and e.recursive then
                text = "(" .. text .. " & 7)"
            end
            args[i] = text
        end
    end

    return callee .. "(" .. table.concat(args, ", ") .. ")"
end

renderExpression = function(e, lua, fn)
    local k = e.k
    if k == "int" or k == "float" then
        return number(e.v)
    elseif k == "bool" then
        return tostring(e.v)
    elseif k == "var" then
        return e.name
    elseif k == "global" then
        return e.text
    elseif k == "un" then
        local sep = e.op == "not" and " " or ""
        return "(" .. e.op .. sep .. renderExpression(e.a, lua, fn) .. ")"
    elseif k == "bin" then
        return "(" .. renderExpression(e.a, lua, fn) .. " " .. e.op .. " " .. renderExpression(e.b, lua, fn) .. ")"
    elseif k == "divisor" then
        return "((" .. renderExpression(e.a, lua, fn) .. " & 7) + 1)"
    elseif k == "bound" then
        return "((" .. renderExpression(e.a, lua, fn) .. " & 15) - 4)"
    elseif k == "call" then
        return renderCall(e, lua, fn)
    end
    error("render: expression " .. tostring(k))
end

local TYPES = {int = "int64", float = "float64", bool = "boolean"}

local function render(program, lua)
    local lines = {}
    local depth = 0
    local labels = 0
    local loopLabels = {}

    local function emit(text)
        lines[#lines + 1] = string.rep("    ", depth) .. text
    end

    local renderBlock

    -- A loop body; Lua spells `continue` as a jump to the end of it.
    local function loopBody(body, fn, prefix)
        labels = labels + 1
        local label = "continue" .. labels
        loopLabels[#loopLabels + 1] = label
        depth = depth + 1
        if prefix then
            emit(prefix)
        end
        if lua then
            emit("do")
            depth = depth + 1
        end
        renderBlock(body, fn)
        if lua then
            depth = depth - 1
            emit("end")
            emit("::" .. label .. "::")
        end
        depth = depth - 1
        loopLabels[#loopLabels] = nil
    end

    local function statement(s, fn)
        local k = s.k

        local function e(x)
            return renderExpression(x, lua, fn)
        end

        if k == "local" then
            emit("local " .. s.name .. (lua and "" or ": " .. TYPES[s.t]) .. " = " .. e(s.e))
        elseif k == "set" then
            emit(s.name .. " = " .. e(s.e))
        elseif k == "if" then
            emit("if " .. e(s.c) .. " then")
            depth = depth + 1
            renderBlock(s.yes, fn)
            depth = depth - 1
            if #s.no > 0 then
                emit("else")
                depth = depth + 1
                renderBlock(s.no, fn)
                depth = depth - 1
            end
            emit("end")
        elseif k == "for" then
            emit("for " .. s.var .. " = " .. e(s.start) .. ", " .. e(s.stop) .. ", " .. number(s.step) .. " do")
            loopBody(s.body, fn)
            emit("end")
        elseif k == "while" then
            emit("local " .. s.counter .. (lua and "" or ": int64") .. " = 0")
            local test = s.counter .. " < " .. s.bound
            if s.c then
                test = test .. " and " .. e(s.c)
            end
            emit("while " .. test .. " do")
            loopBody(s.body, fn, s.counter .. " = " .. s.counter .. " + 1")
            emit("end")
        elseif k == "repeat" then
            emit("local " .. s.counter .. (lua and "" or ": int64") .. " = 0")
            emit("repeat")
            loopBody(s.body, fn, s.counter .. " = " .. s.counter .. " + 1")
            local test = s.counter .. " >= " .. s.bound
            if s.c then
                test = test .. " or " .. e(s.c)
            end
            emit("until " .. test)
        elseif k == "break" then
            emit("break")
        elseif k == "continue" then
            if lua then
                emit("goto " .. loopLabels[#loopLabels])
            else
                emit("continue")
            end
        elseif k == "return" then
            emit("return " .. e(s.e))
        else
            error("render: statement " .. tostring(k))
        end
    end

    renderBlock = function(stats, fn)
        for _, s in ipairs(stats) do
            statement(s, fn)
        end
    end

    for i, fn in ipairs(program.functions) do
        if i > 1 then
            emit("")
        end
        local params = {}
        for j, p in ipairs(fn.params) do
            params[j] = p.name .. (lua and "" or ": " .. TYPES[p.t])
        end
        emit(
            "local function " .. fn.name .. "(" .. table.concat(
                params,
                ", "
            ) .. ")" .. (lua and "" or ": " .. TYPES[fn.result])
        )
        depth = 1
        if fn.recursive then
            emit("if n <= 0 then")
            depth = 2
            emit("return " .. renderExpression(fn.base, lua, fn))
            depth = 1
            emit("end")
        end
        renderBlock(fn.body, fn)
        depth = 0
        emit("end")
    end
    if lua then
        emit("")
        emit("return " .. program.entry)
    end

    return table.concat(lines, "\n") .. "\n"
end

function M.nupp(program)
    return render(program, false)
end

function M.lua(program)
    return render(program, true)
end

-- Copies, so a reduction never edits the program it came from.
local function copy(x)
    if type(x) ~= "table" then
        return x
    end
    local out = {}
    for k, v in pairs(x) do
        out[k] = copy(v)
    end

    return out
end

M.copy = copy

-- The size a reduction must lower: nodes first, then how far literals are
-- from zero, so replacing 123456789 by 0 counts as progress.
function M.measure(program)
    local nodes, magnitude = 0, 0

    local function walk(x)
        if type(x) ~= "table" then
            return
        end
        if x.k then
            nodes = nodes + 1
            if x.k == "int" and x.v ~= 0 then
                local w = math.abs(x.v + 0.0)
                while w >= 1 do
                    magnitude, w = magnitude + 1, w / 2
                end
                magnitude = magnitude + 1
            elseif x.k == "float" and x.v ~= 0 then
                magnitude = magnitude + 1
            elseif x.k == "bool" and x.v then
                magnitude = magnitude + 1
            end
            if x.bound then
                magnitude = magnitude + x.bound
            end
        end
        for key, v in pairs(x) do
            if key ~= "params" then
                walk(v)
            end
        end
    end

    walk(program.functions)
    nodes = nodes + #program.functions * 4

    return nodes, magnitude
end

-- Every program one edit smaller than `program`. Some do not check, which the
-- caller finds out by checking them; they are cheap to throw away.
function M.reductions(program)
    local out = {}

    local function add(p)
        out[#out + 1] = p
    end

    -- An edit is a path to a list or a node and a function that rewrites a
    -- copy at that path.
    local function at(p, path)
        local x = p
        for _, key in ipairs(path) do
            x = x[key]
        end

        return x
    end

    local function edit(path, f)
        local p = copy(program)
        local parent = at(p, {table.unpack(path, 1, #path - 1)})
        if f(parent, path[#path], p) ~= false then
            add(p)
        end
    end

    -- Drop a function nothing else may need: the checker refuses it if
    -- something calls it.
    for i = 1, #program.functions - 1 do
        local p = copy(program)
        table.remove(p.functions, i)
        add(p)
    end

    local function literalsFor(t)
        if t == "int" then
            return {int(0), int(1)}
        elseif t == "float" then
            return {{k = "float", v = 0.0}}
        end

        return {bool(false), bool(true)}
    end

    local exprPaths = {}

    local function walkExpression(e, path)
        exprPaths[#exprPaths + 1] = {path = path, e = e}
        for _, key in ipairs({"a", "b"}) do
            if type(e[key]) == "table" and e[key].k then
                local sub = {table.unpack(path)}
                sub[#sub + 1] = key
                walkExpression(e[key], sub)
            end
        end
        if e.k == "call" then
            for i, a in ipairs(e.args) do
                local sub = {table.unpack(path)}
                sub[#sub + 1] = "args"
                sub[#sub + 1] = i
                walkExpression(a, sub)
            end
        end
    end

    local statementLists = {}

    local function walkBlock(stats, path)
        statementLists[#statementLists + 1] = {path = path, stats = stats}
        for i, s in ipairs(stats) do
            local here = {table.unpack(path)}
            here[#here + 1] = i
            for _, key in ipairs({"e", "c", "start", "stop"}) do
                if type(s[key]) == "table" then
                    local sub = {table.unpack(here)}
                    sub[#sub + 1] = key
                    walkExpression(s[key], sub)
                end
            end
            for _, key in ipairs({"yes", "no", "body"}) do
                if s[key] then
                    local sub = {table.unpack(here)}
                    sub[#sub + 1] = key
                    walkBlock(s[key], sub)
                end
            end
        end
    end

    for i, fn in ipairs(program.functions) do
        walkBlock(fn.body, {"functions", i, "body"})
        if fn.base then
            walkExpression(fn.base, {"functions", i, "base"})
        end
    end

    -- Statements: delete one, or splice in an `if` arm or a loop body.
    for _, list in ipairs(statementLists) do
        for i, s in ipairs(list.stats) do
            local isLast = i == #list.stats and #list.path == 3
            local path = {table.unpack(list.path)}
            path[#path + 1] = i
            if not isLast then
                edit(path, function(stats, index)
                    table.remove(stats, index)
                end)
            end
            for _, key in ipairs({"yes", "no", "body"}) do
                if s[key] and (#s[key] > 0 or not isLast) then
                    edit(path, function(stats, index)
                        local inner = stats[index][key]
                        table.remove(stats, index)
                        for j = #inner, 1, -1 do
                            table.insert(stats, index, inner[j])
                        end
                    end)
                end
            end
            if s.k == "if" and #s.no > 0 then
                edit(path, function(stats, index)
                    stats[index].no = {}
                end)
            end
            if (s.k == "while" or s.k == "repeat") and s.c then
                edit(path, function(stats, index)
                    stats[index].c = nil
                end)
            end
            if (s.k == "while" or s.k == "repeat") and s.bound > 1 then
                edit(path, function(stats, index)
                    stats[index].bound = 1
                end)
            end
        end
    end

    -- Expressions: a literal, a child of the same kind, a smaller literal.
    for _, entry in ipairs(exprPaths) do
        local e, path = entry.e, entry.path
        local t = e.t or (e.k == "int" and "int") or (e.k == "float" and "float") or (e.k == "bool" and "bool")
        if e.k ~= "int" and e.k ~= "float" and e.k ~= "bool" then
            for _, lit in ipairs(literalsFor(t)) do
                edit(path, function(parent, key)
                    parent[key] = copy(lit)
                end)
            end
            for _, key in ipairs({"a", "b"}) do
                local child = e[key]
                if type(child) == "table" and child.k then
                    local ct = child.t or (child.k == "float" and "float") or (child.k == "bool" and "bool") or "int"
                    if ct == t then
                        edit(path, function(parent, slot)
                            parent[slot] = copy(child)
                        end)
                    end
                end
            end
        elseif e.k == "int" and e.v ~= 0 then
            for _, v in ipairs(e.nonzero and {1} or {0, 1, e.v // 2}) do
                if v ~= e.v and math.abs(v + 0.0) < math.abs(e.v + 0.0) then
                    edit(path, function(parent, key)
                        parent[key] = {k = "int", v = v, nonzero = e.nonzero}
                    end)
                end
            end
        elseif e.k == "float" and e.v ~= 0 then
            edit(path, function(parent, key)
                parent[key] = {k = "float", v = 0.0}
            end)
        elseif e.k == "bool" and e.v then
            edit(path, function(parent, key)
                parent[key] = bool(false)
            end)
        end
    end

    return out
end

-- Smaller inputs: one vector, then each value toward zero.
function M.inputReductions(inputs)
    local out = {}
    if #inputs > 1 then
        for i = 1, #inputs do
            out[#out + 1] = {inputs[i]}
        end
    end
    for i, args in ipairs(inputs) do
        for j, v in ipairs(args) do
            local smaller = {}
            if v == true then
                smaller = {false}
            elseif math.type(v) == "integer" and v ~= 0 then
                smaller = {0, 1, v // 2}
            end
            for _, w in ipairs(smaller) do
                if w ~= v and (type(w) ~= "number" or math.abs(w + 0.0) < math.abs(v + 0.0)) then
                    local reduced = copy(inputs)
                    reduced[i][j] = w
                    out[#out + 1] = reduced
                end
            end
        end
    end

    return out
end

-- Shrinks `program` and its failing `inputs` while `fails(program, inputs)`
-- holds, greedily: the first smaller candidate that still fails replaces it,
-- until none does or `limit` candidates have been tried.
function M.shrink(program, inputs, fails, limit)
    limit = limit or 5000
    local tried = 0

    local function smaller(a, b)
        local an, am = M.measure(a)
        local bn, bm = M.measure(b)
        return an < bn or an == bn and am < bm
    end

    local progress = true
    while progress and tried < limit do
        progress = false
        for _, candidate in ipairs(M.inputReductions(inputs)) do
            tried = tried + 1
            if fails(program, candidate) then
                inputs, progress = candidate, true
                break
            end
        end
        if not progress then
            for _, candidate in ipairs(M.reductions(program)) do
                if smaller(candidate, program) then
                    tried = tried + 1
                    if fails(candidate, inputs) then
                        program, progress = candidate, true
                        break
                    end
                    if tried >= limit then
                        break
                    end
                end
            end
        end
    end

    return program, inputs, tried
end

return M
