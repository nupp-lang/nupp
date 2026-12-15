-- Runs the suite and writes one table per run, as markdown and JSON.
--
--   luajit bench/suite/run.lua OUTPUT_DIR
--
-- Columns, each the least ns per op over RUNS fresh processes, each of which
-- takes the least of BENCH_REPS runs inside:
--   interpreted  Nupp bundle on the bridge, NUPP_CORE_JIT unset
--   jit          the same bundle with NUPP_CORE_JIT=1, after tier-up
--   luajit       workloads.lua on the LuaJIT in $BENCH_LUAJIT
--   c            workloads.c built by $BENCH_CC at -O2
-- `aot` is not a column: guest code is not compiled ahead of time yet
-- (specs/todo/compiler/compiled-tiers.md, `guest-aot`), and the table says so.
--
-- Inputs, all from the environment so one script serves the dev desktop and
-- the workflow: BENCH_BRIDGE (nupp-core), BENCH_STAGE (a directory holding
-- program.bundle, kit.bin and lib/, made by stage.lua), BENCH_LUAJIT,
-- BENCH_CC, and optionally BENCH_RUNS (default 5), BENCH_REPS (default 5).
local here = arg[0]:match("^(.*)/[^/]*$") or "."
local out = assert(arg[1], "usage: run.lua OUTPUT_DIR")
local runs = tonumber(os.getenv("BENCH_RUNS")) or 5
local reps = os.getenv("BENCH_REPS") or "5"

local function env(name)
    return assert(os.getenv(name), name .. " is not set")
end

local function quote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

local function capture(command)
    local pipe = assert(io.popen(command .. " 2>&1; echo status=$?"))
    local text = pipe:read("*a")
    pipe:close()
    local status = tonumber(text:match("status=(%d+)%s*$"))

    return status, (text:gsub("status=%d+%s*$", ""))
end

local function first(command)
    local status, text = capture(command)

    return status == 0 and text:match("[^\r\n]+") or "unknown"
end

os.execute("mkdir -p " .. quote(out))
local stage = env("BENCH_STAGE")
local luajit, cc = env("BENCH_LUAJIT"), env("BENCH_CC")
local binary = out .. "/workloads-c"

local function wall()
    return tonumber(first("date +%s.%N")) or 0
end

local began = wall()
local status, text = capture(("%s -O2 -o %s %s/workloads.c"):format(quote(cc), quote(binary), quote(here)))
assert(status == 0, text)
local cCompile = wall() - began

-- name -> {n, ops, check, ns = {column = least}, compile = least ms}
local results, order = {}, {}

