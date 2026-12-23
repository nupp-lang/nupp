-- Runs the suite and writes one table per run, as markdown and JSON.
--
--   luajit bench/compare/run.lua OUTPUT_DIR
--
-- Columns, each the least ns per op over RUNS fresh processes, each of which
-- takes the least of BENCH_REPS runs inside:
--   interpreted  Nupp bundle on the bridge, NUPP_CORE_JIT unset
--   cemit        the same bundle on the bridge whose runtime is cemit's C (BENCH_CBRIDGE)
--   jit          the same bundle with NUPP_CORE_JIT=1, after tier-up
--   luajit       workloads.lua on the LuaJIT in $BENCH_LUAJIT
--   c            workloads.c built by $BENCH_CC at -O2
-- `aot` is not a column: guest code is not compiled ahead of time yet
-- (specs/todo/compiler/compiled-tiers.md, `guest-aot`), and the table says so.
--
-- Inputs, all from the environment: BENCH_BRIDGE (nupp-core), BENCH_STAGE (a directory
-- holding program.bundle, kit.bin and lib/, made by stage.lua), BENCH_LUAJIT, BENCH_CC,
-- and optionally BENCH_RUNS (default 5), BENCH_REPS (default 5).
local regex = require("regex")
local HEREPATTERN = regex.compile([[(?s)^(.*)/[^/]*$]])
local STATUSPATTERN = regex.compile([=[status=([0-9]+)[[:space:]]*$]=])
local STATUSPATTERN2 = regex.compile([=[status=[0-9]+[[:space:]]*$]=])
local FIRSTPATTERN = regex.compile([[[^\n\r]+]])
local NAMEPATTERN = regex.compile([=[^result ([^[:space:]]+) ([0-9]+) ([0-9]+) ([0-9.]+) ([0-9]+)]=])
local LINEPATTERN = regex.compile([[[^\n]+]])
local NAMEPATTERN2 = regex.compile(
    [=[^result ([^[:space:]]+) ([0-9]+) ([0-9]+) ([0-9.]+) ([^[:space:]]+) ([0-9]+) ([0-9]+) ([0-9.]+)]=]
)
local WHYPATTERN = regex.compile([[(?s)^tierup refused: (.*)]])

local unpack = unpack or table.unpack
local here = HEREPATTERN:find(arg[0])?.:get(1) or "."
local out = assert(arg[1], "usage: run.lua OUTPUT_DIR")
local runs = tonumber(os.getenv("BENCH_RUNS")) or 5
local reps = os.getenv("BENCH_REPS") or "5"

local function env(name)
    return assert(os.getenv(name), name .. " is not set")
end

local function quote(value)
    return "'" .. tostring(value):replace("'", "'\\''") .. "'"
end

local function capture(command)
    local pipe = assert(io.popen(command .. " 2>&1; echo status=$?"))
    local text = pipe:read("*a")
    pipe:close()
    local status = tonumber(STATUSPATTERN:find(text)?.:get(1))

    return status, (STATUSPATTERN2:replace(text, ""))
end

local function first(command)
    local status, text = capture(command)

    return status == 0 and FIRSTPATTERN:find(text)?.text or "unknown"
end

