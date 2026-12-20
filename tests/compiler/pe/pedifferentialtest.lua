-- Random whole programs through every route the partial evaluator offers,
-- held to one answer (the spec's "Correct": a random program generator
-- differential-tests whole functions and shrinks failures to committed
-- regression cases).
--
-- Each generated program (generator.lua) goes through the real front end into
-- the core form, and then
--
-- - all-known interpretation answers each input;
-- - the evaluator compiles the entry with every input unknown, under the build
--   and the JIT profiles, and its graphs run on the inputs;
-- - each parameter in turn is specialized to an input's value, the others left
--   unknown, and every input is specialized outright;
-- - reference Lua 5.5 runs the program's Lua twin, since every generated
--   program is in the Lua subset.
--
-- A disagreement, a refusal or a graph that fails to verify is shrunk to a
-- minimal program and inputs and written under corpus/generated/, which the
-- corpus case then always runs. NUPP_PE_PROGRAMS sets how many programs a run
-- generates and NUPP_PE_SEED the first seed, for longer soak runs.
-- NUPP_PE_COMMIT takes the first seed from the commit when no seed is set.
-- NUPP_LUA_REFERENCE requires the named reference interpreter to run. Without
-- it, `lua5.5` or `lua` on PATH is optional.
local test = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local checker = require("helpers.fragment")
local environment = require("nupp.compiler.project.env")
local paths = require("helpers.paths")
local fs = require("nupp.compiler.fs")
local graph = require("nupp.compiler.vm.graph")
local coreform = require("nupp.compiler.pe.coreform")
local interpret = require("nupp.compiler.pe.interpret")
local evaluate = require("nupp.compiler.pe.evaluate")
local numeric = require("nupp.compiler.pe.numeric")
local M = {}

local HERE = paths.tests .. "/compiler/pe/"
local generator = dofile(HERE .. "generator.lua")
local graphrun = dofile(HERE .. "graphrun.lua")
local GENERATED = os.getenv("NUPP_PE_CORPUS") or HERE .. "corpus/generated"
local env = environment.new(paths.root)