local function note(column, line)
    local name, n, ops, ns, check = line:match("^result (%S+) (%d+) (%d+) ([%d.]+) (%d+)")
    if not name then
        return
    end
    local row = results[name]
    if not row then
        row = {n = tonumber(n), ops = tonumber(ops), check = check, ns = {}}
        results[name], order[#order + 1] = row, name
    end
    assert(row.check == check, ("%s: checksum %s from %s, expected %s"):format(name, check, column, row.check))
    row.ns[column] = math.min(row.ns[column] or math.huge, tonumber(ns))
end

local function noteNupp(text, jit)
    for line in text:gmatch("[^\n]+") do
        local name, n, ops, cold, hot, check, compile = line:match(
            "^result (%S+) (%d+) (%d+) ([%d.]+) ([%d.]+) (%d+) ([%d.]+)"
        )
        if name then
            note("interpreted", ("result %s %s %s %s %s"):format(name, n, ops, cold, check))
            if jit then
                local row = results[name]
                row.ns.jit = math.min(row.ns.jit or math.huge, tonumber(hot))
                row.compile = math.min(row.compile or math.huge, tonumber(compile))
                row.jitRaw = row.jitRaw or {}
                row.jitRaw[#row.jitRaw + 1] = tonumber(hot)
            end
        end
        local why = line:match("^tierup refused: (.*)")
        if why and jit then
            results.refusals = results.refusals or {}
            results.refusals[why] = true
        end
    end
end

local function bundle(jit)
    return (
        "cd %s && env %s BENCH_REPS=%s NUPP_TIERUP_KIT=%s %s %s %s %s"
    ):format(
        quote(stage),
        jit and "NUPP_CORE_JIT=1" or "-u NUPP_CORE_JIT",
        reps,
        jit and quote(stage .. "/kit.bin") or "/nonexistent",
        quote(env("BENCH_BRIDGE")),
        quote(stage .. "/program.bundle"),
        quote(stage .. "/in.bin"),
        quote(stage .. "/out.bin")
    )
end

os.execute(("printf '' > %s/in.bin"):format(quote(stage)))
for run = 1, runs do
    io.stderr:write(("run %d of %d\n"):format(run, runs))
    local s, t = capture(("env BENCH_REPS=%s %s"):format(reps, quote(binary)))
    assert(s == 0, t)
    for line in t:gmatch("[^\n]+") do
        note("c", line)
    end
    s, t = capture(("env BENCH_REPS=%s %s %s/workloads.lua"):format(reps, quote(luajit), quote(here)))
    assert(s == 0, t)
    for line in t:gmatch("[^\n]+") do
        note("luajit", line)
    end
    s, t = capture(bundle(false))
    assert(s == 0, "interpreted run failed: " .. t)
    noteNupp(t, false)
    s, t = capture(bundle(true))
    assert(s == 0, "jit run failed: " .. t)
    noteNupp(t, true)
end

local refusals = results.refusals
results.refusals = nil

local COLUMNS = {"interpreted", "jit", "luajit", "c"}

local function cell(value)
    return value and ("%.2f"):format(value) or "n/a"
end

local function ratio(a, b)
    return a and b and ("%.2f"):format(a / b) or "n/a"
end

local machine = {
    host = first("uname -srm"),
    cpu = first(
        "sed -n 's/^model name[^:]*: //p;s/^Model name:[ \\t]*//p' /proc/cpuinfo; lscpu | sed -n 's/^Model name:[ \\t]*//p'"
    ),
    cores = first("nproc"),
    load = first("cut -d' ' -f1-3 /proc/loadavg"),
    luajit = first(quote(luajit) .. " -v"),
    cc = first(quote(cc) .. " --version"),
    nupp = os.getenv("BENCH_NUPP_REV") or "unknown",
    runs = runs,
    reps = tonumber(reps),
    date = os.date("!%Y-%m-%dT%H:%M:%SZ"),
}

local lines = {
    "| workload | ops | interpreted | jit | luajit | c -O2 | jit/c | luajit/c | jit/luajit | jit compile ms |",
    "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
}
for _, name in ipairs(order) do
    local row = results[name]
    local ns = row.ns
    lines[
        #lines + 1
    ] = (
        "| %s | %d | %s | %s | %s | %s | %s | %s | %s | %s |"
    ):format(
        name,
        row.ops,
        cell(ns.interpreted),
        cell(ns.jit),
        cell(ns.luajit),
        cell(ns.c),
        ratio(ns.jit, ns.c),
        ratio(ns.luajit, ns.c),
        ratio(ns.jit, ns.luajit),
        row.compile and ("%.0f"):format(row.compile) or "n/a"
    )
end

local report = {
    "ns per op, least of " .. runs .. " fresh processes, each the least of " .. reps .. " timed runs.",
    "",
    table.concat(lines, "\n"),
    "",
    (
        "clang compile time of workloads.c: %.0f ms. AOT column: not measured, guest code is not compiled ahead of time yet."
    ):format(cCompile * 1000),
    "",
    "Machine: "
    .. machine.cpu
    .. ", "
    .. machine.cores
    .. " cores, "
    .. machine.host
    .. ", load at end "
    .. machine.load,
    "LuaJIT: " .. machine.luajit,
    "C compiler: " .. machine.cc,
    "Nupp: " .. machine.nupp,
}
if refusals then
    local list = {}
    for why in pairs(refusals) do
        list[#list + 1] = why
    end
    table.sort(list)
    report[#report + 1] = "Tier-up refusals: " .. table.concat(list, "; ")
end

local function json(value, indent)
    local kind = type(value)
    if kind == "number" then
        return ("%.6g"):format(value)
    elseif kind ~= "table" then
        return ("%q"):format(tostring(value)):gsub("\\\n", "\\n")
    end
    local keys = {}
    for key in pairs(value) do
        keys[#keys + 1] = key
    end
    table.sort(keys, function(x, y)
        return tostring(x) < tostring(y)
    end)
    local parts = {}
    if #value > 0 then
        for _, item in ipairs(value) do
            parts[#parts + 1] = json(item)
        end

        return "[" .. table.concat(parts, ", ") .. "]"
    end
    for _, key in ipairs(keys) do
        parts[#parts + 1] = ("%q: %s"):format(tostring(key), json(value[key]))
    end

    return "{" .. table.concat(parts, ", ") .. "}"
end

local doc = {machine = machine, workloads = results, order = order, cCompileMs = cCompile * 1000}
local file = assert(io.open(out .. "/results.json", "w"))
file:write(json(doc), "\n")
file:close()
file = assert(io.open(out .. "/results.md", "w"))
file:write(table.concat(report, "\n"), "\n")
file:close()
print(table.concat(report, "\n"))
