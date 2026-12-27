-- Runs each author check under its time bound and renders the rows as one
-- table. A check is a function of the change and a context; the context says
-- when its bound has passed, takes what it skipped, and runs a command with
-- the time that is left. Dependency setup has its own bound.

local change = dofile("scripts/authorchecks/change.lua")
local M = {}

local hires

--- Wall-clock seconds. Plain Lua has only whole seconds, and `os.clock` is
--- processor time, which a check waiting on git does not spend; perl's
--- Time::HiRes is on every host the hook and CI run on, and the checks ask
--- the time only as each one starts and ends. Whole seconds without it.
function M.now()
    if hires == nil then
        local out, ok = change.command("perl -MTime::HiRes=time -e 'printf q(%.3f), time' 2>/dev/null")
        hires = ok and tonumber(out) ~= nil
    end
    if hires then
        return tonumber((change.command("perl -MTime::HiRes=time -e 'printf q(%.3f), time'")))
    end

    return os.time()
end

-- The exit status a command killed by its alarm reports: 128 + SIGALRM.
local ALARMED = 142

-- Runs a command in a process group of its own and, past its bound, kills
-- the whole group, so no child the command started holds its output open.
-- The exit status is the command's, or 128 + SIGALRM past the bound.
M.KILLER = table.concat(
    {
        "my $t = shift;",
        "my $pid = fork;",
        "die unless defined $pid;",
        "if (!$pid) { setpgrp(0, 0); exec @ARGV; exit 127 }",
        "setpgrp($pid, $pid);",
        '$SIG{ALRM} = sub { kill "KILL", -$pid; exit 142 };',
        "alarm $t;",
        "waitpid($pid, 0);",
        "exit($? & 127 ? 128 + ($? & 127) : $? >> 8);",
    },
    " "
)

--- The output of `cmd`, whether it exited 0, and whether its bound of
--- `seconds` stopped it. A command past its bound is killed, with every
--- process it started, rather than waited on.
function M.bounded(cmd, seconds)
    local limit = math.max(1, math.floor(seconds))
    local wrapped = ("perl -e %s %d sh -c %s"):format(change.quote(M.KILLER), limit, change.quote(cmd))
    local out, ok, status = change.command(wrapped)

    return out, ok, status == ALARMED
end

--- Each row's result from what its check found.
local function result(found)
    if #(found.problems or {}) > 0 then
        return "fail"
    elseif found.notRun or #(found.skipped or {}) > 0 then
        return "not run"
    elseif #(found.warnings or {}) > 0 then
        return "warn"
    end

    return "pass"
end

M.result = result