local function firstSeed()
    local seed = os.getenv("NUPP_PE_SEED")
    if seed and seed ~= "" then
        return assert(math.tointeger(tonumber(seed)), "NUPP_PE_SEED must be an integer")
    end
    local commit = os.getenv("NUPP_PE_COMMIT")
    if not commit or commit == "" then
        return 1
    end
    assert(#commit == 40 and commit:match("^%x+$"), "NUPP_PE_COMMIT must be a full commit SHA")

    return tonumber(commit:sub(1, 8), 16) + 1
end

local PROGRAMS = tonumber(os.getenv("NUPP_PE_PROGRAMS") or "") or 300
local FIRST_SEED = firstSeed()
local INPUTS = 4
-- Charges one interpretation may spend before the program is set aside as
-- too slow to compare, and instructions one graph run may take.
local CHARGES = 20000
local STEPS = 2000000
local NAME = "pegenerated"
local OPTIONS = {module = NAME, path = NAME .. ".nupp"}

local function shown(v)
    return (math.type(v) or type(v)) .. ":" .. tostring(v)
end

local function shownArgs(args)
    local out = {}
    for i, v in ipairs(args) do
        out[i] = shown(v)
    end

    return "(" .. table.concat(out, ", ") .. ")"
end

local function agree(got, want)
    if want == nil then
        return got == nil
    end

    return got ~= nil and numeric.same(got, want)
end

-- The reference interpreter: a command answering Lua 5.5, or nil.
local function quote(path)
    return '"' .. path .. '"'
end

local function reference()
    local candidates = {}
    local named = os.getenv("NUPP_LUA_REFERENCE")
    if named and named ~= "" then
        candidates[1] = named
    else
        candidates = {"lua5.5", "lua"}
    end
    for _, candidate in ipairs(candidates) do
        local pipe = io.popen(quote(candidate) .. ' -e "io.write(_VERSION)" 2>&1')
        if pipe then
            local version = pipe:read("a")
            if pipe:close() and version == "Lua 5.5" then
                return candidate
            end
        end
    end
    assert(not named or named == "", "NUPP_LUA_REFERENCE could not run Lua 5.5 at " .. tostring(named))

    return nil
end

local LUA = reference()

local function luaValue(v)
    if v == math.mininteger then
        return "math.mininteger"
    end

    return tostring(v)
end

-- Runs each case's Lua twin on its inputs in one reference process, and
-- answers each case's results as `shown` writes them, or "error:..." where
-- the program raised.
local function runReference(cases)
    local driver = {
        "local function show(v) return (math.type(v) or type(v)) .. ':' .. tostring(v) end",
        "local function step() error('step limit', 0) end"
    }
    for _, case in ipairs(cases) do
        driver[#driver + 1] = "do"
        driver[
            #driver + 1
        ] = "local ok, f = pcall(function() return assert(load(" .. string.format(
            "%q",
            case.lua
        ) .. ", '=twin'))() end)"
        for _, args in ipairs(case.inputs) do
            local values = {}
            for i, v in ipairs(args) do
                values[i] = luaValue(v)
            end
            driver[
                #driver + 1
            ] = "if ok then debug.sethook(step, '', 100000000) local fine, v = pcall(f, " .. table.concat(
                values,
                ", "
            )
                .. ") debug.sethook() io.write(fine and show(v) or ('error:' .. tostring(v)), '\\n') else io.write('error:', tostring(f), '\\n') end"
        end
        driver[#driver + 1] = "end"
    end
    local path = os.tmpname()
    local file = assert(io.open(path, "wb"))
    file:write(table.concat(driver, "\n"), "\n")
    file:close()
    local pipe = assert(io.popen(quote(LUA) .. " " .. quote(path) .. " 2>&1"))
    local output = pipe:read("a")
    local ok = pipe:close()
    os.remove(path)
    assert(ok, "reference Lua could not run the generated programs:\n" .. output)
    local lines = {}
    for line in output:gmatch("[^\n]*") do
        if line ~= "" then
            lines[#lines + 1] = line
        end
    end
    local out, at = {}, 0
    for i, case in ipairs(cases) do
        out[i] = {}
        for j = 1, #case.inputs do
            at = at + 1
            out[i][j] = lines[at] or ("error:no output: " .. output)
        end
    end

    return out
end

-- The front end: parse, check and desugar, or the first problem.
local function frontEnd(source)
    local parsed = parser.parse(source, NAME .. ".nupp")
    if #parsed.errors > 0 then
        local e = parsed.errors[1]
        return nil, "syntax: " .. tostring(e.msg or e.message or e)
    end
    for _, diagnostic in ipairs(checker.check(parsed, NAME .. ".nupp", env)) do
        if diagnostic.severity == "error" then
            return nil, diagnostic.code .. ": " .. diagnostic.msg
        end
    end
    local ok, core = pcall(coreform.desugar, parsed.root, NAME .. ".nupp")
    if not ok then
        return nil, tostring(core)
    end

    return core
end

-- Routes whose failure is a wrong answer, which keeps its class however the
-- answer changes as the program shrinks.
local ANSWERS = {build = true, jit = true, specialized = true, reference = true, expected = true}

-- A failure: which route disagreed and how. A shrunk program must fail the
-- same way, its class: the route, and the problem without its position for a
-- route that refuses or raises.
local function failure(route, message)
    local class = route
    if not ANSWERS[route] then
        class = route .. ": " .. message:gsub(" at %d+:%d+", "")
    end

    return {route = route, message = message, class = class}
end

local SLOW = {}

local function interpretAll(core, entry, inputs)
    local out = {}
    for i, args in ipairs(inputs) do
        local spent = 0
        local ok, results = pcall(interpret.run, core, entry, args, function()
            spent = spent + 1
            if spent > CHARGES then
                error(SLOW, 0)
            end
        end)
        if not ok then
            if results == SLOW then
                return nil
            end
            return nil, failure("interpretation", entry .. shownArgs(args) .. " raised " .. tostring(results))
        end
        out[i] = results[1]
    end

    return out
end

local function verified(graphs)
    for name, g in pairs(graphs) do
        local ok, problem = pcall(graph.verify, g)
        if not ok then
            return failure("verify", name .. ": " .. tostring(problem))
        end
    end

    return nil
end

local function runGraph(route, g, graphs, args, want, label)
    local ok, got = pcall(graphrun.run, g, args, graphs, STEPS)
    if not ok then
        return failure(route, label .. " raised " .. tostring(got))
    end
    if not agree(got, want) then
        return failure(route, string.format("%s: got %s, want %s", label, shown(got), shown(want)))
    end

    return nil
end

-- Every evaluator route for a program whose interpretation answered `wants`.
local function evaluatorRoutes(core, entry, inputs, wants)
    local generic
    for _, profile in ipairs({"build", "jit"}) do
        local options = {module = OPTIONS.module, path = OPTIONS.path, profile = profile}
        local ok, graphs = pcall(evaluate.compileAll, core, entry, options)
        if not ok then
            return failure("refused", tostring(graphs))
        end
        local problem = verified(graphs)
        if problem then
            return problem
        end
        generic = generic or graphs
        for i, args in ipairs(inputs) do
            problem = runGraph(profile, graphs[entry], graphs, args, wants[i], entry .. shownArgs(args))
            if problem then
                return problem
            end
        end
    end
    local fn = core.byName[entry]
    -- One parameter known at a time, from each input in turn.
    for j = 1, #fn.params do
        for i, args in ipairs(inputs) do
            local known = {[j] = args[j]}
            local label = string.format("%s with parameter %d = %s", entry, j, shown(args[j]))
            local ok, result = pcall(evaluate.specialize, core, entry, known, OPTIONS)
            if not ok then
                return failure("refused", tostring(result))
            end
            if result.values then
                if not agree(result.values[1], wants[i]) then
                    return failure("specialized", label .. ": interpreted to " .. shown(result.values[1]))
                end
            else
                local problem = verified({[entry] = result.graph})
                if problem then
                    return problem
                end
                for k, full in ipairs(inputs) do
                    local rest = {}
                    for p = 1, #fn.params do
                        if p ~= j then
                            rest[#rest + 1] = full[p]
                        end
                    end
                    -- Only inputs that agree with the known value are its.
                    if numeric.same(full[j], args[j]) then
                        problem = runGraph(
                            "specialized",
                            result.graph,
                            generic,
                            rest,
                            wants[k],
                            label .. shownArgs(full)
                        )
                        if problem then
                            return problem
                        end
                    end
                end
            end
        end
    end
    -- Every parameter known: interpreted within the budget, or the fallback
    -- graph taking them all.
    for i, args in ipairs(inputs) do
        local known = {}
        for p = 1, #fn.params do
            known[p] = args[p]
        end
        local ok, result = pcall(evaluate.specialize, core, entry, known, OPTIONS)
        if not ok then
            return failure("refused", tostring(result))
        end
        local label = entry .. shownArgs(args) .. " all known"
        if result.values then
            if not agree(result.values[1], wants[i]) then
                return failure(
                    "specialized",
                    label .. ": got " .. shown(result.values[1]) .. ", want " .. shown(wants[i])
                )
            end
        else
            local problem = runGraph("specialized", result.graph, generic, args, wants[i], label)
            if problem then
                return problem
            end
        end
    end

    return nil
end

local function referenceRoute(case, answers, wants)
    for i, args in ipairs(case.inputs) do
        if answers[i] ~= shown(wants[i]) then
            return failure(
                "reference",
                string.format(
                    "%s%s: Lua 5.5 answers %s, interpretation %s",
                    case.entry,
                    shownArgs(args),
                    answers[i],
                    shown(wants[i])
                )
            )
        end
    end

    return nil
end

-- Checks one case `{nupp, lua, entry, inputs}`. Answers nil when it agrees
-- everywhere, "slow" when interpretation ran out of charges, or the failure.
-- `answers` are the reference's, when it has already run.
local function check(case, answers)
    local core, problem = frontEnd(case.nupp)
    if not core then
        return failure("front end", problem)
    end
    local wants, failed = interpretAll(core, case.entry, case.inputs)
    if not wants then
        return failed or "slow"
    end
    failed = evaluatorRoutes(core, case.entry, case.inputs, wants)
    if failed then
        return failed
    end
    if LUA then
        answers = answers or runReference({case})[1]
        failed = referenceRoute(case, answers, wants)
    end
    if not failed and case.expected then
        for i, want in ipairs(wants) do
            if shown(want) ~= case.expected[i] then
                return failure(
                    "expected",
                    case.entry .. shownArgs(case.inputs[i]) .. ": " .. shown(want) .. ", recorded " .. case.expected[i]
                )
            end
        end
    end

    return failed
end

local function caseOf(program, inputs)
    return {nupp = generator.nupp(program), lua = generator.lua(program), entry = program.entry, inputs = inputs}
end

local function longString(text)
    local level = ""
    while text:find("]" .. level .. "]", 1, true) do
        level = level .. "="
    end

    return "[" .. level .. "[\n" .. text .. "]" .. level .. "]"
end

local function literal(v)
    if v == math.mininteger then
        return "math.mininteger"
    end

    return tostring(v)
end

-- Writes a shrunk case where the corpus case finds it, and answers the path.
local function record(seed, case, failed)
    local expected = {}
    local answers = LUA and runReference({case})[1]
    local core = frontEnd(case.nupp)
    local wants = core and interpretAll(core, case.entry, case.inputs)
    for i = 1, #case.inputs do
        -- Reference Lua's answer where it ran and is a value, else interpretation's.
        local answer = answers and answers[i]
        if not answer or answer:find("^error:") then
            answer = wants and shown(wants[i]) or "nil:nil"
        end
        expected[i] = answer
    end
    local inputs = {}
    for i, args in ipairs(case.inputs) do
        local values = {}
        for j, v in ipairs(args) do
            values[j] = literal(v)
        end
        inputs[i] = "{" .. table.concat(values, ", ") .. "}"
    end
    local expectedText = {}
    for i, e in ipairs(expected) do
        expectedText[i] = string.format("%q", e)
    end
    local text = table.concat(
        {
            "-- Shrunk from generated program " .. seed .. ", which failed the " .. failed.route .. " route:",
            "-- " .. failed.message:gsub("\n", " "),
            "return {",
            "    seed = " .. seed .. ",",
            "    entry = " .. string.format("%q", case.entry) .. ",",
            "    inputs = {" .. table.concat(inputs, ", ") .. "},",
            "    expected = {" .. table.concat(expectedText, ", ") .. "},",
            "    nupp = " .. longString(case.nupp) .. ",",
            "    lua = " .. longString(case.lua),
            "}",
            ""
        },
        "\n"
    )
    fs.mkdir(GENERATED)
    local path = GENERATED .. "/seed" .. seed .. ".lua"
    assert(fs.writeFile(path, text))

    return path
end

local function shrunk(seed, program, inputs, failed)
    local fails = function(p, ins)
        local found = check(caseOf(p, ins))
        return type(found) == "table" and found.class == failed.class
    end
    local small, smallInputs, tried = generator.shrink(program, inputs, fails)
    local case = caseOf(small, smallInputs)
    local final = check(case)
    if type(final) ~= "table" then
        final = failed
    end

    return case, final, tried
end

-- Generated programs agree on every route; a failure is shrunk and recorded.
function M.generatedProgramsAgreeOnEveryRoute(budget)
    local cases, programs = {}, {}
    if budget then
        for seed = FIRST_SEED, FIRST_SEED + PROGRAMS - 1 do
            budget:plan("seed " .. seed)
        end
    end
    for seed = FIRST_SEED, FIRST_SEED + PROGRAMS - 1 do
        local program = generator.generate(seed)
        programs[#programs + 1] = program
        cases[#cases + 1] = caseOf(program, generator.inputs(program, seed, INPUTS))
        cases[#cases].seed = seed
    end
    local answers = LUA and runReference(cases) or {}
    local ran, slow = 0, 0
    local failures = {}

    local function compare(i, case)
        local failed = check(case, answers[i])
        if failed == "slow" then
            slow = slow + 1
            return false
        elseif failed then
            local small, final, tried = shrunk(case.seed, programs[i], case.inputs, failed)
            local path = record(case.seed, small, final)
            failures[
                #failures + 1
            ] = string.format(
                "seed %d: %s\n  shrunk in %d tries to %s:\n%s",
                case.seed,
                failed.message,
                tried,
                path,
                small.nupp
            )
            return false
        end
        ran = ran + 1

        return true
    end

    for i, case in ipairs(cases) do
        if budget then
            budget:run("seed " .. case.seed, function()
                return compare(i, case)
            end)
        else
            compare(i, case)
        end
        if #failures >= 3 then
            break
        end
    end
    io.stderr:write(
        string.format(
            "\n%d generated programs from seed %d agreed on %d inputs each%s; %d set aside as slow\n",
            ran,
            FIRST_SEED,
            INPUTS,
            LUA and " with reference Lua 5.5 (" .. LUA .. ")" or ", with no reference Lua 5.5 found",
            slow
        )
    )
    test(#failures == 0, table.concat(failures, "\n"))
    if not budget then
        test(ran >= PROGRAMS * 0.9, string.format("only %d of %d programs were compared", ran, PROGRAMS))
    end
end

-- Every shrunk case ever recorded still agrees on every route, and with the
-- answers recorded beside it.
function M.recordedRegressionCasesAgree()
    local count = 0
    if fs.exists(GENERATED) then
        for _, path in ipairs(fs.listFiles(GENERATED)) do
            if path:match("%.lua$") then
                local case = dofile(path)
                local failed = check(case)
                test(failed == nil, path .. ": " .. (type(failed) == "table" and failed.message or tostring(failed)))
                count = count + 1
            end
        end
    end
    io.stderr:write(string.format("\n%d recorded generated cases\n", count))
end

return M