os.execute("mkdir -p " .. quote(out))
-- The Nupp columns need an arm64 host and a staged bundle (stage.lua builds an
-- aarch64 one); elsewhere only luajit and c run and the table says so.
local machineName = first("uname -m")
local arm64 = machineName:has("arm64") or machineName:has("aarch64")
local stage = arm64 and env("BENCH_STAGE") or nil
-- The same bundle on the bridge scripts/core-c builds, whose runtime is the C
-- that cemit emits and the C compiler builds. Optional.
local cbridge = stage and os.getenv("BENCH_CBRIDGE") or nil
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
    local namematch = NAMEPATTERN:find(line)
    local name, n, ops, ns, check = namematch?.:get(
        1
    ), namematch?.:get(2), namematch?.:get(3), namematch?.:get(4), namematch?.:get(5)
    if not name then
        return
    end
    local row = results[name]
    if not row then
        row = {n = tonumber(n), ops = tonumber(ops), check = check, ns = {}, all = {}}
        results[name], order[#order + 1] = row, name
    end
    assert(row.check == check, ("%s: checksum %s from %s, expected %s"):format(name, check, column, row.check))
    row.ns[column] = math.min(row.ns[column] or math.huge, tonumber(ns))
    row.all[column] = row.all[column] or {}
    table.insert(row.all[column], tonumber(ns))
end

local function noteNupp(text, jit, column)
    for linematch in LINEPATTERN:each(text) do
        local line = linematch.text
        local namematch2 = NAMEPATTERN2:find(line)
        local name, n, ops, cold, hot, answer, final, compile = namematch2?.:get(
            1
        ), namematch2?.:get(
            2
        ), namematch2?.:get(
            3
        ), namematch2?.:get(4), namematch2?.:get(5), namematch2?.:get(6), namematch2?.:get(7), namematch2?.:get(8)
        if name then
            -- Only the process with no JIT times the interpreter: the other
            -- one interprets with tier-up counting on.
            note(jit and "jit-cold" or column, ("result %s %s %s %s %s"):format(name, n, ops, cold, answer))
            if jit then
                local row = results[name]
                assert(
                    final == answer,
                    ("%s: the jit's answer %s differs from the interpreter's %s"):format(name, final, answer)
                )
                if hot == "-" then
                    -- The bridge mapped no code pages: nothing was compiled.
                    row.jitOff = true
                else
                    note("jit", ("result %s %s %s %s %s"):format(name, n, ops, hot, final))
                    row.compile = math.min(row.compile or math.huge, tonumber(compile))
                end
            end
        end
        local why = WHYPATTERN:find(line)?.:get(1)
        if why and jit then
            results.refusals = results.refusals or {}
            results.refusals[why] = true
        end
    end
end

local function bundle(jit, bridge)
    return (
        "cd %s && env %s BENCH_REPS=%s NUPP_TIERUP_KIT=%s %s %s %s %s"
    ):format(
        quote(stage),
        jit and "NUPP_CORE_JIT=1" or "-u NUPP_CORE_JIT",
        reps,
        jit and quote(stage .. "/kit.bin") or "/nonexistent",
        quote(bridge),
        quote(stage .. "/program.bundle"),
        quote(stage .. "/in.bin"),
        quote(stage .. "/out.bin")
    )
end

if stage then
    os.execute(("printf '' > %s/in.bin"):format(quote(stage)))
end
local loads = {}
for run = 1, runs do
    io.stderr:write(("run %d of %d\n"):format(run, runs))
    loads[#loads + 1] = tonumber(first("cut -d' ' -f1 /proc/loadavg"))
    local s, t = capture(("env BENCH_REPS=%s %s"):format(reps, quote(binary)))
    assert(s == 0, t)
    for linematch2 in LINEPATTERN:each(t) do
        local line = linematch2.text
        note("c", line)
    end
    s, t = capture(("env BENCH_REPS=%s %s %s/workloads.lua"):format(reps, quote(luajit), quote(here)))
    assert(s == 0, t)
    for linematch3 in LINEPATTERN:each(t) do
        local line = linematch3.text
        note("luajit", line)
    end
    if stage then
        s, t = capture(bundle(false, env("BENCH_BRIDGE")))
        assert(s == 0, "interpreted run failed: " .. t)
        noteNupp(t, false, "interpreted")
        if cbridge then
            s, t = capture(bundle(false, cbridge))
            assert(s == 0, "cemit run failed: " .. t)
            noteNupp(t, false, "cemit")
        end
        s, t = capture(bundle(true, env("BENCH_BRIDGE")))
        assert(s == 0, "jit run failed: " .. t)
        noteNupp(t, true, "interpreted")
    end
end

local refusals = results.refusals
results.refusals = nil

local COLUMNS = {"interpreted", "cemit", "jit", "luajit", "c"}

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
    -- One-minute load average before each run, and after the last.
    loadMin = math.min(unpack(loads)),
    loadMax = math.max(unpack(loads)),
    loadEnd = tonumber(first("cut -d' ' -f1 /proc/loadavg")),
    luajit = first(quote(luajit) .. " -v"),
    cc = first(quote(cc) .. " --version"),
    nupp = os.getenv("BENCH_NUPP_REV") or "unknown",
    runs = runs,
    reps = tonumber(reps),
    date = os.date("!%Y-%m-%dT%H:%M:%SZ"),
}

local lines = {
    "| workload | ops | interpreted | interpreted, cemit runtime | jit | luajit | c -O2 | interpreted/cemit | jit/c | luajit/c | jit/luajit | jit compile ms |",
    "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
}
for _, name in ipairs(order) do
    local row = results[name]
    local ns = row.ns
    lines[
        #lines + 1
    ] = (
        "| %s | %d | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |"
    ):format(
        name,
        row.ops,
        cell(ns.interpreted),
        cell(ns.cemit),
        cell(ns.jit),
        cell(ns.luajit),
        cell(ns.c),
        ratio(ns.interpreted, ns.cemit),
        ratio(ns.jit, ns.c),
        ratio(ns.luajit, ns.c),
        ratio(ns.jit, ns.luajit),
        row.compile and ("%.0f"):format(row.compile) or "n/a"
    )
end

-- Worst over best of the processes' least ns, per column: how far one
-- process strayed from another, which bounds how much a ratio can be trusted.
local spread = {
    "| workload | interpreted | cemit | jit | luajit | c -O2 |",
    "| --- | ---: | ---: | ---: | ---: | ---: |",
}
for _, name in ipairs(order) do
    local cells = {}
    for _, column in ipairs(COLUMNS) do
        local all = results[name].all[column]
        cells[#cells + 1] = all and ("%.2f"):format(math.max(unpack(all)) / math.min(unpack(all))) or "n/a"
    end
    spread[#spread + 1] = ("| %s | %s |"):format(name, table.concat(cells, " | "))
end

local report = {
    "ns per op, least of " .. runs .. " fresh processes, each the least of " .. reps .. " timed runs.",
    "",
    table.concat(lines, "\n"),
    "",
    "Worst over best of the " .. runs .. " processes, per column:",
    "",
    table.concat(spread, "\n"),
    "",
    (
        "clang compile time of workloads.c: %.0f ms. AOT column: not measured, guest code is not compiled ahead of time yet."
    ):format(cCompile * 1000),
    "",
    "Machine: " .. machine.cpu .. ", " .. machine.cores .. " cores, " .. machine.host .. (
        ", one-minute load %.1f to %.1f before the runs, %.1f at the end"
    ):format(machine.loadMin, machine.loadMax, machine.loadEnd),
    "LuaJIT: " .. machine.luajit,
    "C compiler: " .. machine.cc,
    "Nupp: " .. machine.nupp,
}
if not stage then
    report[#report + 1] = "interpreted and jit: arm64 host pending (this host is " .. machineName .. ")."
end
for _, name in ipairs(order) do
    if results[name].jitOff then
        report[#report + 1] = name .. ": jit n/a, the bridge mapped no code pages (NUPP_CORE_JIT=1 had no effect)."
    end
end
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
        local text = tostring(value):gsub('[%c"\\]', function(c)
            return ("\\u%04x"):format(c:byte())
        end)

        return '"' .. text .. '"'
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