--- Runs `checks`, each `{name = ..., bound = seconds, check = fn}`, on change
--- `c`, in order, and returns one row each. A row's seconds come from
--- `clock.now`; its bound is kept with `clock.tick`, whole seconds that cost
--- no process to read. Both are for tests to replace.
function M.run(c, checks, clock)
    local now = clock and clock.now or M.now
    local tick = clock and clock.tick or os.time
    local rows = {}
    for _, entry in ipairs(checks) do
        local started = now()
        local deadline = tick() + entry.bound
        local skipped = {}
        local ctx = {
            bound = entry.bound,
            over = function()
                return tick() > deadline
            end,
            skip = function(what)
                skipped[#skipped + 1] = what
            end,
            run = function(cmd)
                return M.bounded(cmd, math.max(1, deadline - tick()))
            end,
            provision = function(cmd, seconds)
                local before = tick()
                local out, succeeded, stopped = M.bounded(cmd, seconds)
                deadline = deadline + tick() - before
                return out, succeeded, stopped
            end,
        }
        local ok, found = pcall(entry.check, c, ctx)
        if not ok then
            found = {problems = {"the check itself failed: " .. tostring(found)}}
        end
        found.skipped = skipped
        if #skipped > 0 then
            found.notes = found.notes or {}
            table.insert(
                found.notes,
                1,
                ("past its %d s bound; not reached: %s"):format(entry.bound, table.concat(skipped, ", "))
            )
        end
        rows[#rows + 1] = {name = entry.name, result = result(found), seconds = now() - started, found = found,}
    end

    return rows
end

function M.failed(rows)
    for _, row in ipairs(rows) do
        if row.result == "fail" then
            return true
        end
    end

    return false
end

--- The rows as Markdown: one table, then each row's findings.
function M.render(rows)
    local out = {"## Author checks", "", "| Check | Result | Seconds | Notes |", "| --- | --- | --- | --- |"}
    for _, row in ipairs(rows) do
        local found = row.found
        local count = #(found.problems or {}) + #(found.warnings or {})
        local note = found.notRun or (count > 0 and ("%d found"):format(count)) or ""
        out[#out + 1] = ("| %s | %s | %.1f | %s |"):format(row.name, row.result, row.seconds, note)
    end
    for _, row in ipairs(rows) do
        local found = row.found
        local lines = {}
        for _, kind in ipairs({{"problems", "fail"}, {"warnings", "warn"}, {"notes", "note"}}) do
            for _, text in ipairs(found[kind[1]] or {}) do
                lines[#lines + 1] = ("- %s: %s"):format(kind[2], text)
            end
        end
        if #lines > 0 then
            out[#out + 1] = ""
            out[#out + 1] = "### " .. row.name
            out[#out + 1] = ""
            for _, line in ipairs(lines) do
                out[#out + 1] = line
            end
        end
    end

    return table.concat(out, "\n") .. "\n"
end

--- The checks, in the order their rows print. `options.compiler` adds the
--- rows that need ./bin/nupp.
function M.checks(options)
    local size = dofile("scripts/authorchecks/size.lua")
    local list = {{name = "File size", bound = 10, check = size.check},}
    local text = dofile("scripts/authorchecks/text.lua")
    for _, entry in ipairs(text.checks()) do
        list[#list + 1] = entry
    end
    local uses = dofile("scripts/authorchecks/uses.lua")
    for _, entry in ipairs(uses.checks()) do
        list[#list + 1] = entry
    end
    local doors = dofile("scripts/authorchecks/doors.lua")
    local strength = dofile("scripts/authorchecks/strength.lua")
    local moduleexports = dofile("scripts/authorchecks/moduleexports.lua")
    local runtimeconstants = dofile("scripts/authorchecks/runtimeconstants.lua")
    local manifests = dofile("scripts/authorchecks/manifests.lua")
    list[#list + 1] = {name = "Module exports", bound = 10, check = moduleexports.check}
    local reservedwords = dofile("scripts/authorchecks/reservedwords.lua")
    list[#list + 1] = {name = "Reserved words", bound = 10, check = reservedwords.check}
    list[#list + 1] = {name = "Runtime constants", bound = 10, check = runtimeconstants.check}
    list[#list + 1] = {name = "Manifests", bound = 10, check = manifests.check}
    list[#list + 1] = {name = "Doors", bound = 20, check = doors.check}
    list[#list + 1] = {
        name = "Test strength",
        bound = 10,
        check = function(c, ctx)
            ctx.listTo = options and options.listCases
            return strength.check(c, ctx)
        end,
    }
    list[#list + 1] = {name = "Diff coverage", bound = 1, check = strength.coverage}
    if options and options.compiler then
        local duplicates = dofile("scripts/authorchecks/duplicates.lua")
        list[#list + 1] = {name = "Duplicates", bound = 60, check = duplicates.check}
        local docexamples = dofile("scripts/authorchecks/docexamples.lua")
        list[#list + 1] = {
            name = "Doc examples",
            -- --all-docs reaches every block, bounded only by its job.
            bound = options.allDocs and math.huge or 60,
            check = function(c, ctx)
                ctx.allDocs = options.allDocs
                return docexamples.check(c, ctx)
            end,
        }
    end

    return list
end

return M
