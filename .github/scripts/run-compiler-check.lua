-- Run compiler checks, each with 60 seconds for its cases unless it says otherwise.
--
-- ./bin/nupp run .github/scripts/run-compiler-check.lua NAME...
-- ./bin/nupp run .github/scripts/run-compiler-check.lua --changed FILE
--
-- A check is a file, `tests/compiler/checks/NAME.json`, naming its command, the floor
-- of cases it must complete and the paths whose change selects it
-- (`classify-changes.lua` reads and selects them). This starts the command with the
-- time it started and a journal to write, and gives it 60 s from when it has loaded, or
-- the `limit` of seconds its file gives. It fails the check when it was killed, exited
-- non-zero, took longer than that or completed fewer cases than its floor. Either way
-- it lists the cases the command planned and did not reach.
-- `tests/compiler/checks/budget.nupp` is the side inside the command: it stops starting
-- cases before the kill, so a check that slowed down ends on its own and names what it
-- left out.
--
-- `--changed FILE` runs the checks that the paths listed in FILE select.

local runner = {}

-- The wall time a check's command has, from when it opens its budget to its exit, when
-- its file gives no `limit`.
runner.LIMIT = 60000

-- The wall time it may take to load before that. A hosted runner took 45 s.
runner.LOAD = 300000

-- The wall time `check`'s command has once it has loaded, in milliseconds.
local function limitOf(check)
    return check.limit and check.limit * 1000 or runner.LIMIT
end

-- The exit status `timeout` reports for a command it killed.
local KILLED = 137

local function quote(word)
    return "'" .. word:gsub("'", "'\\''") .. "'"
end

--- What a run of `check` came to: whether it passed and the lines that say so.
--- `journal` is the text the command and its wrapper wrote: one `EVENT\tCASE`
--- line per case event and the `exit\tSTATUS` line the wrapper appends.
--- `elapsed` is the command's wall time in milliseconds, of which what it took to load
--- is not held against it.
function runner.verdict(check, journal, elapsed)
    local planned, started, unreached, failed = {}, {}, {}, {}
    local completed, status, loaded = 0, nil, 0
    for event, case in journal:gmatch("([%a]+)\t([^\n]*)\n") do
        if event == "opened" then
            -- A command of several processes has loaded when the last of them has.
            loaded = math.max(loaded, tonumber(case) or 0)
        elseif event == "planned" then
            planned[#planned + 1] = case
        elseif event == "started" then
            started[case] = true
        elseif event == "passed" then
            completed = completed + 1
        elseif event == "failed" then
            failed[#failed + 1] = case
        elseif event == "unreached" then
            unreached[#unreached + 1] = case
        elseif event == "exit" then
            status = tonumber(case)
        end
    end

    elapsed = elapsed - loaded
    local lines = {
        ("%s: %d cases completed in %.1f s (floor %d)"):format(check.name, completed, elapsed / 1000, check.floor),
    }
    if loaded > 0 then
        lines[1] = lines[1] .. (", after %.1f s to load"):format(loaded / 1000)
    end
    local listed = {}

    local function notReached(case)
        if not started[case] and not listed[case] then
            listed[case] = true
            lines[#lines + 1] = "not reached: " .. case
        end
    end

    for _, case in ipairs(planned) do
        notReached(case)
    end
    for _, case in ipairs(unreached) do
        notReached(case)
    end
    for _, case in ipairs(failed) do
        lines[#lines + 1] = "failed: " .. case
    end

    local problems = {}
    local limit = limitOf(check)
    if status == nil then
        problems[#problems + 1] = "the command reported no exit status"
    elseif status == KILLED then
        problems[#problems + 1] = ("the command was killed, %d s after it loaded"):format(elapsed / 1000)
    elseif status ~= 0 then
        problems[#problems + 1] = ("the command exited with status %d"):format(status)
    end
    if elapsed > limit then
        problems[#problems + 1] = ("the command took more than %d s"):format(limit / 1000)
    end
    if completed < check.floor then
        problems[#problems + 1] = ("%d cases completed, below the floor of %d"):format(completed, check.floor)
    end
    for _, problem in ipairs(problems) do
        lines[#lines + 1] = check.name .. " failed: " .. problem
    end

    return #problems == 0, lines
end

local function slurp(path)
    local handle = io.open(path, "rb")
    if not handle then
        return ""
    end
    local text = handle:read("*a")
    handle:close()

    return text
end

--- The longest a check may take to load before its clock starts, in seconds: a
--- hosted ARM64 runner took 357 to compile what the widest one then required.
runner.PREPARE = 900

-- Milliseconds on the clock the command's budget reads.
local clock = os.monotonic or function()
    return os.time() * 1000
end

--- Runs `check`'s command and returns its verdict. The command runs once before
--- its clock starts, only to load (`budget.open` ends it there): a runner without
--- a build cache compiles what the check requires, which took a hosted one most of
--- the check's time. A failure to load is the timed run's to report. The journal is
--- kept under `build/compiler-checks/` for the run's summary.
function runner.run(check)
    local journal = "build/compiler-checks/" .. check.name .. ".journal"
    local words = {}
    for index, word in ipairs(check.command) do
        words[index] = quote(word)
    end
    os.execute(
        (
            "limit=; if command -v timeout >/dev/null 2>&1; then limit='timeout --signal=KILL %d'; fi\n"
            .. "mkdir -p build/compiler-checks\nNUPP_CHECK_PREPARE=1 $limit %s >/dev/null 2>&1"
        ):format(runner.PREPARE, table.concat(words, " "))
    )
    local seconds = (runner.LOAD + limitOf(check)) / 1000
    local started = clock()
    -- Without `timeout`, as on a Mac by default, the elapsed time still fails a
    -- check that overran; only the kill is lost.
    os.execute(
        table.concat(
            {
                "mkdir -p build/compiler-checks",
                ": > " .. quote(journal),
                "kill=",
                ("if command -v timeout >/dev/null 2>&1; then kill='timeout --signal=KILL %d'; fi"):format(seconds),
                (
                    "NUPP_CHECK_STARTED=%.0f NUPP_CHECK_LIMIT=%.0f NUPP_CHECK_JOURNAL=%s $kill %s"
                ):format(started, limitOf(check), quote(journal), table.concat(words, " ")),
                ("printf 'exit\\t%%s\\n' \"$?\" >> %s"):format(quote(journal)),
            },
            "\n"
        )
    )
    local elapsed = clock() - started

    return runner.verdict(check, slurp(journal), elapsed)
end

local invokedDirectly = arg ~= nil and type(arg[0]) == "string" and arg[0]:match("run%-compiler%-check%.lua$") ~= nil
if invokedDirectly then
    local classifier = dofile(".github/scripts/classify-changes.nupp")
    local names = {}
    if arg[1] == "--changed" then
        local paths = {}
        for line in io.lines(assert(arg[2], "--changed needs a file of paths")) do
            if line ~= "" then
                paths[#paths + 1] = line
            end
        end
        names = classifier.classify(paths).checks
    else
        for index = 1, #arg do
            names[#names + 1] = arg[index]
        end
    end
    local passedAll = true
    for _, name in ipairs(names) do
        assert(name:match("^[%a][%w%-]*$"), "invalid compiler check name " .. name)
        local path = "tests/compiler/checks/" .. name .. ".json"
        local text = slurp(path)
        assert(text ~= "", "no check " .. path)
        local check = classifier.compilerCheck(name, text)
        local passed, lines = runner.run(check)
        io.stdout:write(table.concat(lines, "\n"), "\n")
        passedAll = passedAll and passed
    end
    os.exit(passedAll and 0 or 1)
end

return runner
