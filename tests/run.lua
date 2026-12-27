-- Minimal test runner: discovers nested *test.lua and *test.nupp suites,
-- runs every function in the returned table, and reports failures with their
-- assert message. A suite may also define beforeAll, afterAll, beforeEach,
-- and afterEach lifecycle hooks.
--
-- With --json it reports the same run as one document: a record per test with
-- where it is defined, how long it took, and — when it failed — the message and
-- the file and line the error came from. Standard output and error from a test
-- are held back unless it fails or --verbose asks for them. Lines are 1-based,
-- as everywhere else; a Lua error carries no column, so none is invented.
-- The JSON codec is taken once, before any suite loads. A suite may legitimately
-- clear `package.loaded` to prove something loads lazily, and a suite that fails
-- part way through such a proof leaves it cleared. Acquiring the codec after the
-- run means one misbehaving suite turns the whole shard's report into "the shard
-- wrote no report", which loses every other suite's result and reads like an
-- infrastructure failure rather than the one test that broke.
-- Where a function was written, as debug.getinfo says; nil where the host
-- has no debug library to say it (the native core).
local getinfo = (rawget(_G, "debug") or {}).getinfo or function()
    return nil
end

local runnerPath = arg[0]
local dir = rawget(_G, "__NUPP_TEST_DIR")
if not dir then
    if package.config:sub(1, 1) == "\\" then
        runnerPath = runnerPath:gsub("^/([A-Za-z])(/)", function(drive, slash)
            return drive:upper() .. ":" .. slash
        end)
    end
    dir = runnerPath:match("^(.*)[/\\]") or "."
end
local buildDir = os.getenv("NUPP_COVERAGE_BUILD") or os.getenv("NUPP_TEST_BUILD") or "build"
local absoluteBuild = buildDir:match("^[/\\]") or buildDir:match("^[A-Za-z]:[/\\]")
local buildRoot = absoluteBuild and buildDir or dir .. "/../" .. buildDir
package.path = buildRoot .. "/?.lua;" .. dir .. "/?.lua;" .. package.path
-- A runner copied out of the repository -- which is how its own suite exercises
-- it as the program a person runs -- resolves the two paths above against
-- wherever it was copied to, so the compiled modules it loads before doing
-- anything are not on either of them. This names where they actually are.
local modulesRoot = os.getenv("NUPP_TEST_MODULES")
if modulesRoot and modulesRoot ~= "" then
    package.path = modulesRoot .. "/?.lua;" .. modulesRoot .. "/?/init.lua;" .. package.path
end

-- Which engine runs the suites this process loads. Every suite record says so.
local engine = rawget(_G, "jit") and "luajit" or "core"

-- NUPP_TEST_WORKTRACE names a directory each process records the compiler work
-- its cases do in (`tests/helpers/worktrace.lua`), to find work repeated.
local worktrace = nil
if (os.getenv("NUPP_TEST_WORKTRACE") or "") ~= "" then
    worktrace = require("helpers.worktrace")
    worktrace.install(os.getenv("NUPP_TEST_WORKTRACE"))
end

require("nupp.runtime.standardos")

package.preload.testjson = package.preload.testjson or function()
    local native = require("serde.json")

    local json = {
        NULL = native.NULL,
        EMPTY_ARRAY = native.EMPTY_ARRAY,
        EMPTY_OBJECT = native.EMPTY_OBJECT,
        arrayOf = native.arrayof,
        asArray = native.asarray,
        asObject = native.asobject,
        isArray = native.isarray,
        encode = native.encodevalue,
        newWriter = native.Writer.of,
    }

    -- The facade answers a reason now; the runner's callers want a raise.
    function json.decode(text)
        local value, reason = native.decodevalue(text, native.NULL)
        if reason ~= nil then
            error(reason, 2)
        end

        return value
    end

    function json.pull(text, shape)
        local value, reason = native.pull(text, shape, native.NULL)
        if reason ~= nil then
            error(reason, 2)
        end

        return value
    end

    return json
end

local testJson = require("testjson")

-- The version of the --json report, which `--rerun` reads back. A report of any
-- other version is refused rather than migrated.
local REPORT_SCHEMA_VERSION = 1

-- A failure message may quote whatever bytes a case produced, and a JSON report
-- cannot carry bytes that are not UTF-8: one such message used to lose the whole
-- report. Each byte outside a well-formed sequence is written as `\xNN` instead.
local function utf8Text(text)
    if not text:find("[\128-\255]") then
        return text
    end
    local out = {}
    local i, n = 1, #text
    while i <= n do
        local c = text:byte(i)
        local length = c < 0x80 and 1
            or c >= 0xC2 and c <= 0xDF and 2
            or c >= 0xE0 and c <= 0xEF and 3
            or c >= 0xF0 and c <= 0xF4 and 4
            or 0
        local valid = length > 0 and i + length - 1 <= n
        for k = i + 1, valid and i + length - 1 or i do
            local b = text:byte(k)
            if b < 0x80 or b > 0xBF then
                valid = false
            end
        end
        if valid and length >= 3 then
            local b = text:byte(i + 1)
            valid = not (c == 0xE0 and b < 0xA0)
                and not (c == 0xED and b > 0x9F)
                and not (c == 0xF0 and b < 0x90)
                and not (c == 0xF4 and b > 0x8F)
        end
        if valid then
            out[#out + 1] = text:sub(i, i + length - 1)
            i = i + length
        else
            out[#out + 1] = ("\\x%02X"):format(c)
            i = i + 1
        end
    end

    return table.concat(out)
end

local function utf8Strings(value, seen)
    if type(value) == "string" then
        return utf8Text(value)
    elseif type(value) ~= "table" then
        return value
    end
    seen = seen or {}
    if seen[value] then
        return value
    end
    seen[value] = true
    for key, item in pairs(value) do
        if type(item) == "string" or type(item) == "table" then
            value[key] = utf8Strings(item, seen)
        end
    end

    return value
end

local embedded = rawget(_G, "__NUPP_TEST_EMBEDDED") == true
local workerHost = rawget(_G, "__NUPP_TEST_WORKER_HOST") == true

-- `tmpnam` draws from a sequence that starts again in every process, so two
-- shards running at once are handed the same name, make the same directory, and
-- one writes the sample the other is about to compile. What is reported then
-- belongs to neither of them: a parse error against source the test that failed
-- never wrote.
--
-- Impossible while the whole suite ran in one process, which is what kept it
-- hidden until the shards arrived. Salted with both the shard and process, then
-- counted within the process, so a nested runner cannot restart the same name
-- sequence inside its parent's shard.
--
-- Every platform, not just Windows, which is where this started. A suite that
-- builds a library into its temporary directory, loads it, and is still holding
-- it when another shard is handed the same name and clears it out does not get
-- a confusing diagnostic: it gets the library deleted from under a live mapping
-- and a segmentation fault with nothing on the stack. That is what the Linux
-- workers were dying of, four at a time, in whichever suite they happened to be
-- in. macOS never showed it because its `tmpnam` template is per-process
-- already.
-- The name it answers is created here, because that is what it replaces:
-- LuaJIT's `os.tmpname` reserves the name by making the file, and a caller that
-- opens it for writing is reopening something that exists and is already its
-- own. Handing back a name for a file nobody had made left the capture path
-- creating it through `open` with a mode that never had to work before, and the
-- output could then not be read back by name. Callers that want a directory
-- remove it first, as they did before.
local rawTmpname, rawExit = os.tmpname, os.exit
local tempStem = rawTmpname()
os.remove(tempStem)
local processSalt
-- This process, for a lock to name its holder by, and the question a waiter asks
-- of that name. Both stay nil without FFI outside the VM, where a lock is judged
-- by age alone.
local processId, processAlive = nil, nil
do
    local stateSalt = tostring({}):match("0x(%x+)") or tostring(os.clock())
    local loaded, ffi = pcall(require, "ffi")
    if loaded then
        if ffi.os == "Windows" then
            ffi.cdef[[int _getpid(void);]]
            processId = tonumber(ffi.C._getpid())
            processAlive = function(pid)
                local declared = pcall(
                    ffi.cdef,
                    [[
                    void *OpenProcess(unsigned long, int, unsigned long);
                    int GetExitCodeProcess(void *, unsigned long *);
                    int CloseHandle(void *);
                    unsigned long GetLastError(void);
                    ]]
                )
                if not declared then
                    return true
                end
                local kernel = ffi.load("kernel32")
                -- PROCESS_QUERY_LIMITED_INFORMATION. A process this one may not
                -- query is still a process, so only ERROR_INVALID_PARAMETER --
                -- no process has that id -- says it is gone.
                local handle = kernel.OpenProcess(0x1000, 0, pid)
                if handle == nil then
                    return kernel.GetLastError() ~= 87
                end
                local code = ffi.new("unsigned long[1]")
                local asked = kernel.GetExitCodeProcess(handle, code) ~= 0
                kernel.CloseHandle(handle)

                return not asked or code[0] == 259
            end
        else
            ffi.cdef[[
            int getpid(void);
            int kill(int, int);
            ]]
            processId = tonumber(ffi.C.getpid())
            processAlive = function(pid)
                if ffi.C.kill(pid, 0) == 0 then
                    return true
                end
                -- EPERM: alive, and somebody else's. Everything else is ESRCH.

                return ffi.errno() == 1
            end
        end
        processSalt = tostring(processId) .. "-" .. stateSalt
    else
        -- The VM and the native core have no FFI but name their own process,
        -- and on POSIX a shell answers whether another one is still running.
        local named, hostpid = pcall(require, "nupp.compiler.hostpid")
        named = named and type(hostpid) == "table" and hostpid.get() ~= nil
        if named then
            processId = tonumber(hostpid.get())
            if package.config:sub(1, 1) ~= "\\" then
                processAlive = function(pid)
                    return os.execute(("kill -0 %d 2>/dev/null || ps -p %d >/dev/null 2>&1"):format(pid, pid)) == 0
                end
            end
            processSalt = tostring(processId) .. "-" .. stateSalt
        else
            -- Official Lua already reserves a process-distinct temporary name on
            -- the platforms where the portable compiler runs. Retain a state-local
            -- discriminator as a second boundary when FFI is unavailable.
            processSalt = stateSalt .. "-" .. tostring(os.time())
        end
    end
end
local shardSalt = ((os.getenv("NUPP_CACHE_DIR") or ""):match("shard%-(%d+)") or "0") .. "-" .. processSalt
local handedOut = 0
local reservedTempNames = {}

-- A name handed out here is as often made into a directory as used as a file:
-- a case removes the file, makes a project where it was, and runs the compiler
-- in it. `os.remove` cannot take a directory with anything in it, so each of
-- those outlived its run, and runs left tens of thousands of them in the
-- temporary directory until `tmpnam` ran out of names. Whatever is still at a
-- name this process handed out is removed whole, directory or not.
local function cleanupTempNames()
    local remaining = {}
    for _, path in ipairs(reservedTempNames) do
        if not os.remove(path) then
            remaining[#remaining + 1] = path
        end
    end
    reservedTempNames = {}
    if #remaining == 0 then
        return
    end
    local loaded, files = pcall(require, "io.internal.files")
    if not loaded then
        return
    end
    for _, path in ipairs(remaining) do
        pcall(function()
            if files.exists(path) then
                os.remove(path, true)
            end
        end)
    end
end

os.exit = function(code, close)
    cleanupTempNames()
    return rawExit(code, close)
end

os.tmpname = function()
    handedOut = handedOut + 1
    -- One raw temporary name supplies the platform's temporary directory. The
    -- process, state, shard and counter make every derived name distinct without
    -- repeatedly consuming libc's finite tmpnam sequence during a large run.
    local named = ("%s-%s-%d"):format((tempStem:gsub("\\", "/")), shardSalt, handedOut)
    local file, problem = io.open(named, "wb")
    assert(file, ("cannot reserve temporary name %s: %s"):format(named, tostring(problem)))
    file:close()
    reservedTempNames[#reservedTempNames + 1] = named

    return named
end

-- The suites predate Windows support and deliberately exercise shell-facing
-- CLI behaviour with POSIX commands. On Windows the VM's `system` and `popen`
-- otherwise hand those commands to cmd.exe even though the runner itself was
-- launched by Git Bash. Keep one shell dialect for the tests, and keep native
-- paths for the Windows programs those commands start.
-- Suites can reinstall the process operations. The runner uses this table to
-- keep the Windows shell while looking up the current operations elsewhere.
local runnerShell = {
    popen = function(command, mode)
        return io.popen(command, mode)
    end,
    execute = function(command)
        return os.execute(command)
    end,
}
if package.config:sub(1, 1) == "\\" then
    -- Load the standard I/O provider before installing the test wrapper. A
    -- standalone copy of the runner can use the LuaJIT CRT when it is absent.
    local standardIO = package.loaded["nupp.runtime.standardio"]
    if standardIO == nil then
        local loaded, module = pcall(require, "nupp.runtime.standardio")
        standardIO = loaded and module or nil
    end
    local rawExecute, rawPopen = os.execute, io.popen
    -- The VM's and the native core's popen take an argument vector; only a
    -- copied runner on plain LuaJIT (which has `jit`) has the CRT's string.
    local nativePopen = (standardIO and rawPopen == standardIO.popen) or rawget(_G, "jit") == nil
    -- Rejected empty as well as absent: an undefined workflow variable reaches a
    -- step as the empty string, which is true in Lua, so a bare `assert` let it
    -- through and every shelled-out command became `""` instead.
    local bash = os.getenv("NUPP_TEST_BASH")
    if not bash or bash == "" then
        bash = os.getenv("NUPP_BASH")
    end
    assert(bash and bash ~= "", "NUPP_TEST_BASH or NUPP_BASH must name Git Bash on Windows")
    local nativeMarker = "__NUPP_WINDOWS_COMMAND__"
    _G.__NUPP_TEST_CMD_MARKER = nativeMarker
    _G.__NUPP_TEST_BASH = bash

    -- The result cache is loaded under its own chunk name, and its tool and
    -- `git ls-files` lookups are shell commands too.
    local function usesTestShell(source)
        return source == "@nupp:test-runner"
            or source == "@nupp:test-cache"
            or source:find("/tests/", 1, true) ~= nil
            or source:match("^@?tests/") ~= nil
    end

    -- Asked for when a test wants it, not while this file loads. `io.popen` is
    -- refused in a shared worker lane, and a `pwd` nothing has asked for yet is
    -- no reason to be refused: reading it eagerly failed every Nupp worker on
    -- Windows the moment the suite got far enough to start one, and took every
    -- suite in those lanes down as unrun with it.
    local cwdValue

    local function currentDirectory()
        if not cwdValue then
            local pipe = assert(rawPopen("cd"))
            cwdValue = assert(pipe:read("*l")):gsub("\\", "/")
            pipe:close()
        end

        return cwdValue
    end

    local function script(command)
        command = command:gsub("(%a):/", function(drive)
            return "/" .. drive:lower() .. "/"
        end)
        local path = os.tmpname() .. ".sh"
        local file = assert(io.open(path, "wb"))
        file:write(command, "\n")
        file:close()

        return path
    end

    local function invocation(path)
        -- The VM hands cmd a command line exactly as written.
        return ('"%s" "%s"'):format(bash:gsub('"', '\\"'), path:gsub('"', '\\"'))
    end

    function runnerShell.execute(command)
        local path = script(command)
        local result = rawExecute(invocation(path))
        os.remove(path)

        return result
    end

    os.execute = function(command)
        if type(command) ~= "string" then
            return rawExecute(command)
        end
        if command:sub(1, #nativeMarker) == nativeMarker then
            return rawExecute(command:sub(#nativeMarker + 1))
        end
        local caller = getinfo(2, "S")
        local source = caller and caller.source:gsub("\\", "/") or ""
        if not usesTestShell(source) then
            return rawExecute(command)
        end

        return runnerShell.execute(command)
    end

    function runnerShell.popen(command, mode)
        if command == "pwd" then
            local unread = true
            return {
                read = function()
                    if not unread then
                        return nil
                    end
                    unread = false

                    return currentDirectory()
                end,
                lines = function()
                    return function()
                        if not unread then
                            return nil
                        end
                        unread = false

                        return currentDirectory()
                    end
                end,
                close = function()
                    return true
                end,
                _drop = function()
                end,
            }
        end
        local path = script(command)
        -- The public process API takes argv directly. Sending its Bash launch
        -- through cmd.exe quotes it a second time and fails before Bash starts.
        -- A copied runner on plain LuaJIT still uses the CRT string interface.
        local launch = nativePopen and {bash, path} or ('"' .. invocation(path) .. '"')
        local pipe = assert(rawPopen(launch, mode))
        local proxy = {}
        local closed = false
        function proxy:read(...)
            return pipe:read(...)
        end

        function proxy:lines(...)
            return pipe:lines(...)
        end

        function proxy:close()
            if closed then
                return true
            end
            closed = true
            local result = {pipe:close()}
            os.remove(path)

            return unpack(result)
        end

        function proxy:_drop()
            self:close()
        end

        return proxy
    end

    io.popen = function(command, mode)
        if type(command) ~= "string" then
            return rawPopen(command, mode)
        end
        if command:sub(1, #nativeMarker) == nativeMarker then
            return rawPopen(command:sub(#nativeMarker + 1), mode)
        end
        local caller = getinfo(2, "S")
        local source = caller and caller.source:gsub("\\", "/") or ""
        if not usesTestShell(source) then
            return rawPopen(command, mode)
        end

        return runnerShell.popen(command, mode)
    end
end

local caseDefinitions = setmetatable({}, {__mode = "k"})
rawset(_G, "__NUPP_TEST_CASE_DEFINITIONS", caseDefinitions)
local test = require("assert")

local asJson = false
local workerReportPath = nil
local verbose = false
-- Suites named on the command line. A list rather than one name: `nupp test a b`
-- used to keep whichever came last and silently run something else, or nothing.
local only = nil
local chosen = {}
local chosenSet = nil
-- Exact stable case IDs selected directly or read from a previous report.
-- Case selection stays serial: a failure rerun is deliberately narrow, and
-- keeping its IDs out of the suite queue protocol keeps that protocol about
-- schedulable suite slices.
local chosenCases = {}
local chosenCaseCount = 0
local seenCaseIds = {}
-- A lifecycle-hook failure is a suite failure, not a selectable case. A rerun
-- executes that whole suite so a repaired beforeAll or afterAll still proves
-- its cases rather than turning into an empty green run.
local wholeSuites = {}
-- A suite that does not load is one `<load>` failure, rerun whole like a hook's.
local SYNTHETIC_CASES = {["<shard>"] = true, ["<unrun>"] = true, ["<load>"] = true,}
local rerunReport = nil
-- Suites this process is to run, when a parent has split them up. Empty means "decide
-- for yourself", which is what the run a person starts does.
local shard = {}
-- Named coverage a workflow asked for, and coverage it asked to be left out.
-- A group expands to suite names once the suites have been discovered, because
-- a group may be a glob and a glob has nothing to expand against until then.
local chosenGroups = {}
local excludedNames = {}
local excludedGroups = {}
-- Which execution lane to keep: `shared` runs in Nupp worker states, `shell`
-- shares reusable process workers, and `isolated` needs a process boundary
-- around its runtime state. A full run combines the latter two on one process
-- worker queue, but they remain separate answers to `--lane`.
local lane = nil
local scope = nil
local fresh = false
local audit = false
-- `--list-suites` and `--list-groups` answer what a run would cover without
-- running it, which is what a workflow author and its review need.
local listing = nil
-- Where the work this process is to take from lives, when a parent handed out a
-- queue rather than a list. Empty means "decide for yourself" the same way an
-- empty shard does.
local queueDir = nil
-- An isolated queue worker is a supervisor only. It claims work dynamically,
-- but runs every claimed piece in a new process so process-global state cannot
-- cross the suite boundary.
local queueMode = os.getenv("NUPP_TEST_FRESH_QUEUE_PIECES") == "1" and "isolated"
    or os.getenv("NUPP_TEST_SHARED_LANE") == "1" and "shared"
    or nil
local supervisedPiece = os.getenv("NUPP_TEST_SUPERVISED_PIECE") == "1"
local jobs = nil
local colorMode = "auto"
local colorSeen = false
local colorProblem = nil
-- How many rows the timing report shows, and whether it shows one at all. A run
-- always measures; this only decides how much of the measurement is printed.
-- `--timings` on its own means every suite and every test, which is what a
-- person asking where the time went wants.
local timingRows = 15
for _, argument in ipairs(arg) do
    if argument == "--json" then
        asJson = true
    elseif argument:match("^%-%-worker%-report=") then
        local path = argument:sub(#"--worker-report=" + 1)
        if workerReportPath ~= nil or path == "" then
            io.stderr:write("nupp: --worker-report requires one nonempty path\n")
            os.exit(2)
        end
        workerReportPath = path
    elseif argument == "--fresh" then
        fresh = true
    elseif argument == "--audit" then
        audit, fresh = true, true
    elseif argument:match("^%-%-scope=") then
        scope = argument:sub(#"--scope=" + 1)
        if scope ~= "unit"
            and scope ~= "component"
            and scope ~= "integration"
            and scope ~= "delivery"
            and scope ~= "all"
        then
            io.stderr:write("nupp: --scope must be unit, component, integration, delivery, or all\n")
            os.exit(2)
        end
    elseif argument == "--verbose" then
        verbose = true
    elseif argument == "--color" then
        if colorSeen and colorMode ~= "always" then
            colorProblem = "color was both asked for and refused"
        end
        colorMode, colorSeen = "always", true
    elseif argument == "--no-color" then
        if colorSeen and colorMode ~= "never" then
            colorProblem = "color was both asked for and refused"
        end
        colorMode, colorSeen = "never", true
    elseif argument:match("^%-%-color=") then
        local wanted = argument:match("^%-%-color=(.*)$")
        if wanted ~= "always" and wanted ~= "never" and wanted ~= "auto" then
            colorProblem = "--color must be always, never, or auto"
        elseif colorSeen and colorMode ~= wanted then
            colorProblem = "color was both asked for and refused"
        else
            colorMode, colorSeen = wanted, true
        end
    elseif argument == "--timings" then
        timingRows = math.huge
    elseif argument:match("^%-%-timings=") then
        timingRows = tonumber(argument:match("^%-%-timings=(%d+)$")) or timingRows
    elseif argument:match("^%-%-jobs=") then
        jobs = tonumber(argument:match("^%-%-jobs=(%d+)$"))
    elseif argument:match("^%-%-queue=") then
        queueDir = argument:sub(#"--queue=" + 1)
    elseif argument:match("^%-%-shard=") then
        for name in argument:sub(#"--shard=" + 1):gmatch("[^,]+") do
            shard[#shard + 1] = name
        end
    elseif argument:match("^%-%-group=") then
        for name in argument:sub(#"--group=" + 1):gmatch("[^,]+") do
            chosenGroups[#chosenGroups + 1] = name
        end
    elseif argument:match("^%-%-exclude=") then
        for name in argument:sub(#"--exclude=" + 1):gmatch("[^,]+") do
            excludedNames[#excludedNames + 1] = name
        end
    elseif argument:match("^%-%-exclude%-group=") then
        for name in argument:sub(#"--exclude-group=" + 1):gmatch("[^,]+") do
            excludedGroups[#excludedGroups + 1] = name
        end
    elseif argument:match("^%-%-lane=") then
        lane = argument:sub(#"--lane=" + 1)
        if lane ~= "shared" and lane ~= "shell" and lane ~= "isolated" then
            io.stderr:write("nupp: --lane must be shared, shell, or isolated\n")
            os.exit(2)
        end
    elseif argument == "--list-suites" then
        listing = "suites"
    elseif argument == "--list-cases" then
        listing = "cases"
    elseif argument == "--list-groups" then
        listing = "groups"
    elseif argument == "--budgets" then
        listing = "budgets"
    elseif argument:match("^%-%-case=") then
        local id = argument:sub(#"--case=" + 1)
        if id == "" then
            io.stderr:write("nupp: --case requires a stable case ID\n")
            os.exit(2)
        end
        if not chosenCases[id] then
            chosenCases[id] = true
            chosenCaseCount = chosenCaseCount + 1
        end
    elseif argument:match("^%-%-rerun=") then
        if rerunReport ~= nil then
            io.stderr:write("nupp: --rerun may be specified only once\n")
            os.exit(2)
        end
        rerunReport = argument:sub(#"--rerun=" + 1)
    elseif argument:sub(1, 1) ~= "-" then
        chosen[#chosen + 1] = argument
        only = #chosen == 1 and argument or nil
    else
        io.stderr:write("nupp: unknown test option: " .. argument .. "\n")
        os.exit(2)
    end
end
if workerReportPath and (not asJson or listing or embedded) then
    io.stderr:write("nupp: --worker-report requires a process JSON report\n")
    os.exit(2)
end
if colorProblem then
    io.stderr:write("nupp: " .. colorProblem .. "\n")
    os.exit(2)
end
if rerunReport ~= nil then
    local file, problem = io.open(rerunReport, "rb")
    if not file then
        io.stderr:write(("nupp: cannot read failure report %s: %s\n"):format(rerunReport, tostring(problem)))
        os.exit(2)
    end
    local text = file:read("*a") or ""
    file:close()
    local decoded, report = pcall(testJson.decode, text)
    if not decoded or type(report) ~= "table" or type(report.tests) ~= "table" then
        io.stderr:write(("nupp: %s is not a test JSON report\n"):format(rerunReport))
        os.exit(2)
    end
    if report.schemaVersion ~= REPORT_SCHEMA_VERSION then
        local found = report.schemaVersion == nil and "has no schema version"
            or ("is a test report of schema version %s"):format(tostring(report.schemaVersion))
        io.stderr:write(
            ("nupp: %s %s; this runner reads schema version %d\n"):format(rerunReport, found, REPORT_SCHEMA_VERSION)
        )
        os.exit(2)
    end
    local rerunFailureCount = 0
    local rerunSelectionCount = 0
    for _, record in ipairs(report.tests) do
        if type(record) == "table" and record.status == "failed" then
            rerunFailureCount = rerunFailureCount + 1
            local id = record.id
            if type(id) ~= "string" then
                io.stderr:write(("nupp: failed test in %s has no stable ID\n"):format(rerunReport))
                os.exit(2)
            elseif record.name == "<shard>" then
                -- A worker-level failure is followed by one `<unrun>` record for every
                -- queue piece it failed to report. Those records name real suites; this
                -- aggregate names the worker and is not itself a selectable case.
            elseif (
                record.name == "beforeAll"
                or record.name == "afterAll"
                or record.name == "<unrun>"
                or record.name == "<load>"
            )
                and type(record.suite) == "string"
            then
                wholeSuites[record.suite] = true
                chosen[#chosen + 1] = record.suite
                rerunSelectionCount = rerunSelectionCount + 1
            else
                rerunSelectionCount = rerunSelectionCount + 1
                if not chosenCases[id] then
                    chosenCases[id] = true
                    chosenCaseCount = chosenCaseCount + 1
                end
            end
        end
    end
    if rerunFailureCount == 0 then
        io.stderr:write(("nupp: %s contains no failed tests\n"):format(rerunReport))
        os.exit(2)
    elseif rerunSelectionCount == 0 then
        io.stderr:write(("nupp: %s contains no rerunnable failed tests\n"):format(rerunReport))
        os.exit(2)
    end
end
if chosenCaseCount > 0 then
    for id in pairs(chosenCases) do
        local suite = id:match("^([^/]+)/.+$")
        if not suite then
            io.stderr:write(("nupp: invalid stable case ID %s (expected suite/case)\n"):format(id))
            os.exit(2)
        end
        chosen[#chosen + 1] = suite
    end
end
if #chosen > 0 then
    chosenSet = {}
    for _, name in ipairs(chosen) do
        chosenSet[name] = true
    end
end

-- Tests often run a command specifically to make it print a diagnostic. Lua's
-- `io.output` cannot capture that command's inherited descriptors, so redirect
-- the descriptors themselves. The runner keeps duplicates for its own progress
-- marks, which must stay visible while a test owns the usual stdout and stderr.
local capture
local progressWrite
local useColor = false
local pauseBriefly = nil
local exclusiveCreate = nil
local silenceProcessOutput = function()
    return function()
    end
end

-- Declares C functions to `ffi`. Not spelled `ffi.cdef [[...]]`: the checker
-- takes that for a LuaJIT declaration block, which the native core then
-- compiles as a call through no table at all.
local function declare(ffi, declarations)
    local cdef = ffi.cdef
    cdef(declarations)
end

-- The descriptor the marks go to, for handing to a worker.
--
-- LuaJIT's FFI, or on the native core, which has none, the few C calls this
-- runner makes, handed to it by the command that starts it
-- (nupp.tools.cli.testhost) under the names the FFI gives them. Only what the
-- descriptor and process-group code below calls is here; anything else it asks
-- for raises, which the optional parts of that code already guard against.
local function hostFfi()
    local loaded, ffi = pcall(require, "ffi")
    if loaded then
        return true, ffi
    end
    local windows = package.config:sub(1, 1) == "\\"

    local function systemName()
        if windows then
            return "Windows"
        end
        local pipe = runnerShell.popen("uname -s 2>/dev/null")
        local name = pipe and pipe:read("*l") or ""
        if pipe then
            pipe:close()
        end

        return name == "Darwin" and "OSX" or "Linux"
    end

    local function unsupported(what)
        return function()
            error("the runner has no " .. what .. " here", 2)
        end
    end

    local handed = rawget(_G, "__NUPP_TEST_HOST_CALLS")
    if type(handed) == "table" then
        local C = setmetatable({}, {
            __index = function(_, name)
                local f = handed[name]
                if f == nil then
                    error("the core runner binds no C function " .. tostring(name), 2)
                end

                return f
            end,
        })

        return true, {
            os = systemName(),
            C = C,
            cdef = function()
            end,
            errno = unsupported("ffi.errno"),
            cast = unsupported("ffi.cast"),
        }
    end

    return false
end

-- A worker cannot be told "your parent's standard output": `popen` has already
-- made that the pipe the report comes back on, and a mark written there lands in
-- the middle of the document. So the parent keeps a duplicate of its own stream
-- and lets the worker inherit it, which is a descriptor that still means the
-- terminal on the other side of the fork.
local progressFd = nil
local sharedProgressStream = false
local buildTrace = nil
-- Read before the block below stops exporting it, so this process still traces
-- while the nested runners its cases launch do not.
local traceCases = os.getenv("NUPP_TEST_TRACE_CASES") ~= nil
do
    local loaded, ffi = hostFfi()
    if loaded then
        if ffi.os == "Windows" then
            declare(
                ffi,
                [[
            int _dup(int);
            int _dup2(int, int);
            int _open(const char *, int, int);
            int _close(int);
            int fflush(void *);
            int _write(int, const void *, unsigned int);
            int _isatty(int);
            int _putenv_s(const char *, const char *);
            void Sleep(unsigned long);
         ]]
            )
        else
            declare(
                ffi,
                [[
            int dup(int);
            int dup2(int, int);
            int open(const char *, int, int);
            int close(int);
            int fflush(void *);
            long write(int, const void *, unsigned long);
            int isatty(int);
            int setenv(const char *, const char *, int);
            int unsetenv(const char *);
            int usleep(unsigned int);
         ]]
            )
        end
        local C = ffi.C
        local traceDir = os.getenv("NUPP_BUILD_TRACE_DIR")
        if traceDir and traceDir ~= "" then
            local inherited = os.getenv("NUPP_BUILD_TRACE_CASE")
            buildTrace = function(suite, name, elapsed)
                local label = suite .. "/" .. name
                local value = elapsed == nil and label or inherited
                if ffi.os == "Windows" then
                    C._putenv_s("NUPP_BUILD_TRACE_CASE", value or "")
                elseif value then
                    C.setenv("NUPP_BUILD_TRACE_CASE", value, 1)
                else
                    C.unsetenv("NUPP_BUILD_TRACE_CASE")
                end
                if elapsed ~= nil then
                    local file = io.open(traceDir .. "/cases-" .. tostring(processId) .. ".jsonl", "ab")
                    if file then
                        file:write(
                            testJson.encode({
                                kind = "case",
                                case = label,
                                pid = processId,
                                durationMs = elapsed
                            }),
                            "\n"
                        )
                        file:close()
                    end
                end
            end
        end
        local create = ffi.os == "Windows" and 0x0100 or (ffi.os == "OSX" and 0x200 or 0x40)
        local exclusive = ffi.os == "Windows" and 0x0400 or (ffi.os == "OSX" and 0x800 or 0x80)
        local truncate = ffi.os == "Windows" and 0x0200 or (ffi.os == "OSX" and 0x400 or 0x200)
        local binary = ffi.os == "Windows" and 0x8000 or 0
        local dup = ffi.os == "Windows" and C._dup or C.dup
        local dup2 = ffi.os == "Windows" and C._dup2 or C.dup2
        local open = ffi.os == "Windows" and C._open or C.open
        local close = ffi.os == "Windows" and C._close or C.close
        local write = ffi.os == "Windows" and C._write or C.write
        local isatty = ffi.os == "Windows" and C._isatty or C.isatty
        exclusiveCreate = function(path)
            local fd = open(path, create + exclusive + 1 + binary, tonumber("600", 8))
            if fd < 0 then
                return false
            end
            -- When, and by whom: a waiter keeps waiting on a holder that is still
            -- running, and reclaims the lock of one that is not.
            local stamp = tostring(os.time()) .. (processId and " " .. processId or "") .. "\n"
            local stamped = tonumber(write(fd, stamp, #stamp)) == #stamp
            close(fd)
            if not stamped then
                os.remove(path)
                error("cannot timestamp exclusive lock " .. path, 0)
            end

            return true
        end
        pauseBriefly = ffi.os == "Windows" and function()
            C.Sleep(20)
        end or function()
            C.usleep(20000)
        end
        silenceProcessOutput = function()
            local function flush()
                io.stdout:flush();
                io.stderr:flush();
                C.fflush(nil)
            end

            flush()
            local savedOut, savedErr = dup(1), dup(2)
            local null = open(ffi.os == "Windows" and "NUL" or "/dev/null", 1 + binary, 384)
            assert(savedOut >= 0 and savedErr >= 0 and null >= 0, "cannot silence worker output")
            assert(dup2(null, 1) >= 0 and dup2(null, 2) >= 0, "cannot redirect worker output")
            close(null)

            return function()
                flush()
                assert(dup2(savedOut, 1) >= 0 and dup2(savedErr, 2) >= 0, "cannot restore worker output")
                close(savedOut);
                close(savedErr)
            end
        end
        -- Where a mark goes.
        --
        -- Progress and live failure details go to standard error. A worker is
        -- told a saved descriptor because its standard error is a file kept to ask why
        -- it died with, and a mark written there is a mark nobody sees. That is what
        -- made a sharded run silent: every worker was marking work off into its own
        -- file while the terminal waited for the first one to finish.
        local named = tonumber(rawget(_G, "__NUPP_TEST_PROGRESS_FD") or os.getenv("NUPP_TEST_PROGRESS_FD") or "")
        sharedProgressStream = named ~= nil
        -- Windows worker launches pass progress on stderr. A shell descriptor
        -- such as 9 does not carry over to the native Windows process.
        local statusFd = dup(ffi.os == "Windows" and 2 or named or 2)
        progressFd = statusFd

        -- This descriptor is for one runner process, not an ambient destination
        -- for commands its tests launch. Keeping the variable would make a nested
        -- `nupp test` bypass that test's capture and write into this progress line.
        local function stopExporting(variable)
            if os.getenv(variable) == nil then
                return
            end
            if ffi.os == "Windows" then
                pcall(C._putenv_s, variable, "")
            else
                pcall(C.unsetenv, variable)
            end
        end

        if named then
            stopExporting("NUPP_TEST_PROGRESS_FD")
        end
        -- The same argument, for the same reason, one variable along.
        --
        -- `NUPP_TEST_TRACE_CASES` makes a runner name each case on standard
        -- error, so a worker killed by a signal says where it was. It is a
        -- setting for this runner process: `traceCases` above is read before
        -- this, and a worker gets the behaviour from having been given a
        -- progress descriptor rather than from the environment. Left exported,
        -- it reaches every nested `nupp test` a case launches -- and a case that
        -- asserts on a nested runner's exact output then fails because of how
        -- the outer run was invoked, which is what happened the first time CI
        -- ran this variable across a whole group rather than one suite.
        stopExporting("NUPP_TEST_TRACE_CASES")
        -- A worker leads a process group of its own, which everything its cases
        -- start joins, so the parent can end every one of them together: see
        -- `groupedWorker`. Read once and unexported for the same reason as the two
        -- above -- a nested runner a case starts is inside this group, and must
        -- stay there rather than leave it for one of its own.
        --
        -- The run a person or a command starts does the same for itself, because
        -- a lone suite runs in this process rather than a worker and nothing else
        -- would end what its cases leave behind. It has no shell to do that for it,
        -- so it starts a watcher first, outside the group it is about to lead: when
        -- this process or whatever started it is gone, the watcher ends the group.
        -- That is what a killed `nupp test` needs, since what it started is
        -- otherwise left running with nobody to report to; one run under a
        -- wrapper that times out and kills only the command left a suite spinning
        -- for a day and a half. The command names itself in
        -- `NUPP_TEST_WATCH_PID`, since a shell may stand between the two.
        --
        -- Not from a terminal, where the run belongs to the shell's foreground
        -- job: leading a group of its own would take it out of reach of Ctrl-C
        -- and the shell's job control, which already end it together.
        local grouping = os.getenv("NUPP_TEST_PROCESS_GROUP") == "1"
        local watchedCommand = tonumber(os.getenv("NUPP_TEST_WATCH_PID") or "")
        stopExporting("NUPP_TEST_WATCH_PID")
        local leading = not grouping
            and ffi.os ~= "Windows"
            and not embedded
            and #shard == 0
            and not queueDir
            and isatty(0) == 0
            and isatty(1) == 0
            and isatty(2) == 0
        if leading then
            pcall(function()
                declare(ffi, [[int getppid(void);]])
                local watched = {tostring(processId)}
                local parent = tonumber(C.getppid())
                -- Started by init, or a launcher that has already gone, there is no
                -- parent left to lose.
                if parent and parent > 1 then
                    watched[#watched + 1] = tostring(parent)
                end
                if watchedCommand and watchedCommand > 1 and watchedCommand ~= parent then
                    watched[#watched + 1] = tostring(watchedCommand)
                end
                -- The workers this run starts give their own groups a grace a second
                -- shorter than this one, so theirs are ended first.
                local grace = math.max(2, 7 - (tonumber(os.getenv("NUPP_TEST_GROUP_DEPTH") or "") or 0))
                local alive = {}
                for _, pid in ipairs(watched) do
                    -- A process another user owns answers `kill -0` with a refusal, and
                    -- is still running; `ps` settles it.
                    alive[#alive + 1] = ("{ kill -0 %s 2>/dev/null || ps -p %s >/dev/null 2>&1; }"):format(pid, pid)
                end
                local group = tostring(processId)
                local watcher = table.concat(
                    {
                        "( trap '' HUP INT TERM",
                        "exec 3>&- 4>&- 5>&- 6>&- 7>&- 8>&- 9>&-",
                        "while " .. table.concat(alive, " && ") .. "; do sleep 1; done",
                        ("kill -0 -%s 2>/dev/null || exit 0"):format(group),
                        ("kill -TERM -%s 2>/dev/null"):format(group),
                        "waited=0",
                        (
                            "while kill -0 -%s 2>/dev/null && [ $waited -lt %d ]; do sleep 1; waited=$((waited + 1)); done"
                        ):format(group, grace),
                        ("kill -KILL -%s 2>/dev/null ) </dev/null >/dev/null 2>&1 &"):format(group),
                    },
                    "; "
                )
                runnerShell.execute(watcher)
            end)
        end
        if grouping and ffi.os ~= "Windows" then
            stopExporting("NUPP_TEST_PROCESS_GROUP")
        end
        if (grouping and ffi.os ~= "Windows") or leading then
            pcall(function()
                declare(
                    ffi,
                    [[
                int setpgid(int, int);
                typedef void (*nupp_test_signal_handler)(int);
                nupp_test_signal_handler signal(int, nupp_test_signal_handler);
                ]]
                )
                C.setpgid(0, 0)
                -- A shell starts a background command with SIGINT and SIGQUIT
                -- ignored, and every process this one starts would inherit that.
                -- The group is signalled on purpose now, so the defaults return.
                local default = ffi.cast("nupp_test_signal_handler", 0)
                local ignore = ffi.cast("nupp_test_signal_handler", 1)
                for _, signal in ipairs({2, 3}) do
                    local previous = C.signal(signal, default)
                    if previous ~= ignore then
                        C.signal(signal, previous)
                    end
                end
            end)
        end
        stopExporting("NUPP_TEST_FRESH_QUEUE_PIECES")
        stopExporting("NUPP_TEST_SHARED_LANE")
        stopExporting("NUPP_TEST_SUPERVISED_PIECE")

        local terminal = false
        local detected, answer = pcall(isatty, statusFd)
        if detected then
            terminal = answer ~= 0
        end

        local function requested(name)
            local value = os.getenv(name)
            return value ~= nil and value ~= "" and value ~= "0"
        end

        if colorMode == "always" then
            useColor = true
        elseif colorMode == "never" or requested("NO_COLOR") then
            useColor = false
        elseif requested("CLICOLOR_FORCE") then
            useColor = true
        else
            useColor = terminal and os.getenv("TERM") ~= "dumb"
        end

        progressWrite = function(text)
            write(statusFd, text, #text)
        end

        local function flush()
            io.stdout:flush();
            io.stderr:flush();
            C.fflush(nil)
        end

        local function read(path)
            local f = assert(io.open(path, "rb"), "cannot read captured test output")
            local text = f:read("*a")
            f:close()
            os.remove(path)

            return text
        end

        capture = embedded and function(run)
            -- File descriptors belong to the process, not to a Lua state. Redirecting
            -- them from several worker threads would make one test capture another's
            -- output and occasionally restore the wrong descriptor. Worker jobs keep
            -- Lua failures associated with their cases; suites that specifically test
            -- runner capture stay in the process-isolated lane below.
            local active = {stdout = {}, stderr = {}}
            rawset(_G, "__NUPP_TEST_CAPTURE", active)
            local originalPrint, originalWrite = print, io.write
            local originalStdout, originalStderr = io.stdout, io.stderr
            local fileOut, fileErr = assert(io.tmpfile()), assert(io.tmpfile())
            io.stdout, io.stderr = fileOut, fileErr
            print = function(...)
                local values = {}
                for index = 1, select("#", ...) do
                    values[index] = tostring(select(index, ...))
                end
                active.stdout[#active.stdout + 1] = table.concat(values, "\t") .. "\n"
            end
            io.write = function(...)
                for index = 1, select("#", ...) do
                    active.stdout[#active.stdout + 1] = tostring(select(index, ...))
                end
                return true
            end
            local ok, problem = pcall(run)
            fileOut:flush();
            fileErr:flush()
            fileOut:seek("set", 0);
            fileErr:seek("set", 0)
            active.stdout[#active.stdout + 1] = fileOut:read("*a") or ""
            active.stderr[#active.stderr + 1] = fileErr:read("*a") or ""
            print, io.write = originalPrint, originalWrite
            io.stdout, io.stderr = originalStdout, originalStderr
            fileOut:close();
            fileErr:close()
            rawset(_G, "__NUPP_TEST_CAPTURE", nil)

            return ok, problem, table.concat(active.stdout), table.concat(active.stderr)
        end or function(run)
            local outPath, errPath = os.tmpname(), os.tmpname()
            flush()
            local savedOut, savedErr = dup(1), dup(2)
            local out = open(outPath, 1 + create + truncate + binary, 384)
            local err = open(errPath, 1 + create + truncate + binary, 384)
            assert(savedOut >= 0 and savedErr >= 0 and out >= 0 and err >= 0, "cannot capture test output")
            assert(dup2(out, 1) >= 0 and dup2(err, 2) >= 0, "cannot redirect test output")
            close(out);
            close(err)
            local ok, problem = pcall(run)
            flush()
            assert(dup2(savedOut, 1) >= 0 and dup2(savedErr, 2) >= 0, "cannot restore test output")
            close(savedOut);
            close(savedErr)

            return ok, problem, read(outPath), read(errPath)
        end
    else
        -- The runner remains useful on a LuaJIT without descriptor access, but a
        -- host that cannot redirect descriptors cannot hide child-process output.
        local forced = os.getenv("CLICOLOR_FORCE")
        local refused = os.getenv("NO_COLOR")
        useColor = colorMode == "always"
            or (
                colorMode == "auto"
                and (refused == nil or refused == "" or refused == "0")
                and forced ~= nil
                and forced ~= ""
                and forced ~= "0"
            )
        progressWrite = function(text)
            local stream = io.stderr
            stream:write(text);
            stream:flush()
        end
        capture = function(run)
            local ok, problem = pcall(run)
            return ok, problem, "", ""
        end
        do
            -- The native core opens files through its own system calls, and
            -- their exclusive create is O_EXCL on every host it runs on.
            local bound, calls = pcall(require, "nupp.runtime.filecalls")
            if bound and type(calls) == "table" and type(calls.open) == "function" then
                -- Write (2), exclusive (32) and private (64), filecalls' flags.
                local EXCLUSIVE_PRIVATE_WRITE = 2 + 32 + 64
                exclusiveCreate = function(path)
                    local fd = calls.open(path, EXCLUSIVE_PRIVATE_WRITE)
                    if fd < 0 then
                        return false
                    end
                    local stamp = tostring(os.time()) .. (processId and " " .. processId or "") .. "\n"
                    local first = 1
                    while first <= #stamp do
                        local written = calls.write(fd, stamp, first)
                        if written <= 0 then
                            break
                        end
                        first = first + written
                    end
                    calls.close(fd)
                    if first <= #stamp then
                        os.remove(path)
                        error("cannot timestamp exclusive lock " .. path, 0)
                    end

                    return true
                end
            end
        end
    end
end

local failureWrite = progressWrite

if supervisedPiece then
    -- The supervisor owns the one progress mark for this queue piece. The fresh
    -- child still captures case output normally, but stays silent on the shared
    -- progress stream so a many-case suite remains one scheduling mark.
    progressWrite = function()
    end
end

local RESET = "\27[0m"

local function paint(code, text)
    return useColor and ("\27[" .. code .. "m" .. text .. RESET) or text
end

local function progressHeading(text)
    return paint("1;36", text)
end

-- Monotonic elapsed time includes subprocess waits without following wall-clock
-- adjustments. A negative duration makes an otherwise passing worker report
-- invalid. Builds without a native clock fall back to this process's CPU time.
local now
do
    local clocked, clock = pcall(require, "nupp.vm.clock")
    if clocked and type(clock) == "table" and type(clock.now) == "function" then
        now = clock.now
    end
    local ok, ffi = pcall(require, "ffi")
    local kind = ok and (ffi.os == "Linux" and 1 or ffi.os == "OSX" and 6) or nil
    if now == nil and kind then
        local declared = pcall(
            ffi.cdef,
            [[
         struct nupp_timespec { long tv_sec; long tv_nsec; };
         int clock_gettime(int, struct nupp_timespec *);
      ]]
        )
        if declared then
            local tv = ffi.new("struct nupp_timespec[1]")
            local called = pcall(function()
                assert(ffi.C.clock_gettime(kind, tv) == 0)
            end)
            if called then
                now = function()
                    assert(ffi.C.clock_gettime(kind, tv) == 0)
                    return tonumber(tv[0].tv_sec) * 1000 + tonumber(tv[0].tv_nsec) / 1000000
                end
            end
        end
    end
    now = now or function()
        return os.clock() * 1000
    end
end

-- A shard entry is a suite name, or `name#index/count` for one slice of a suite too
-- heavy to be left whole. A slice takes the cases whose position falls in it, which is
-- well defined because the case list is sorted before anything runs.
--
-- A list per suite rather than one entry, because packing is free to put two slices of
-- the same suite in one shard. Keyed singly, the second replaced the first and took its
-- cases with it: a run reported 1768 of 1790 tests and called itself green.
local wanted = nil
if #shard > 0 then
    wanted = {}
    for _, entry in ipairs(shard) do
        local name, index, count = entry:match("^(.-)#(%d+)/(%d+)$")
        name = name or entry
        local slices = wanted[name] or {}
        wanted[name] = slices
        slices[#slices + 1] = {index = tonumber(index) or 0, count = tonumber(count) or 1,}
    end
end

local suites = {}
-- Every suite there is, by name, whether or not this process was asked for it.
-- A process working from a queue does not know what it will run until it claims
-- it, so it cannot filter the listing the way one handed a list can.
local byName = {}
local discovered = {}
local suiteCatalog = {}
do
    local excludedDirectories = {
        fixtures = true,
        corpus = true,
        sessions = true,
        helpers = true,
        data = true,
        node_modules = true,
        [".git"] = true,
        [".rocks"] = true,
        build = true,
    }

    local function found(path)
        path = path:gsub("\\", "/"):gsub("^%./", "")
        for component in path:gmatch("([^/]+)/") do
            if excludedDirectories[component] then
                return
            end
        end
        local filename = path:match("([^/]+)$") or path
        local name, extension = filename:match("^(.*test)%.([^.]+)$")
        if name and (extension == "lua" or extension == "nupp") then
            if byName[name] then
                io.stderr:write(("nupp: duplicate test suite %s: %s and %s\n"):format(name, byName[name].path, path))
                os.exit(2)
            end
            local info = {name = name, extension = extension, path = path}
            byName[name] = info
            discovered[#discovered + 1] = info
            suiteCatalog[#suiteCatalog + 1] = path
        end
    end

    local inherited = rawget(_G, "__NUPP_TEST_SUITE_CATALOG")
    if type(inherited) == "string" then
        for path in inherited:gmatch("[^\n]+") do
            found(path)
        end
    else
        local fs = require("nupp.compiler.fs")
        local root = fs.absolute(dir)
        local prefix = root:sub(-1) == "/" and root or root .. "/"
        for _, path in ipairs(
            fs.listFiles(root, function(name)
                return excludedDirectories[name] == true
            end)
        ) do
            found(path:sub(#prefix + 1))
        end
    end
end
table.sort(suiteCatalog)
suiteCatalog = table.concat(suiteCatalog, "\n")

--- The named groups, or an empty set when the file a checkout carries is absent.
--- Absent is only reachable from a runner copied out of the repository, which is
--- how the runner's own suite exercises it; a copy that names no group needs no
--- group definitions.
local repositoryPolicy = nil

local function groupDefinitions()
    local loaded, definitions, policy = pcall(dofile, dir .. "/groups.lua")
    repositoryPolicy = loaded and policy or nil
    if not loaded or type(definitions) ~= "table" then
        local present = io.open(dir .. "/groups.lua", "rb")
        if present then
            present:close()
            io.stderr:write("nupp: cannot load test groups: " .. tostring(definitions) .. "\n")
            os.exit(2)
        end
        return {}
    end

    return definitions
end

--- Each suite's time budget (tests/budgets.lua), or nil for a runner copied out
--- of the repository, which carries none.
local budgetPolicy = nil

do
    local present = io.open(dir .. "/budgets.lua", "rb")
    if present then
        present:close()
        local loaded, policy = pcall(dofile, dir .. "/budgets.lua")
        if not loaded or type(policy) ~= "table" then
            io.stderr:write("nupp: cannot load test budgets: " .. tostring(policy) .. "\n")
            os.exit(2)
        end
        budgetPolicy = policy
    end
end

--- The Lua pattern a `*` glob over suite names stands for.
local function globPattern(glob)
    return "^" .. glob:gsub("[%^%$%(%)%%%.%[%]%+%-%?]", "%%%0"):gsub("%*", ".*") .. "$"
end

--- Every suite a group names, by name. A member is a suite name or a `*` glob
--- over suite names, and one written `!name` takes a suite a glob matched back
--- out. A member matching nothing is an error, and so is an exclusion of a
--- suite the group does not hold: a group that silently covers less, or other
--- than, it says is the failure this file exists to end.
local function expandGroup(name, definitions)
    local members = definitions[name]
    if not members then
        local known = {}
        for group in pairs(definitions) do
            known[#known + 1] = group
        end
        table.sort(known)
        io.stderr:write(("nupp: no test group named %s (have %s)\n"):format(name, table.concat(known, ", ")))
        os.exit(2)
    end

    local matched = {}
    local excluded = {}
    for _, member in ipairs(members) do
        local hits = 0
        if member:sub(1, 1) == "!" then
            excluded[#excluded + 1], hits = member:sub(2), 1
        elseif member:find("*", 1, true) then
            local pattern = globPattern(member)
            for _, info in ipairs(discovered) do
                if info.name:match(pattern) then
                    matched[info.name], hits = true, hits + 1
                end
            end
        elseif byName[member] then
            matched[member], hits = true, 1
        end
        if hits == 0 then
            io.stderr:write(("nupp: test group %s names %s, which matches no suite\n"):format(name, member))
            os.exit(2)
        end
    end
    for _, suite in ipairs(excluded) do
        if not matched[suite] then
            io.stderr:write(("nupp: test group %s excludes %s, which it does not hold\n"):format(name, suite))
            os.exit(2)
        end
        matched[suite] = nil
    end

    return matched
end

do
    local definitions = nil

    local function definitionsOnce()
        definitions = definitions or groupDefinitions()
        return definitions
    end

    definitionsOnce()
    if repositoryPolicy and repositoryPolicy.scopes then
        local valid = {unit = true, component = true, integration = true, delivery = true}
        -- A named scope wins over a glob's; a glob claiming no suite is an
        -- error, as a group member matching nothing is.
        local globs = {}
        for glob, globScope in pairs(repositoryPolicy.scopeGlobs or {}) do
            globs[#globs + 1] = {glob = glob, pattern = globPattern(glob), scope = globScope, hits = 0}
        end
        table.sort(globs, function(left, right)
            return left.glob < right.glob
        end)
        for _, info in ipairs(discovered) do
            info.scope = repositoryPolicy.scopes[info.name]
            for _, glob in ipairs(globs) do
                if info.name:match(glob.pattern) then
                    glob.hits = glob.hits + 1
                    info.scope = info.scope or glob.scope
                end
            end
            if not valid[info.scope] then
                io.stderr:write("nupp: test suite " .. info.name .. " has no valid scope in tests/groups.lua\n")
                os.exit(2)
            end
        end
        for _, glob in ipairs(globs) do
            if glob.hits == 0 then
                io.stderr:write(("nupp: tests/groups.lua scopes %s, which matches no suite\n"):format(glob.glob))
                os.exit(2)
            end
        end
    elseif scope and scope ~= "all" then
        io.stderr:write("nupp: --scope requires scope definitions in tests/groups.lua\n")
        os.exit(2)
    end
    -- A requirement naming a suite that no longer exists would quietly stop
    -- meaning anything, as a group member would.
    for key, requirement in pairs(repositoryPolicy and repositoryPolicy.runtimes or {}) do
        local suiteName = key:match("^[^/]+")
        if not byName[suiteName] then
            io.stderr:write(("nupp: tests/groups.lua requires a runtime of %s, which names no suite\n"):format(key))
            os.exit(2)
        elseif requirement.runtime ~= "vm" and requirement.runtime ~= "core"
            or type(requirement.reason) ~= "string"
        then
            io.stderr:write(("nupp: tests/groups.lua requires vm or core of %s, with a reason\n"):format(key))
            os.exit(2)
        end
    end

    for _, name in ipairs(chosenGroups) do
        chosenSet = chosenSet or {}
        for suite in pairs(expandGroup(name, definitionsOnce())) do
            chosenSet[suite] = true
        end
    end

    -- Exclusion answers "run everything this workflow has not already run",
    -- which is how a focused early gate stops being repeated verbatim inside
    -- the later broad one.
    local removed = {}
    for _, name in ipairs(excludedNames) do
        if not byName[name] then
            io.stderr:write(("nupp: no test suite named %s to exclude\n"):format(name))
            os.exit(2)
        end
        removed[name] = true
    end
    for _, name in ipairs(excludedGroups) do
        for suite in pairs(expandGroup(name, definitionsOnce())) do
            removed[suite] = true
        end
    end

    if listing == "groups" then
        local names = {}
        for name in pairs(definitionsOnce()) do
            names[#names + 1] = name
        end
        table.sort(names)
        for _, name in ipairs(names) do
            local members = {}
            for suite in pairs(expandGroup(name, definitionsOnce())) do
                members[#members + 1] = suite
            end
            table.sort(members)
            io.stdout:write(("%s: %s\n"):format(name, table.concat(members, " ")))
        end
        os.exit(0)
    end

    for _, info in ipairs(discovered) do
        local name = info.name
        local explicit = chosenSet ~= nil or wanted ~= nil or queueDir ~= nil or #chosenGroups > 0
        local includedScope = scope == "all"
            or scope and scope == info.scope
            or not scope and (info.scope ~= "delivery" or explicit)
        if not removed[name]
            and includedScope
            and (not chosenSet or chosenSet[name])
            and (not wanted or wanted[name])
            and not queueDir
        then
            suites[#suites + 1] = info
        end
    end
end

table.sort(suites, function(a, b)
    return a.name .. "." .. a.extension < b.name .. "." .. b.extension
end)

-- What runs the shared lane: Nupp worker states inside a LuaJIT host, or
-- processes, where a worker shares no Lua state with the runner.
local processes = {core = "core processes", luajit = "LuaJIT processes"}
local sharedWorkers = workerHost and "Nupp workers" or processes[engine]

-- Audit test code and hooks, excluding capture files and runner bookkeeping.
local function audited(fn, ...)
    if not audit then
        return pcall(fn, ...)
    end
    local previous = rawget(_G, "__NUPP_TEST_AUDIT_ACTIVE")
    rawset(_G, "__NUPP_TEST_AUDIT_ACTIVE", true)
    local ok, first, second = pcall(fn, ...)
    rawset(_G, "__NUPP_TEST_AUDIT_ACTIVE", previous)

    return ok, first, second
end

-- The project environment Nupp suites are checked in on the core, made once.
local coreSuiteEnvironment = nil

local function loadSuite(suite)
    local path = dir .. "/" .. suite.path
    if suite.extension == "lua" then
        local ok, loaded, cleanup = audited(dofile, path)
        if not ok then
            error(loaded, 0)
        end
        return loaded, cleanup
    end

    -- On the native core there is no image to load. The chunk compiler the
    -- runner carries compiles the suite as a module instance, checked in the
    -- project's environment with the prelude it keeps, and loading it runs it.
    local carried, corechunk = pcall(require, "nupp.compiler.vm.corechunk")
    if carried then
        local fs = require("nupp.compiler.fs")
        if coreSuiteEnvironment == nil then
            coreSuiteEnvironment = require("nupp.compiler.project.env").new(fs.dirname(fs.absolute(dir)))
            corechunk.useEnvironment(coreSuiteEnvironment)
        end
        local moduleName = suite.path:match("^nupp/") and suite.path:gsub("%.nupp$", ""):gsub("/", ".") or suite.name
        local text = assert(fs.readFile(path))
        local bytes, problem = corechunk.compileProgram(text, path, "@" .. path, moduleName)
        if not bytes then
            error("cannot compile Nupp test suite " .. path .. ": " .. tostring(problem), 0)
        end
        local ok, loaded = audited(function()
            local value, failure = load(bytes, "@" .. path, "b")
            if failure ~= nil then
                error(failure, 0)
            end

            return value
        end)
        if not ok then
            error(loaded, 0)
        end

        return loaded, nil
    end

    error("Nupp test suites run on the VM or the native core: " .. path, 0)
end

--- Where a test function is written, which is stable and worth reporting even
--- when it passes.
local function definedAt(fn)
    if fn == nil then
        return nil, nil
    end
    local parameterized = caseDefinitions[fn]
    if parameterized ~= nil then
        return parameterized.file, parameterized.line
    end
    local info = getinfo(fn, "S")
    if not info then
        return nil, nil
    end

    return (info.source or ""):gsub("^@", ""), info.linedefined
end

--- Splits "tests/foo.lua:42: message" into its parts. A Lua error need not carry
--- a position at all, so the message is returned whole when it does not.
local function errorPosition(message)
    local file, line, rest = tostring(message):match("^(.-):(%d+): (.*)$")
    if not file then
        return tostring(message), nil, nil
    end

    return rest, file, tonumber(line)
end

local function failureText(record)
    local failure = record.failure
    local file, line = failure.file, failure.line
    local suffix = ""
    if file == nil then
        file, line = record.file, record.line
        suffix = file and " (case definition)" or ""
    end
    local where = file and line and ("%s:%d%s: "):format(file, line, suffix) or ""

    return where .. failure.message
end

local function indentContinuation(text, prefix)
    return text:gsub("\n", "\n" .. prefix)
end

local results = {}
-- One record per suite this process ran, so the report can say where the time
-- went at the granularity the shards are packed at. A suite is more than the sum
-- of its cases: loading it compiles a Nupp suite and runs a Lua one's top level,
-- and `beforeAll` can be the most expensive thing in the file. None of that
-- belongs to any single case, so measuring only cases loses it.
local suiteRecords = {}
local total, passed, failed, skipped, notExecutedCount = 0, 0, 0, 0, 0
local started = now()
local progressWidth = 0

-- Whether this process is the only one marking on its stream.
--
-- A worker is not: it was handed a descriptor its siblings are also writing to,
-- so the column its own marks would be at is not the column the stream is at.
-- Counting anyway is what made a sharded run break its lines at 573, 35 and 510
-- characters -- each worker faithfully wrapping at its own eightieth mark, thirty
-- six of them, into one stream.
--
-- A worker leaves wrapping to the run that owns the stream. Failure details
-- start a fresh line, even when another worker is still writing marks.
local ownsProgressStream = not sharedProgressStream

local function mark(symbol)
    local styled = symbol == "." and paint("32", symbol)
        or (symbol == "S" or symbol == "N") and paint("1;33", symbol)
        or paint("1;31", symbol)
    progressWrite(styled)
    if not ownsProgressStream then
        return
    end
    progressWidth = progressWidth + 1
    if progressWidth == 80 then
        progressWrite("\n")
        progressWidth = 0
    end
end

local function captured(record)
    local output = record.output
    if not output or (output.stdout == "" and output.stderr == "") then
        return ""
    end
    local lines = {"\n  Output from " .. record.suite .. " / " .. record.name .. ":\n"}
    if output.stdout ~= "" then
        lines[#lines + 1] = "    stdout:\n      " .. output.stdout:gsub("\n", "\n      "):gsub("      $", "")
    end
    if output.stderr ~= "" then
        lines[#lines + 1] = "    stderr:\n      " .. output.stderr:gsub("\n", "\n      "):gsub("      $", "")
    end
    if lines[#lines]:sub(-1) ~= "\n" then
        lines[#lines + 1] = "\n"
    end

    return table.concat(lines)
end

-- The saved descriptor bypasses case capture and the final report pipe. A
-- worker can finish a failing suite while its parent is still collecting a
-- slower sibling, so waiting for aggregation hides the useful diagnostic.
local function reportFailure(record)
    failureWrite(
        (
            "\n  %s / %s\n      %s\n%s"
        ):format(record.suite, record.name, indentContinuation(failureText(record), "      "), captured(record))
    )
    progressWidth = 0
end

local function showCaptured(record)
    local text = captured(record)
    if text == "" then
        return
    end
    local stream = asJson and io.stderr or io.stdout
    stream:write(text)
    stream:flush()
end

local HOOKS = {beforeAll = true, afterAll = true, beforeEach = true, afterEach = true,}

local function suiteParts(suiteInfo, suite)
    local hooks = {}
    local cases = {}
    for name, fn in pairs(suite) do
        if type(name) ~= "string" or name == "" then
            error(("test suite %s has a case whose name is not a non-empty string"):format(suiteInfo.name), 0)
        elseif name:find("[%c]") then
            error(("test suite %s has a case name containing a control character"):format(suiteInfo.name), 0)
        elseif SYNTHETIC_CASES[name] then
            error(("test suite %s uses reserved case name %s"):format(suiteInfo.name, name), 0)
        elseif type(fn) ~= "function" then
            error(("test suite %s entry %s is not a function"):format(suiteInfo.name, name), 0)
        elseif HOOKS[name] then
            hooks[name] = fn
        else
            cases[#cases + 1] = name
        end
    end
    table.sort(cases)

    return hooks, cases
end

local function call(fn)
    if fn == nil then
        return true
    end
    return audited(fn)
end

--- The shell that runs one worker: the command, in a process group of its own,
--- and the whole group ended once it is done, leaving its exit status in
--- `$nupp_status` for what follows.
---
--- A case that starts a process which outlives it -- a server left running, a
--- child that ignores its parent going away, one spinning in a native loop --
--- used to outlive the run as well. Holding the worker's standard output, it
--- kept this end's read of the report waiting forever; holding nothing, it
--- spun for days on a core nobody knew was taken. The worker makes itself the
--- group's leader (`NUPP_TEST_PROCESS_GROUP`), everything it starts is born
--- into that group, and whatever of it is still there when the worker has
--- exited is ended: asked first, because a nested worker's shell has a group of
--- its own to end in turn, and then made to.
---
--- The same happens when this shell is told to stop, and when the runner that
--- started it is gone -- killed on its own, as a timeout wrapper does, with
--- nothing left to read what the worker writes. A shell cannot put a background
--- command in a group of its own everywhere (`dash` declines `set -m` without a
--- terminal), which is why the worker does it itself.
---
--- Windows has no process groups to end, so there the worker runs as before.
---
--- The grace shrinks with depth. A worker's group holds the shells of any
--- workers it started in turn, each ending a group of its own when asked; were
--- the outer grace no longer than theirs, it could end a shell part way through
--- ending its group and leave that group behind. So each level is given a
--- second less than the one that started it.
local groupDepth = tonumber(os.getenv("NUPP_TEST_GROUP_DEPTH") or "") or 0

--- A worker is also ended once it has gone quiet for longer than any case has
--- reason to. A case that never finishes -- a loop whose budget the runtime
--- cannot enforce, a wait nothing will answer -- otherwise holds its lane, and
--- the run with it, for as long as nobody looks: one held the core's isolated
--- lane for six and a half hours. What is measured is the time since the
--- worker last wrote to its error log, where every case it starts is marked,
--- not how long it has run: a queue worker runs a whole lane and is busy the
--- entire time. `NUPP_TEST_STALL_SECONDS` sets it, and 0 turns it off. Only
--- the outermost workers are watched; what a nested worker writes reaches the
--- log of the one that started it.
local DEFAULT_STALL_SECONDS = 60 * 60

local WATCH_INTERVAL_SECONDS = 2
local STALLED_STATUS = 124
local stallSeconds = tonumber(os.getenv("NUPP_TEST_STALL_SECONDS") or "") or DEFAULT_STALL_SECONDS
if groupDepth > 0 then
    stallSeconds = 0
end

local function shellQuote(value)
    return "'" .. tostring(value):gsub("'", "'\\''") .. "'"
end

-- The watch's step for a worker that has gone quiet: it counts its own sleeps
-- since the log last grew, rather than reading a clock, which is all a shell
-- has everywhere. A stopped worker (SIGSTOP, as an overloaded machine pauses
-- a lane) is not quiet, only paused, so its sleeps are not counted. On ending
-- the worker it leaves a mark beside the log.
local function stallStep(limit, errors)
    if limit <= 0 or errors == nil then
        return ""
    end
    local log = shellQuote(errors)

    return (
        " nupp_size=$(wc -c < %s 2>/dev/null || echo 0);"
        .. " nupp_state=$(ps -o stat= -p $nupp_worker 2>/dev/null | tr -d ' ');"
        .. " case $nupp_state in T*) ;;"
        .. " *) if [ \"$nupp_size\" = \"$nupp_seen\" ]; then nupp_idle=$((nupp_idle + %d));"
        .. " else nupp_seen=$nupp_size; nupp_idle=0; fi ;; esac;"
        .. " if [ $nupp_idle -ge %d ]; then : > %s; nupp_reap $nupp_worker;"
        .. " kill -KILL $nupp_worker 2>/dev/null; exit 0; fi;"
    ):format(log, WATCH_INTERVAL_SECONDS, limit, shellQuote(errors .. ".stalled"))
end

-- Says why the worker ended when the watch was what ended it.
local function stalled(limit, errors)
    if limit <= 0 or errors == nil then
        return nil
    end
    local mark = shellQuote(errors .. ".stalled")

    return (
        "if [ -f %s ]; then rm -f %s;"
        .. " echo 'the worker wrote nothing for %d seconds and was ended (NUPP_TEST_STALL_SECONDS)' >&2;"
        .. " nupp_status=%d; fi"
    ):format(mark, mark, limit, STALLED_STATUS)
end

local function groupedWorker(worker, errors)
    if package.config:sub(1, 1) == "\\" then
        return worker .. "; nupp_status=$?"
    end
    local grace = math.max(1, 6 - groupDepth)
    local limit = math.max(0, math.floor(stallSeconds))

    return table.concat(
        {
            "nupp_reap() { kill -0 -$1 2>/dev/null || return 0; kill -TERM -$1 2>/dev/null; nupp_waited=0;"
            .. " while kill -0 -$1 2>/dev/null && [ $nupp_waited -lt "
            .. grace
            .. " ]; do sleep 1;"
            .. " nupp_waited=$((nupp_waited + 1)); done; kill -KILL -$1 2>/dev/null; }",
            ("NUPP_TEST_PROCESS_GROUP=1 NUPP_TEST_GROUP_DEPTH=%d %s & nupp_worker=$!"):format(groupDepth + 1, worker),
            "trap 'nupp_reap $nupp_worker; kill -KILL $nupp_worker 2>/dev/null; exit 143' HUP INT TERM",
            "( nupp_idle=0; nupp_seen=-1; while kill -0 $PPID 2>/dev/null && kill -0 $nupp_worker 2>/dev/null; do" .. (
                " sleep %d;"
            ):format(
                WATCH_INTERVAL_SECONDS
            ) .. stallStep(
                limit,
                errors
            )
            .. " done;"
            .. " kill -0 $PPID 2>/dev/null || { nupp_reap $nupp_worker; kill -KILL $nupp_worker 2>/dev/null; } )"
            .. " </dev/null >/dev/null 2>&1 & nupp_watch=$!",
            "wait $nupp_worker; nupp_status=$?",
            "kill $nupp_watch 2>/dev/null",
            "nupp_reap $nupp_worker",
            stalled(limit, errors),
        },
        "; "
    )
end

-- Windows workers report through inherited stderr. An isolated piece also
-- forwards stderr so the queue worker's watchdog can see its case markers.
-- Keep the child's own log and its separate report stream in both cases.
local function workerErrors(command, errors, forward)
    if forward or progressFd == nil or package.config:sub(1, 1) == "\\" then
        return ("{ { %s; } 2>&1 1>&3 | tee %s >&2; } 3>&1"):format(command, shellQuote(errors))
    end

    return ("{ %s; } 2>%s"):format(command, shellQuote(errors))
end

local fixtureRoot = buildRoot .. "/test-fixtures"
local fixtureSerial = 0
local FIXTURE_LEASE_SECONDS = 15 * 60
-- How long a consumer waits on a producer that is still running. Not a budget
-- for the producer, which is as slow as its work is: only a bound on trusting a
-- process id that may since have been handed to something else.
local FIXTURE_LIVE_PRODUCER_SECONDS = 3 * 60 * 60
local fixtureDigest = require("nupp.compiler.project.fingerprint").contentDigest(true)

local function readJson(path)
    local file = io.open(path, "rb")
    if not file then
        return nil, "missing"
    end
    local text = file:read("*a") or ""
    file:close()
    local ok, value = pcall(testJson.decode, text)

    return ok and value or nil, ok and "valid" or "invalid"
end

local function fixtureManifest(root)
    local files = require("io.internal.files")
    local manifest = {}

    local function walk(directory, prefix)
        for name, kind in files.list(directory) or function()
        end do
            local relative = prefix == "" and name or prefix .. "/" .. name
            local path = directory .. "/" .. name
            if relative ~= ".nupp-fixture.json" then
                if kind == "directory" then
                    manifest[#manifest + 1] = {path = relative, kind = "directory"}
                    local ok, problem = walk(path, relative)
                    if not ok then
                        return nil, problem
                    end
                elseif kind == "file" then
                    local file, problem = io.open(path, "rb")
                    if not file then
                        return nil, tostring(problem)
                    end
                    local content = file:read("*a")
                    file:close()
                    if content == nil then
                        return nil, "cannot read fixture artifact " .. path
                    end
                    manifest[#manifest + 1] = {path = relative, kind = "file", digest = fixtureDigest(content)}
                else
                    return nil, "fixture artifacts must be regular files or directories: " .. path
                end
            end
        end

        return true
    end

    local ok, problem = walk(root, "")
    if not ok then
        return nil, problem
    end
    table.sort(manifest, function(a, b)
        return a.path < b.path
    end)

    return manifest
end

local function fixtureMetadata(path, published, key)
    local value, state = readJson(path)
    if state == "missing" then
        return nil, "missing"
    elseif state ~= "valid"
        or type(value) ~= "table"
        or value.version ~= 1
        or value.key ~= key
        or type(value.files) ~= "table"
    then
        return nil, "invalid"
    end
    local storedCount = 0
    for index in pairs(value.files) do
        if type(index) ~= "number" or index < 1 or index ~= math.floor(index) then
            return nil, "invalid"
        end
        storedCount = storedCount + 1
    end
    local actual = fixtureManifest(published)
    if actual == nil or #actual ~= storedCount then
        return nil, "invalid"
    end
    for index = 1, storedCount do
        local expected = value.files[index]
        local found = actual[index]
        if type(expected) ~= "table"
            or type(expected.path) ~= "string"
            or (expected.kind ~= "file" and expected.kind ~= "directory")
            or expected.path ~= found.path
            or expected.kind ~= found.kind
            or expected.digest ~= found.digest
        then
            return nil, "invalid"
        end
    end

    return value, "valid"
end

--- When a lock was taken and by which process, as its holder stamped it.
---
--- A lock from before holders were named carries only the time, and one being
--- written may carry neither yet; both answer what they have.
local function lockStamp(path)
    local file = io.open(path, "rb")
    if not file then
        return nil
    end
    local line = file:read("*l") or ""
    file:close()
    local created, holder = line:match("^(%d+)%s*(%d*)")

    return {created = tonumber(created), holder = tonumber(holder)}
end

--- Whether a lock's holder is known to have exited. Unknown is not dead: a lock
--- with no holder, or a runtime that cannot ask, is judged by age instead.
local function holderExited(stamp)
    return stamp ~= nil and stamp.holder ~= nil and processAlive ~= nil and not processAlive(stamp.holder)
end

local function writeText(path, text)
    local file, problem = io.open(path, "wb")
    if not file then
        error(("cannot write %s: %s"):format(path, tostring(problem)), 0)
    end
    file:write(text)
    file:close()
end

--- Finds or produces one immutable content-addressed fixture.
---
--- The lock is an exclusive-create file rather than a directory existence
--- check. Directory creation is intentionally idempotent on every supported
--- provider and therefore cannot say which worker won.
local function resolveFixture(key, produce)
    if type(key) ~= "string" or key == "" or not key:match("^[A-Za-z0-9._-]+$") then
        error("fixture keys must contain only letters, digits, dot, underscore, and hyphen", 2)
    elseif type(produce) ~= "function" then
        error("fixture producer must be a function", 2)
    elseif not exclusiveCreate then
        error("content-addressed fixtures require exclusive file creation on this runtime", 2)
    end

    local files = require("io.internal.files")
    local made, makeProblem = files.mkdir(fixtureRoot)
    if not made then
        error("cannot create fixture store: " .. tostring(makeProblem), 2)
    end
    local slot = "fixture-" .. fixtureDigest("nupp-test-fixture\0" .. key)
    local published = fixtureRoot .. "/" .. slot
    local metadata = published .. "/.nupp-fixture.json"
    local failure = fixtureRoot .. "/" .. slot .. ".failed.json"
    local lock = fixtureRoot .. "/" .. slot .. ".lock"

    local cached = fixtureMetadata(metadata, published, key)
    if cached ~= nil then
        return published, cached.value, true
    end
    local failedFixture = readJson(failure)
    if failedFixture ~= nil then
        error("fixture " .. key .. " failed: " .. tostring(failedFixture.message), 2)
    end

    if exclusiveCreate(lock) then
        fixtureSerial = fixtureSerial + 1
        -- Recheck after taking the lock: another producer may have published
        -- between the optimistic read and this exclusive create. If a published
        -- directory has missing or corrupt metadata, quarantine it atomically
        -- before rebuilding. Cache corruption costs one cold production and
        -- never asks the caller to repair the store by hand.
        cached = fixtureMetadata(metadata, published, key)
        if cached ~= nil then
            os.remove(lock)
            return published, cached.value, true
        elseif files.exists(published) then
            local quarantine = fixtureRoot .. "/." .. slot .. ".corrupt-" .. shardSalt .. "-" .. fixtureSerial
            os.remove(quarantine, true)
            local quarantined, quarantineProblem = os.rename(published, quarantine)
            if not quarantined then
                os.remove(lock)
                error("cannot quarantine corrupt fixture " .. key .. ": " .. tostring(quarantineProblem), 2)
            end
            local removed, removeProblem = os.remove(quarantine, true)
            if not removed then
                os.remove(lock)
                error("cannot remove corrupt fixture " .. key .. ": " .. tostring(removeProblem), 2)
            end
        end
        local temporary = fixtureRoot .. "/." .. slot .. ".tmp-" .. shardSalt .. "-" .. fixtureSerial
        os.remove(temporary, true)
        local prepared, prepareProblem = files.mkdir(temporary)
        if not prepared then
            os.remove(lock)
            error("cannot prepare fixture " .. key .. ": " .. tostring(prepareProblem), 2)
        end
        local ok, value = pcall(produce, temporary)
        if ok then
            local files, manifestProblem = fixtureManifest(temporary)
            local encoded, document = false, nil
            if files == nil then
                ok, value = false, "fixture artifacts cannot be recorded: " .. tostring(manifestProblem)
            else
                encoded, document = pcall(testJson.encode, {version = 1, key = key, value = value, files = files})
                if not encoded then
                    ok, value = false, "fixture value is not JSON-compatible: " .. tostring(document)
                else
                    local wrote, writeProblem = pcall(writeText, temporary .. "/.nupp-fixture.json", document .. "\n")
                    if not wrote then
                        ok, value = false, writeProblem
                    end
                end
            end
        end
        if ok then
            local moved, moveProblem = os.rename(temporary, published)
            os.remove(lock)
            if not moved then
                os.remove(temporary, true)
                error("cannot publish fixture " .. key .. ": " .. tostring(moveProblem), 2)
            end

            return published, value, false
        end

        os.remove(temporary, true)
        local failureWritten, failureProblem = pcall(
            writeText,
            failure,
            testJson.encode({
                message = tostring(value)
            }) .. "\n"
        )
        os.remove(lock)
        if not failureWritten then
            error("fixture " .. key .. " failed and its result could not be published: " .. tostring(failureProblem), 2)
        end
        error("fixture " .. key .. " failed: " .. tostring(value), 2)
    end

    -- A producer can take far longer than the ten minutes a suite is budgeted:
    -- one compiling wasmtime from source on a cold machine took more than
    -- fifteen. So the wait follows the producer rather than the clock. While the
    -- process the lock names is running this keeps waiting, up to a ceiling that
    -- only guards against its id having been reused; once that process is gone
    -- without publishing, it died holding the lock, and this reclaims it and
    -- produces the fixture itself. The ten minutes remain for a lock whose
    -- holder cannot be asked about.
    local began = os.time()
    local deadline = began + 10 * 60
    local ceiling = began + FIXTURE_LIVE_PRODUCER_SECONDS
    local stamp
    while true do
        cached = fixtureMetadata(metadata, published, key)
        if cached ~= nil then
            return published, cached.value, true
        end
        failedFixture = readJson(failure)
        if failedFixture ~= nil then
            error("fixture " .. key .. " failed: " .. tostring(failedFixture.message), 2)
        end
        stamp = lockStamp(lock)
        if stamp == nil then
            -- Released between the reads above and this one: whatever the
            -- producer left is there now, or it left nothing and the lock is free.
            cached = fixtureMetadata(metadata, published, key)
            if cached ~= nil then
                return published, cached.value, true
            elseif readJson(failure) == nil then
                return resolveFixture(key, produce)
            end
        elseif holderExited(stamp) then
            fixtureSerial = fixtureSerial + 1
            local claimed = lock .. ".dead-" .. shardSalt .. "-" .. fixtureSerial
            if os.rename(lock, claimed) then
                os.remove(claimed)
            end
            return resolveFixture(key, produce)
        end
        local now = os.time()
        local live = stamp ~= nil and stamp.holder ~= nil and processAlive ~= nil
        if now >= ceiling or (now >= deadline and not live) then
            break
        end
        if pauseBriefly then
            pauseBriefly()
        end
    end
    local holder = stamp and stamp.holder
    local waited = os.time() - began
    if holder ~= nil then
        error(
            (
                "timed out after %ds waiting for fixture %s; pid %d still holds %s and is still running"
            ):format(waited, key, holder, lock),
            2
        )
    end
    error(
        (
            "timed out after %ds waiting for fixture %s; %s does not name its producer, and a run started once it is %d minutes old reclaims it"
        ):format(waited, key, lock, math.floor(FIXTURE_LEASE_SECONDS / 60)),
        2
    )
end

-- A failed producer fans its result out to every consumer in one run. A new
-- top-level run gets one new attempt; immutable successful fixtures remain. A
-- killed producer can leave its exclusive-create lock behind. A new top-level
-- run atomically reaps a lock whose holder has exited, and one older than
-- fifteen minutes that names no holder it can ask about, while leaving a live
-- producer alone however long it has been working.
if not queueDir and #shard == 0 then
    pcall(function()
        local files = require("io.internal.files")
        for name in files.list(fixtureRoot) or function()
        end do
            if name:match("%.failed%.json$") then
                os.remove(fixtureRoot .. "/" .. name)
            elseif name:match("%.lock$") then
                local path = fixtureRoot .. "/" .. name
                local stamp = lockStamp(path)
                local created = stamp and stamp.created
                local cutoff = os.time() - FIXTURE_LEASE_SECONDS
                local modified = not created and select(3, files.stat(path)) or nil
                local known = stamp ~= nil and stamp.holder ~= nil and processAlive ~= nil
                local stale = holderExited(stamp)
                    or not known and created and created <= cutoff
                    or not known and modified ~= nil and tonumber(modified) / 1000 <= cutoff
                if stale then
                    fixtureSerial = fixtureSerial + 1
                    local claimed = path .. ".stale-" .. shardSalt .. "-" .. fixtureSerial
                    if os.rename(path, claimed) then
                        os.remove(claimed)
                    end
                end
            end
        end
    end)
end

-- afterEach gets a chance to clean up after a failed setup or test. If both
-- phases fail, keep the original failure as the headline and retain the
-- cleanup failure as the useful second half of the report.
local function runCase(hooks, fn)
    local ok, problem = call(hooks.beforeEach)
    if ok then
        ok, problem = call(fn)
    end
    local afterOk, afterProblem = call(hooks.afterEach)
    if not afterOk then
        if not ok then
            error(tostring(problem) .. "\n  afterEach failed: " .. tostring(afterProblem), 0)
        end
        error("afterEach failed: " .. tostring(afterProblem), 0)
    end
    if not ok then
        error(problem, 0)
    end
end

local function recordResult(suite, name, defined, ok, err, stdout, stderr, elapsed, context)
    total = total + 1
    local file, line = definedAt(defined)
    local record = {
        id = suite .. "/" .. name,
        suite = suite,
        name = name,
        file = file,
        line = line,
        durationMs = elapsed,
        status = ok and "passed" or "failed",
        scope = byName[suite] and byName[suite].scope,
    }
    if context ~= nil then
        local metrics = {}
        for _, metric in pairs(context.metrics or {}) do
            metrics[#metrics + 1] = metric
        end
        table.sort(metrics, function(a, b)
            return a.name .. "\0" .. (a.unit or "") < b.name .. "\0" .. (b.unit or "")
        end)
        record.capabilities = #(context.capabilities or {}) > 0 and context.capabilities or nil
        record.fixtures = #(context.fixtures or {}) > 0 and context.fixtures or nil
        record.metrics = #metrics > 0 and metrics or nil
        if ok and #(context.facts or {}) > 0 then
            record.facts = context.facts
        end
        local encodes, encodeProblem = pcall(testJson.encode, record)
        if not encodes then
            ok = false
            local metadataProblem = errorPosition(encodeProblem)
            err = "test result metadata is not JSON-compatible: " .. metadataProblem
            record.status = "failed"
            record.capabilities = nil
            record.fixtures = nil
            record.facts = nil
            record.metrics = nil
        end
    end
    if ok then
        passed = passed + 1
        if not queueDir then
            mark(".")
        end
    elseif test.suite.isskip(err) then
        skipped = skipped + 1
        record.status = "skipped"
        record.skip = {reason = tostring(test.suite.skipreason(err) or "skipped")}
        if not queueDir then
            mark("S")
        end
    elseif test.suite.isnotexecuted(err) then
        notExecutedCount = notExecutedCount + 1
        record.status = "not-executed"
        record.notExecuted = {reason = tostring(test.suite.notexecutedreason(err) or "not executed")}
        if not queueDir then
            mark("N")
        end
    else
        failed = failed + 1
        local message, errFile, errLine = errorPosition(err)
        record.failure = {message = message, file = errFile, line = errLine}
        record.output = {stdout = stdout, stderr = stderr}
        if traceCases then
            io.stderr:write("__failure__:", indentContinuation(failureText(record), "    "), "\n")
        end
        if not queueDir then
            mark("E")
        end
    end
    if verbose then
        record.output = record.output or {stdout = stdout, stderr = stderr}
        showCaptured(record)
    end
    results[#results + 1] = record
end

-- Splitting the run across isolated lanes.
--
-- A hundred suites in one process took over four minutes while a whole build took
-- twelve seconds, so the wait was the suite rather than the compiler. Suites already
-- expect nothing of each other, so the split is only a matter of handing each lane a
-- list of names and adding up what comes back.
--
-- A single named suite stays serial by default. A lane or an explicit worker
-- count can split it when case timings are available. Coverage runs in one
-- process because every shard would write the same `NUPP_COVERAGE_FILE`.

--- How many workers to make by default: one per processor.
---
--- It was two per processor, from a measurement on eight cores -- 71s at one per
--- core, 63s at two. That machine no longer stands for this one. On eighteen
--- cores, thirty-six workers means the longest test is competing with thirty-five
--- siblings for the machine it needs, and a run's slowest single test grew with
--- the worker count rather than staying put.
---
--- Trying to re-measure the crossover here did not settle it: fifteen consecutive
--- full runs drifted from 70s to 120s at settings that should not have differed,
--- so run order swamped the effect. One per core is the setting that does not
--- oversubscribe, and `--jobs=N` is there for a machine that wants otherwise.
local function defaultJobs()
    local handle = runnerShell.popen("getconf _NPROCESSORS_ONLN 2>/dev/null")
    local text = handle and handle:read("*l") or nil
    if handle then
        handle:close()
    end
    local found = tonumber(text or "")

    return found and found >= 1 and math.floor(found) or 4
end

--- What the last run measured, so this one can start the slow work first.
---
--- Suites are nothing like equal and nothing about a suite says in advance how long it
--- takes: `fmttest` is 282 lines and fifty seconds, `bootstraptest` is 83 lines and
--- sixteen. Source size is no guide, so the only honest estimate is what happened last
--- time. A first run with no record is evenly guessed and slow; every one after it is
--- packed from measurement.
local timingsPath = buildRoot .. "/.nupp-test-times.json"

--- Where each shard's content-keyed store goes.
---
--- Under the build directory, so `nupp clean` removes it with everything else, and
--- keyed by nothing: the stores inside stamp and key their own entries, so a stale one
--- is a miss rather than a wrong answer.
local shardCacheRoot = buildRoot .. "/.nupp-test-cache"

-- On the core, a module the compiler bundle does not carry is compiled from its
-- source by every process that requires it, which for the compiler's own Cranelift
-- lowering is over a minute a process. Those chunks are kept beside the record of
-- what each check read (nupp.compiler.vm.corechunk, keptModule), here in one
-- directory every shard shares rather than the checkout's build/cache/modules.
-- Named once, by the first runner; the processes it starts inherit it.
-- NUPP_TEST_MODULE_CACHE=0 keeps nothing.
do
    local handed = rawget(_G, "__NUPP_TEST_HOST_CALLS")
    if engine == "core"
        and type(handed) == "table"
        and handed.setenv
        and os.getenv("NUPP_CORE_MODULE_CACHE") == nil
    then
        if os.getenv("NUPP_TEST_MODULE_CACHE") == "0" then
            handed.setenv("NUPP_COMPILE_CACHE", "0", 1)
        else
            local directory = require("nupp.compiler.fs").absolute(shardCacheRoot .. "/modules")
            if runnerShell.execute("mkdir -p '" .. directory .. "'") == 0 then
                handed.setenv("NUPP_CORE_MODULE_CACHE", directory, 1)
            end
        end
    end
end

-- Reports are process-private files. Suite output is never a framing protocol.
local workerReports = {root = nil, next = 0}

local function workerArtifacts()
    if not workerReports.root then
        assert(
            runnerShell.execute("mkdir -p " .. shellQuote(shardCacheRoot)) == 0,
            "cannot create the worker report root"
        )
        local ticket = assert(os.tmpname():match("[^/\\]+$"))
        local directory = shardCacheRoot .. "/reports-" .. ticket
        assert(runnerShell.execute("mkdir " .. shellQuote(directory)) == 0, "cannot reserve worker reports")
        workerReports.root = directory
    end
    workerReports.next = workerReports.next + 1
    local prefix = workerReports.root .. "/worker-" .. workerReports.next

    return {report = prefix .. ".json", stdout = prefix .. ".out", stderr = prefix .. ".err"}
end

local function writeWorkerArtifact(path, text)
    local file = assert(io.open(path, "wb"))
    assert(file:write(text))
    assert(file:close())
end

local function readWorkerArtifact(path)
    local file, problem = io.open(path, "rb")
    if not file then
        return nil, problem
    end
    local text, readProblem = file:read("*a")
    local closed, closeProblem = file:close()
    if text == nil or not closed then
        return nil, readProblem or closeProblem
    end

    return text
end

local function validWorkerReport(report, document)
    local function count(value)
        return type(value) == "number" and value >= 0 and value < math.huge and value % 1 == 0
    end

    local function array(value)
        if type(value) ~= "table" then
            return false
        end
        if document then
            local ok, isArray = pcall(testJson.isArray, value)
            if not ok or not isArray then
                return false
            end
        end
        local size, keys = #value, 0
        for key in pairs(value) do
            if not count(key) or key < 1 or key > size then
                return false
            end
            keys = keys + 1
        end

        return keys == size
    end

    if type(report) ~= "table"
        or (document and report.schemaVersion ~= REPORT_SCHEMA_VERSION)
        or type(report.ok) ~= "boolean"
        or not array(report.tests)
        or not array(report.suites)
        or type(report.durationMs) ~= "number"
        or report.durationMs < 0
        or report.durationMs >= math.huge
        or report.durationMs ~= report.durationMs
    then
        return false, "invalid worker report header"
    end
    local counts = {passed = 0, failed = 0, skipped = 0, ["not-executed"] = 0}
    for _, record in ipairs(report.tests) do
        if type(record) ~= "table"
            or type(record.id) ~= "string"
            or type(record.suite) ~= "string"
            or type(record.name) ~= "string"
            or counts[record.status] == nil
            or type(record.durationMs) ~= "number"
            or record.durationMs < 0
            or record.durationMs >= math.huge
            or record.durationMs ~= record.durationMs
            or (
                record.status == "failed"
                and (type(record.failure) ~= "table" or type(record.failure.message) ~= "string")
            )
        then
            return false, "invalid worker test row"
        end
        -- These optional measurements are consumed by the parent after merge.
        -- Match the public metric API before concatenating or adding fields.
        if record.metrics ~= nil then
            if not array(record.metrics) then
                return false, "invalid worker metrics array"
            end
            for _, metric in ipairs(record.metrics) do
                if type(metric) ~= "table"
                    or type(metric.name) ~= "string"
                    or metric.name == ""
                    or type(metric.value) ~= "number"
                    or metric.value ~= metric.value
                    or metric.value == math.huge
                    or metric.value == -math.huge
                    or (metric.unit ~= nil and type(metric.unit) ~= "string")
                then
                    return false, "invalid worker metric"
                end
            end
        end
        counts[record.status] = counts[record.status] + 1
    end
    if not count(report.total) or report.total ~= #report.tests or report.ok ~= (counts.failed == 0) then
        return false, "invalid worker total"
    end
    for _, key in ipairs({"passed", "failed", "skipped", "notExecuted"}) do
        local status = key == "notExecuted" and "not-executed" or key
        if not count(report[key]) or report[key] ~= counts[status] then
            return false, "invalid worker counter " .. key
        end
    end
    -- Failed beforeAll/afterAll hooks are result rows, not declared cases.
    -- A sliced suite may also run no cases. suite.tests is not report.total.
    for _, suite in ipairs(report.suites) do
        if type(suite) ~= "table" or type(suite.suite) ~= "string" then
            return false, "invalid worker suite row"
        end
    end
    if report.claimed ~= nil then
        if not array(report.claimed) then
            return false, "invalid worker claims"
        end
        for _, name in ipairs(report.claimed) do
            if type(name) ~= "string" then
                return false, "invalid worker claim"
            end
        end
    end

    return true
end

local function readWorkerReport(path, status)
    if status == nil then
        return nil, "missing worker exit status"
    elseif status ~= 0 and status ~= 1 then
        return nil, status > 128 and ("worker killed by signal %d (exit %d)"):format(status - 128, status)
            or ("worker exit %d"):format(status)
    end
    local text, problem = readWorkerArtifact(path)
    if text == nil then
        return nil, "cannot read report: " .. tostring(problem)
    end
    local decoded, report = pcall(testJson.decode, text)
    if not decoded then
        return nil, "JSON decode: " .. tostring(report)
    end
    local valid, why = validWorkerReport(report, true)
    if not valid then
        return nil, why
    end
    -- The shell's terminal marker survives hosts whose pipe close loses status.
    if status ~= (report.ok and 0 or 1) then
        return nil, "report and worker exit disagree: " .. tostring(status)
    end

    return report
end

local recordedOnce = nil

local function recorded()
    if recordedOnce then
        return recordedOnce
    end
    recordedOnce = {suites = {}, cases = {}}
    local file = io.open(timingsPath, "rb")
    if not file then
        return recordedOnce
    end
    local text = file:read("*a")
    file:close()
    local ok, decoded = pcall(function()
        return testJson.decode(text)
    end)

    -- Only durations are kept. The planner adds these up, and one entry that
    -- decoded as something else stopped every run with an arithmetic error --
    -- and, since that run never rewrote the file, every run after it too.
    local function durations(from)
        local kept = {}
        for name, ms in pairs(type(from) == "table" and from or {}) do
            if type(name) == "string" and type(ms) == "number" then
                kept[name] = ms
            end
        end

        return kept
    end

    if ok and type(decoded) == "table" then
        recordedOnce.suites = durations(decoded.suites)
        for suite, cases in pairs(type(decoded.cases) == "table" and decoded.cases or {}) do
            if type(suite) == "string" and type(cases) == "table" then
                recordedOnce.cases[suite] = durations(cases)
            end
        end
    end

    return recordedOnce
end

local function recordedTimings()
    return recorded().suites
end

--- What each case in a suite last cost, which is what a slice is packed from.
local function recordedCaseTimings(suite)
    local per = recorded().cases[suite]

    return type(per) == "table" and per or {}
end

local loadedDeal

--- The shared deal by recorded time (`tests/deal.lua`), read beside the runner
--- or from what the compiler carries, as the result cache is.
local function dealModule()
    if not loadedDeal then
        local source = require("nupp.compiler.fs").readFile(dir .. "/deal.lua")
            or require("nupp.compiler.bundled").source("/nupp/test/deal.lua")
        loadedDeal = assert(loadstring(assert(source, "nupp: the test runner carries no deal"), "@nupp:test-deal"))()
    end

    return loadedDeal
end

--- Which slice each case of a suite belongs to.
---
--- Position was the rule -- case `n` went to slice `n % count` -- and position
--- says nothing about cost. `lsptest` ran cases from a tenth of a second to two
--- minutes, so every slice of it was a coin toss and the run's floor was
--- whichever one drew the worst. Longest-first into the emptiest slice is the
--- same deal the shards themselves use (`tests/deal.lua`), one level further
--- down.
---
--- Both ends compute this from the same file: the parent, to know what a slice
--- will actually cost before it packs one, and the child, to know which cases
--- are its own. The file is rewritten once, after every child has finished, so
--- the two cannot disagree within a run.
---
--- An unmeasured case is guessed at the average of the measured ones, the same
--- way an unmeasured suite is, so a case added since the last run is not packed
--- as though it were free.
local function sliceAssignment(cases, costs, count)
    local known, counted = 0, 0
    for _, ms in pairs(costs) do
        known = known + (tonumber(ms) or 0)
        counted = counted + 1
    end
    local average = counted > 0 and known / counted or 1
    local items = {}
    for _, name in ipairs(cases) do
        items[#items + 1] = {name = name, cost = tonumber(costs[name]) or average}
    end
    -- Slices count from 0, the deal's bins from 1.
    local bins, loads = dealModule().deal(items, count)
    local filled, where = {}, {}
    for index = 0, count - 1 do
        filled[index] = loads[index + 1]
    end
    for name, bin in pairs(bins) do
        where[name] = bin - 1
    end

    return where, filled
end

--- What a suite costs a shard, from suite records rather than case records.
---
--- Cases alone under-report: loading is where a Nupp suite is compiled and a Lua
--- one runs its top level, and a `beforeAll` that builds a project belongs to no
--- case at all. Packing from case time alone therefore packs from a number that
--- can be a fraction of what the shard actually waits for.
---
--- Slices are added back up, except for loading, which is taken at its maximum
--- rather than summed. Each slice really does pay the load again, but recording
--- that would raise the suite's estimated cost, which asks for more slices, which
--- raises it again -- a run that slices further every time it is repeated. The
--- maximum is what one whole suite costs, which is the question packing asks.
local function rememberTimings(records, cases)
    local per = {}
    for _, record in ipairs(records) do
        local suite = tostring(record.suite)
        local entry = per[suite] or {work = 0, load = 0}
        per[suite] = entry
        entry.work = entry.work + (tonumber(record.casesMs) or 0) + (tonumber(record.hooksMs) or 0)
        entry.load = math.max(entry.load, tonumber(record.loadMs) or 0)
    end
    for suite, entry in pairs(per) do
        per[suite] = entry.work + entry.load
    end
    -- Every case, not only the expensive ones. What a slice is packed from is the
    -- shape of the whole suite, and a suite of two hundred cheap cases and one
    -- heavy one packs differently from a suite of one heavy case, which is a
    -- difference a list of only the heavy ones cannot express.
    local byCase = {}
    for _, record in ipairs(cases or {}) do
        local suite = tostring(record.suite)
        local into = byCase[suite] or {}
        byCase[suite] = into
        into[tostring(record.name)] = tonumber(record.durationMs) or 0
    end
    -- Merged over what was already recorded rather than written in place of it.
    -- A run that covered part of the selection -- one lane, one group, one named
    -- suite -- knows nothing about the rest, and replacing the file with only
    -- what it measured left the next run packing the other half blind. Entries
    -- for suites that no longer exist are dropped, so the file tracks the tree
    -- instead of accumulating every suite there has ever been.
    local previous = recorded()
    local suiteTimings, caseTimings = {}, {}
    for suite, ms in pairs(previous.suites or {}) do
        if byName[suite] then
            suiteTimings[suite] = ms
        end
    end
    for suite, cases in pairs(previous.cases or {}) do
        if byName[suite] then
            caseTimings[suite] = cases
        end
    end
    for suite, ms in pairs(per) do
        if chosenCaseCount == 0 or wholeSuites[suite] then
            suiteTimings[suite] = ms
        end
    end
    for suite, cases in pairs(byCase) do
        if chosenCaseCount == 0 or wholeSuites[suite] then
            caseTimings[suite] = cases
        else
            local merged = caseTimings[suite] or {}
            caseTimings[suite] = merged
            for name, ms in pairs(cases) do
                merged[name] = ms
            end
        end
    end

    local json = testJson
    local encoded, text = pcall(json.encode, {suites = suiteTimings, cases = caseTimings})
    if not encoded then
        return
    end
    local file = io.open(timingsPath, "wb")
    if not file then
        runnerShell.execute("mkdir -p " .. string.format("%q", buildRoot))
        file = io.open(timingsPath, "wb")
    end
    if file then
        file:write(text .. "\n")
        file:close()
    end
end

--- Orders the suites longest-first, slicing the ones too heavy to be left whole.
---
--- The order is all the plan is. Which worker runs which piece is decided while the
--- run is happening, by whoever is free -- see `takeWork`, which is where the reason
--- lives. Longest-first is what makes that come out well: the pieces that could still
--- unbalance the run are handed out while there is other work to hide behind them.
---
--- A suite costing more than a fair share is asked to run in slices, because one suite
--- longer than the share is on its own the floor however many workers there are: with
--- `selfFormatStable` whole, the best possible run was fifty seconds at any count.
local function planWork(list, shards, timings)
    local known, counted = 0, 0
    for _, ms in pairs(timings) do
        known = known + ms
        counted = counted + 1
    end
    -- An unmeasured suite is guessed at the average rather than zero, so a new one is
    -- not packed last behind everything.
    local average = counted > 0 and known / counted or 1

    local planned = 0
    local costs = {}
    for _, suite in ipairs(list) do
        local cost = tonumber(timings[suite.name]) or average
        costs[#costs + 1] = {name = suite.name, cost = cost}
        planned = planned + cost
    end

    local share = planned / shards
    local work = {}
    for _, item in ipairs(costs) do
        -- What the suite's cases last cost, which is what says whether slicing it
        -- would help and what each slice would come to. A suite whose weight is one
        -- case is not made lighter by being cut in four: three slices come back
        -- empty and the fourth is the floor it always was, so the pieces are capped
        -- at the number of cases there are to spread.
        local caseCosts = recordedCaseTimings(item.name)
        local names = {}
        for name in pairs(caseCosts) do
            names[#names + 1] = name
        end
        table.sort(names)
        -- Half a share rather than a whole one.
        --
        -- Slicing at the share leaves pieces exactly the size of a bin, and
        -- longest-first then puts one of them in a bin and adds whatever is left
        -- over on top: the run's floor was a shard holding a full-share slice plus
        -- four more suites. Halving the target gives the packer pieces it can fit
        -- around each other, and a slice costs only loading its suite again, which
        -- is milliseconds for all but a handful.
        local target = share / 2
        local pieces = 1
        if target > 0 and item.cost > target then
            pieces = math.ceil(item.cost / target)
            if #names > 0 then
                pieces = math.min(pieces, #names)
            end
        end
        local info = byName[item.name]
        local packageName = info and (info.path:match("^(.*)/") or ".")
        local policy = repositoryPolicy and repositoryPolicy.packages and repositoryPolicy.packages[packageName]
        -- A reusable package runs whole suites; slices are incomplete results.
        if policy and policy.cache then
            pieces = 1
        end
        if pieces > 1 then
            -- Evenly, when there is nothing measured to pack from. Otherwise from the
            -- assignment the child will make, so the plan costs a slice at what that
            -- slice is going to be rather than at the suite's average.
            local sliced, overhead = nil, 0
            if #names > 0 then
                local spread = 0
                for _, ms in pairs(caseCosts) do
                    spread = spread + (tonumber(ms) or 0)
                end
                -- Whatever the suite cost beyond its cases is loading it, and every
                -- slice loads it again. Counted once per slice rather than divided
                -- between them, which is what actually happens.
                overhead = math.max(0, item.cost - spread)
                local _, filled = sliceAssignment(names, caseCosts, pieces)
                sliced = filled
            end
            for index = 0, pieces - 1 do
                work[
                    #work + 1
                ] = {
                    cost = sliced and (sliced[index] + overhead) or item.cost / pieces,
                    spec = ("%s#%d/%d"):format(item.name, index, pieces)
                }
            end
        else
            work[#work + 1] = {cost = item.cost, spec = item.name}
        end
    end
    table.sort(work, function(a, b)
        if a.cost ~= b.cost then
            return a.cost > b.cost
        end

        return a.spec < b.spec
    end)

    local order, heaviest = {}, 0
    for _, item in ipairs(work) do
        order[#order + 1] = item.spec
        if item.cost > heaviest then
            heaviest = item.cost
        end
    end

    -- What this plan says the phase cannot finish under, so the report can say
    -- whether a slow run was packed badly or was simply that much work. A lane
    -- takes the next piece when it is free, so the floor is the larger of the
    -- fair share and the single heaviest piece: one piece longer than the share
    -- is the whole phase's floor however many lanes there are.

    return order, {
        planned = planned,
        lanes = shards,
        heaviest = heaviest,
        floor = math.max(shards > 0 and planned / shards or planned, heaviest),
    }
end

-- A Nupp worker owns a Lua state, not the process around that state. Suites that
-- touch process-wide facilities therefore keep the isolated lane. Looking at the
-- source as well as a short hard list makes the safe choice the default when a
-- new suite reaches one. Shell calls instead choose reusable process workers:
-- several suites share each worker, and a failed case does not end its queue.
local PROCESS_ISOLATED = {
    -- Debug type witnesses and schema extensions need a fresh runtime context.
    contractprojecttest = true,
    -- It sets the variable that lets the bridge publish code.
    firstcalltest = true,
    evalfilesystemtest = true,
    evalcatalogtest = true,
    evaldebuggingtest = true,
    evalsemanticstest = true,
    evalstest = true,
    templatemanifesttest = true,
    templatetreetest = true,
    templatesandboxtest = true,
    templatepathtest = true,
    templateresourcetest = true,
    templateremotetest = true,
    templatetest = true,
    templatelibtest = true,
    templatebrowsertest = true,
    templatesimdtest = true,
    templatelovetest = true,
    templategametest = true,

    bundlefactorytest = true,
    bundlecomponenttest = true,
    bundlebootstraptest = true,
    bundleprovidertest = true,
    bundlepayloadtest = true,
    bundleworkertest = true,
    bundleschedulertest = true,
    bundlefailuretest = true,
    bundlescopetest = true,
    bundleregiontest = true,
    bundlebuffertest = true,
    bundleforktest = true,
    bundlelifetimetest = true,
    bundlechanneltest = true,
    bundlededicatedtest = true,

    deriveinternalprovidertest = true,
    deriveexportprovidertest = true,
    derivepublicprovidertest = true,
    deriveexternalprovidertest = true,

    -- SDL3 stays mapped in the process once a suite opens it, and the bindings
    -- suite asserts a headless program maps none.
    sdlbindingstest = true,
    sdlgamepadtest = true,
    sdlpumptest = true,
    sdlruntimetest = true,

    derivediagnostictest = true,
    deriveidentitytest = true,
    derivelimittest = true,
    deriveemissiontest = true,

    derivemanifesttest = true,
    derivetecstest = true,

    -- These exercise worker hosting or runner descriptor behavior even when the
    -- operation is built as a source fixture rather than called by the Lua test.
    bundletest = true,
    -- The background compiler starts a worker with the code admitted by
    -- this process. Earlier suites can push that request past the limit.
    pegraphstagetest = true,
    -- Its worker job's request carries the same admitted code.
    partitionworkloadtest = true,
    -- Host replacement fixtures can leave coroutine.host without its
    -- polling provider when a later suite loads it for the first time.
    hostfacadestest = true,
    -- The eviction test measures the process-wide intern table.
    pathtest = true,
    publicclitest = true,
    -- Their compiler fixtures reach build commands through shared helpers, so the
    -- process call is not text in the suite for the source scan below to find.
    deriveacceptancetest = true,
    deriveprovidertest = true,
    derivetest = true,
    eventschecktest = true,
    logtest = true,
    runtimereflectiontest = true,
    serdetest = true,
    typeleveltest = true,
    -- Imports cheadertest as a fixture; its top level asks the shell for an
    -- absolute checkout path on hosts where debug information is relative.
    hotreloadguaranteetest = true,
    projectlinktest = true,
    -- Unsets a variable of the process's environment for one of its builds.
    targetmanifesttest = true,
    runnertest = true,
    -- These execute generated ownership cleanups. Their providers are registered
    -- in process-global runtime tables, so a reused worker state is not their
    -- isolation boundary even though the cases themselves do not shell out.
    streamadapterstest = true,
    nativefoundationstest = true,
    -- Rebuilds the math runtime through the process root and exercises LuaJIT's
    -- wide FFI operations. A long-lived shell worker can retain JIT and FFI
    -- state from unrelated suites even after its Lua globals are restored.
    fixedwidthtest = true,
    -- Builds and installs the URI provider by replacing the runtime root global.
    uritest = true,
}

local processCalls = {
    'require("nupp.workers")',
    "require(\"nupp.workers\")",
    'require("io.internal.process")',
    "require(\"io.internal.process\")",
    -- Reaching into the loader is process-shaped whether or not a process is
    -- started. A suite that clears a module to prove it loads lazily, injects a
    -- loader, or writes a global through `rawset` is mutating what every other
    -- suite in that state sees. None of these move a suite today -- every suite
    -- that does one of them already shells out as well -- and that is exactly
    -- why they belong here: the next one to be written might not.
    "package.loaded",
    "package.preload",
    "package.loadlib",
    "rawset(_G,",
}

local shellCalls = {"os.execute", "io.popen",}
local SHELLING = {
    projectcrossaggregatetest = true,
    projectcrosscontracttest = true,
    projectbinaryfilesystemtest = true,
    projectbundlelayouttest = true,
    projectcrossrefusaltest = true,
    projectaotlinktest = true,
    projectprocessbinarytest = true,
    buildprogresstest = true,
    buildprogressspecializationtest = true,
    buildprogressclitest = true,

    fmttreetest = true,

    fmtclitest = true,
    fmtoptionclitest = true,
    fmtcacheclitest = true,

    benchrunnertest = true,

    projecthashtest = true,
    projectaotscopetest = true,
    projectmoduletest = true,
    projectpathtest = true,
    projectprocesstest = true,
    projectmaterializationtest = true,
    projectmanifesttest = true,
    projectcrosstest = true,
    projectnativetest = true,
    projecttest = true,
    projectinvalidationtest = true,
    projectctest = true,
    projectbinarytest = true,
    projectfixpointtest = true,
    projectaottest = true,
    projectclinktest = true,
    projectgeneratortest = true,
    projectrocktest = true,
    projecttestcommandtest = true,
    projecttasktest = true,
    projectsyntaxtest = true,

    serdecontracttest = true,
    -- Shelling happens in the helper so source inspection would otherwise rely
    -- on an explanatory comment retaining the implementation's exact spelling.
}
local sourceBySuite = {}

local function suiteSource(suiteInfo)
    if not suiteInfo then
        return nil
    end
    local cached = sourceBySuite[suiteInfo.name]
    if cached ~= nil then
        return cached
    end
    local file = io.open(dir .. "/" .. suiteInfo.path, "rb")
    if not file then
        return nil
    end
    local source = file:read("*a") or ""
    file:close()
    sourceBySuite[suiteInfo.name] = source

    return source
end

local function sourceContains(suiteInfo, calls)
    local source = suiteSource(suiteInfo)
    if source == nil then
        return false
    end
    for _, call in ipairs(calls) do
        if source:find(call, 1, true) then
            return true
        end
    end

    return false
end

local function processIsolated(suiteInfo)
    if not suiteInfo or PROCESS_ISOLATED[suiteInfo.name] then
        return suiteInfo ~= nil
    end

    return suiteSource(suiteInfo) == nil or sourceContains(suiteInfo, processCalls)
end

-- Helpers that run a command in the suite's own process, from another
-- directory and with other variables (helpers.incli): those belong to the
-- process, which a shared-lane worker shares with other suites' threads, so a
-- suite that loads one takes a process worker as a suite that shells out does.
local inProcessCommands = {
    "helpers.incli",
    "helpers.inlsp",
    "helpers.formatcli",
    "helpers.templatefixture",
    "helpers.buildprogressfixture",
    "helpers.bundlefixture",
    "tools.packaging.builtinclosure",
}

local function usesShell(suiteInfo)
    return suiteInfo ~= nil
        and (
            SHELLING[suiteInfo.name]
            or sourceContains(suiteInfo, shellCalls)
            or sourceContains(suiteInfo, inProcessCommands)
        )
end

local function suiteLane(suiteInfo)
    if processIsolated(suiteInfo) then
        return "isolated"
    end

    return usesShell(suiteInfo) and "shell" or "shared"
end

if lane then
    local kept = {}
    for _, suiteInfo in ipairs(suites) do
        if lane == suiteLane(suiteInfo) then
            kept[#kept + 1] = suiteInfo
        end
    end
    suites = kept
end

--- Why the suite or case KEY cannot run on this engine, or nil when it can.
--- tests/groups.lua names what runs on one runtime only: `vm` is the Rust VM's
--- (or LuaJIT's) and does not run on the native core, and `core` runs only there.
local function unavailableHere(key)
    local requirement = repositoryPolicy and repositoryPolicy.runtimes and repositoryPolicy.runtimes[key]
    if requirement == nil or (requirement.runtime == "core") == (engine == "core") then
        return nil
    end

    return ("needs the %s: %s"):format(requirement.runtime == "vm" and "Rust VM" or "native core", requirement.reason)
end

-- Suites held back whole, reported as not executed rather than loaded: loading
-- one is often what fails on the other runtime.
local unavailableSuites = {}
do
    local kept = {}
    for _, suiteInfo in ipairs(suites) do
        local reason = unavailableHere(suiteInfo.name)
        if reason then
            unavailableSuites[#unavailableSuites + 1] = {name = suiteInfo.name, reason = reason}
            for id in pairs(chosenCases) do
                if id:match("^[^/]+") == suiteInfo.name then
                    seenCaseIds[id] = true
                end
            end
        else
            kept[#kept + 1] = suiteInfo
        end
    end
    suites = kept
end

if listing == "suites" then
    for _, info in ipairs(suites) do
        io.stdout:write(info.name .. "\n")
    end
    os.exit(0)
end

local function laneOfName(name)
    return suiteLane(byName[name])
end

if listing == "budgets" then
    if not budgetPolicy then
        io.stderr:write("nupp: this runner carries no test budgets\n")
        os.exit(2)
    end
    local names = {}
    for _, info in ipairs(suites) do
        names[#names + 1] = info.name
    end
    io.stdout:write(("%-36s %-9s %7s %8s\n"):format("suite", "lane", "budget", "last"))
    for _, row in ipairs(budgetPolicy.rows(names, laneOfName, recordedTimings())) do
        local last = row.last and ("%7.1fs"):format(row.last) or "       -"
        local line = ("%-36s %-9s %6ds %s%s"):format(row.suite, row.lane, row.budget, last, row.over and " over" or "")
        io.stdout:write(line .. (row.reason and ("  " .. row.reason) or "") .. "\n")
    end
    os.exit(0)
end

if listing == "cases" then
    for _, info in ipairs(suites) do
        local suite, removeLoader = loadSuite(info)
        local _, names = suiteParts(info, suite)
        for _, name in ipairs(names) do
            local id = info.name .. "/" .. name
            if chosenCaseCount == 0 or chosenCases[id] then
                io.stdout:write(id .. "\n")
            end
        end
        if removeLoader then
            removeLoader()
        end
    end
    os.exit(0)
end

-- Exact IDs are validated before any lifecycle hook or case runs. Keep the
-- loaded suites so validation does not execute their top level twice.
local preloadedSuites = {}
if chosenCaseCount > 0 then
    for _, info in ipairs(suites) do
        local loadBefore = now()
        local suite, removeLoader = loadSuite(info)
        local hooks, cases = suiteParts(info, suite)
        preloadedSuites[
            info.name
        ] = {suite = suite, removeLoader = removeLoader, loadMs = now() - loadBefore, hooks = hooks, cases = cases,}
        for _, name in ipairs(cases) do
            local id = info.name .. "/" .. name
            if chosenCases[id] then
                seenCaseIds[id] = true
            end
        end
    end
    local missing = {}
    for id in pairs(chosenCases) do
        if not seenCaseIds[id] then
            missing[#missing + 1] = id
        end
    end
    if #missing > 0 then
        for _, loaded in pairs(preloadedSuites) do
            if loaded.removeLoader then
                loaded.removeLoader()
            end
        end
        table.sort(missing)
        io.stderr:write("nupp: no test case named " .. table.concat(missing, ", ") .. "\n")
        os.exit(2)
    end
end

-- A suite held back whole is one not-executed record, made once by the process
-- that selected it.
for _, unavailable in ipairs(unavailableSuites) do
    rawset(_G, "__NUPP_TEST_CASE_CONTEXT", {facts = {}, metrics = {}, capabilities = {}, fixtures = {}})
    local _, problem = pcall(test.suite.notexecuted, unavailable.reason)
    rawset(_G, "__NUPP_TEST_CASE_CONTEXT", nil)
    recordResult(unavailable.name, "<runtime>", nil, false, problem, "", "", 0)
end

-- What the packer said each phase could not finish under, kept so the report can
-- put its prediction beside what the phase actually cost. A plan that is right
-- and a run that is slow are different problems with different fixes.
local predictions = {}
local sharded = nil
-- Coverage variables are inherited by commands a case starts. Only the runner
-- whose loaded modules installed the coverage runtime owns the counter file;
-- an ordinary nested runner must keep its usual process isolation.
local coverageFile = os.getenv("NUPP_COVERAGE_FILE")
local coverage = coverageFile and rawget(_G, "__nuppCoverage") or nil
local resultCache, restoreAudit = nil, nil
local cachedCount, cachedPackages = 0, 0
if not listing
    and #shard == 0
    and not queueDir
    and not embedded
    and chosenCaseCount == 0
    and not rerunReport
    and not coverage
    and (not fresh or audit)
    and repositoryPolicy
    and repositoryPolicy.packages
then
    local source = require("nupp.compiler.fs").readFile(dir .. "/cache.lua")
        or require("nupp.compiler.bundled").source("/nupp/test/cache.lua")
    if source then
        local runnerSource = require("nupp.compiler.fs").readFile(dir .. "/run.lua")
            or require("nupp.compiler.bundled").source("/nupp/test/runner.lua")
            or ""
        local cacheModule = assert(loadstring(source, "@nupp:test-cache"))()
        -- Unknown/failed cache reads cost a fresh run, never a failed test run.
        local opened, value = pcall(cacheModule.open, {
            json = testJson,
            runtime = rawget(_G, "__NUPP_EXECUTABLE"),
            workerHost = workerHost,
            root = dir,
            build = buildRoot,
            policies = repositoryPolicy.packages,
            catalog = discovered,
            selected = suites,
            runner = runnerSource .. source .. (require("nupp.compiler.fs").readFile(dir .. "/groups.lua") or ""),
            flags = cacheModule.flags(arg),
        })
        resultCache = opened and value or nil
        if verbose and not opened then
            io.stderr:write("result cache unavailable: " .. tostring(value) .. "\n")
        end
        if resultCache and verbose then
            local names = {}
            for name in pairs(resultCache.reasons) do
                names[#names + 1] = name
            end
            table.sort(names)
            for _, name in ipairs(names) do
                io.stderr:write("result cache " .. name .. ": " .. resultCache.reasons[name] .. "\n")
            end
        end
        if resultCache and audit then
            local ok, restore = pcall(resultCache.audit)
            if not ok then
                io.stderr:write("nupp: " .. tostring(restore) .. "\n")
                os.exit(2)
            end
            restoreAudit = restore
            jobs = 1
        elseif resultCache then
            local kept = {}
            for _, info in ipairs(suites) do
                local packageName = info.path:match("^(.*)/") or "."
                local package = resultCache.packages[packageName]
                if not package or not package.hit then
                    kept[#kept + 1] = info
                end
            end
            suites = kept
        end
    end
end

-- Whether a process-isolated suite is among several. It gets a process of its
-- own even at --jobs=1, since sharing this one with the others is what
-- isolation rules out, and its worker ends whatever its cases leave running.
-- A worker host shards every such run already; without one, as on the native
-- core, a serial run would otherwise put them all in this process.
local function isolatedAmongOthers()
    if #suites < 2 then
        return false
    end
    for _, suiteInfo in ipairs(suites) do
        if processIsolated(suiteInfo) then
            return true
        end
    end

    return false
end

local function measuredSingleSuiteWorkers()
    if #suites ~= 1 or jobs == 1 or (jobs == nil and lane == nil) then
        return nil
    end
    local cases = recordedCaseTimings(suites[1].name)
    local first = next(cases)
    if first == nil or next(cases, first) == nil then
        return nil
    end
    local workers = jobs or defaultJobs()

    return workers > 1 and workers or nil
end

local singleSuiteWorkers = #shard == 0
    and chosenCaseCount == 0
    and not coverage
    and not audit
    and measuredSingleSuiteWorkers()
    or nil
if #shard == 0
    and #suites > 0
    and chosenCaseCount == 0
    and (
        (workerHost and not processIsolated(only and byName[only]))
        or (#chosen ~= 1 and #suites > 1 and (jobs ~= 1 or isolatedAmongOthers()))
        or singleSuiteWorkers ~= nil
    )
    and not coverage
    and not audit
then
    do
        local shareable, alone, shelling = {}, {}, {}
        for _, suiteInfo in ipairs(suites) do
            local selectedLane = suiteLane(suiteInfo)
            local into = selectedLane == "isolated" and alone or selectedLane == "shell" and shelling or shareable
            into[#into + 1] = suiteInfo
        end

        local children = 0
        local madeShardRoot = false
        -- Whether any worker wrote a mark, so this end knows whether there is a line
        -- to close. Out here rather than in `fanOut` because it is read after it.
        local marked = false

        local function beginPhase(text)
            if marked then
                progressWrite("\n")
                marked = false
            end
            progressWrite(progressHeading(text) .. "\n")
            progressWidth = 0
        end

        --- Starts one child per group and returns the operation that reads them.
        ---
        --- Keeping start separate from collection lets both executor kinds run at
        --- once: every pipe and task is live before this process waits for either.
        ---
        --- `nupp.suspension`'s combinators would express the fan-out more directly, and
        --- do for a Nupp program, but reaching `io.internal.process` from here means
        --- building a compiler environment first so its native provider resolves --
        --- more machinery in the parent than the parent is doing.
        ---
        --- `ownCache` gives each child a content-keyed store of its own. Every suite
        --- that runs `nupp` in a temporary project otherwise starts that project's
        --- store cold, and the most expensive thing in it -- what the compiler's own
        --- modules require, which decides what a stored answer is stamped with -- is
        --- the same answer for all of them. Per child rather than for the whole run
        --- because a store is written whole: children sharing one file would take
        --- turns discarding each other's entries. A suite running on its own has no
        --- one to share with and keeps the warm store this process was started with.
        local function startFanOut(lanes, ownCache, isolated, executionLane)
            if workerHost and ownCache and not isolated then
                local workers = require("coroutine.workers")
                local job = require("job")
                local running = {}
                local scope = workers.__scope()
                -- A worker state cannot redirect process-owned descriptors safely.
                -- Keep inherited output quiet for the threaded phase; ordinary Lua
                -- output is captured in its state, process-writing suites are in the
                -- process-worker queues, and progress has its own saved descriptor.
                local restoreOutput = silenceProcessOutput()
                local launched, problem = pcall(function()
                    for _, lane in ipairs(lanes) do
                        local index = children + 1
                        children = index
                        madeShardRoot = madeShardRoot
                            or runnerShell.execute("mkdir -p '" .. shardCacheRoot .. "'") ~= nil
                        local cache = ("%s/shard-%d"):format(shardCacheRoot, index)
                        running[
                            #running + 1
                        ] = {
                            label = lane.label,
                            index = index,
                            startedAt = now() - started,
                            task = scope:spawn(job.run, lane.arg, cache, progressFd, verbose, colorMode, suiteCatalog),
                        }
                    end
                end)
                if not launched then
                    restoreOutput()
                    pcall(scope.close, scope)
                    error(problem, 0)
                end

                return function()
                    local completed, reports = pcall(function()
                        local reports = {}
                        for _, child in ipairs(running) do
                            local ok, report = pcall(function()
                                return child.task:await()
                            end)
                            local valid, why = validWorkerReport(report, false)
                            if ok and valid then
                                report.shard = {
                                    index = child.index,
                                    names = (report.claimed and #report.claimed > 0) and report.claimed
                                    or {child.label},
                                    executionLane = executionLane,
                                    startedAt = child.startedAt,
                                    collectedAt = now() - started
                                }
                                reports[#reports + 1] = report
                            else
                                reports[
                                    #reports + 1
                                ] = {names = {child.label}, failure = ok and why or tostring(report)}
                            end
                        end
                        scope:close()

                        return reports
                    end)
                    restoreOutput()
                    if not completed then
                        pcall(scope.close, scope)
                        error(reports, 0)
                    end

                    return reports
                end
            end

            local running = {}
            for _, lane in ipairs(lanes) do
                do
                    local index = children + 1
                    local label = lane.label
                    children = index
                    -- The store the children share a parent directory with is made by
                    -- whoever writes into it, and nothing had yet. A redirect into a
                    -- directory that is not there fails in the shell, before the child
                    -- runs, so every one of them would have died saying nothing.
                    madeShardRoot = madeShardRoot or runnerShell.execute("mkdir -p '" .. shardCacheRoot .. "'") ~= nil
                    -- Kept rather than inherited, so a child that dies can be asked
                    -- why. One that wrote no report used to say only that, which is the
                    -- least useful thing known about it: whether it was killed, ran out
                    -- of memory, or wrote something that was not JSON all read the
                    -- same.
                    local artifacts = workerArtifacts()
                    local errors = artifacts.stderr
                    local cache = ownCache and ("NUPP_CACHE_DIR='%s/shard-%d' "):format(shardCacheRoot, index) or ""
                    -- The shell reports the wait status because this end cannot:
                    -- LuaJIT's `close` on a pipe answers whether it closed, not what
                    -- happened to what was on the other side, so a child that was
                    -- killed and one that exited quietly are the same nil here. `$?`
                    -- past 128 is the signal, which is the difference between a crash
                    -- and an OOM kill. `9>&2` copies this process's standard error
                    -- aside before `2>` sends the worker's to its file, so `3>&9` hands
                    -- the worker a descriptor that still reaches the terminal. Two
                    -- destinations, one for marks and one for whatever it says on the
                    -- way down. Named rather than redirected: on POSIX the worker
                    -- inherits the descriptor across the fork and writes its marks
                    -- straight to it, while its standard error still goes to the file
                    -- this end keeps to ask a dead worker why. A Windows CRT descriptor
                    -- number is local to one process and does not survive the Rust host
                    -- -> shell -> LuaJIT boundary. Name inherited stderr there: the
                    -- surrounding group already sends it to the shard log, keeping JSON
                    -- stdout intact. workerErrors also forwards that stream live.
                    -- Without any descriptor, the worker marks into stderr.
                    local processProgressFd = progressFd and (package.config:sub(1, 1) == "\\" and 2 or progressFd)
                        or nil
                    local progress = processProgressFd and ("NUPP_TEST_PROGRESS_FD=%d "):format(processProgressFd) or ""
                    local laneEnvironment = executionLane == "isolated" and "NUPP_TEST_FRESH_QUEUE_PIECES=1 "
                        or executionLane == "shared" and "NUPP_TEST_SHARED_LANE=1 "
                        or ""
                    local invocation = rawget(_G, "__NUPP_TEST_RUNNER_COMMAND") or ("luajit '%s'"):format(arg[0])
                    local worker = (
                        "%s%s%s%s --json --worker-report=%s %s --color=%s%s"
                    ):format(
                        cache,
                        progress,
                        laneEnvironment,
                        invocation,
                        shellQuote(artifacts.report),
                        lane.arg,
                        colorMode,
                        verbose and " --verbose" or ""
                    )
                    local command = workerErrors(
                        groupedWorker(worker, errors) .. '; echo "__status__:$nupp_status" >&2',
                        errors
                    )
                    -- A descendant can keep stdout open after the worker has
                    -- written its report and exited. Collect stdout from the
                    -- artifact so such a descriptor cannot hold up collection.
                    command = "{ " .. command .. "; } >" .. shellQuote(artifacts.stdout)
                    running[
                        #running + 1
                    ] = {
                        label = label,
                        errors = errors,
                        artifacts = artifacts,
                        index = index,
                        startedAt = now() - started,
                        pipe = runnerShell.popen(command, "r")
                    }
                end
            end

            return function()
                local reports = {}
                for _, child in ipairs(running) do
                    if not child.pipe then
                        reports[#reports + 1] = {failure = "the worker could not be started", names = {child.label}}
                    else
                        local _, how, code = child.pipe:close()
                        local said = readWorkerArtifact(child.errors) or ""
                        local status = tonumber(said:match("__status__:(%d+)%s*$"))
                        local report, reportProblem = readWorkerReport(child.artifacts.report, status)
                        if report then
                            -- What the parent knows and the child cannot: which shard
                            -- this was, when it was started, and when this end finished
                            -- reading it. The child's own `durationMs` is its wall
                            -- clock, which is the honest measure -- the pipes are read
                            -- in order, so when the parent noticed says more about read
                            -- order than about the shard.
                            report.shard = {
                                index = child.index,
                                names = (report.claimed and #report.claimed > 0) and report.claimed or {child.label},
                                alone = isolated or nil,
                                executionLane = executionLane,
                                startedAt = child.startedAt,
                                collectedAt = now() - started
                            }
                            reports[#reports + 1] = report
                        else
                            -- Everything known about the death, in the failure itself.
                            -- A signal names how it was killed; the tail of its
                            -- standard error says what it managed to complain about
                            -- first. The report and both streams remain in full in
                            -- the private artifacts, even when only excerpts fit here.
                            local why = {}
                            if how then
                                why[#why + 1] = ("%s %s"):format(tostring(how), tostring(code))
                            end
                            local written = readWorkerArtifact(child.artifacts.stdout) or ""
                            why[#why + 1] = ("%d bytes on stdout"):format(#written)
                            why[
                                #why + 1
                            ] = "artifacts: "
                                .. child.artifacts.report
                                .. ", "
                                .. child.artifacts.stdout
                                .. ", "
                                .. child.errors
                            if reportProblem then
                                why[#why + 1] = reportProblem
                                if #written > 0 then
                                    local head = written:sub(1, 1000)
                                    local tail = #written > 1000 and written:sub(-1000) or nil
                                    why[#why + 1] = "stdout head: " .. head
                                    if tail then
                                        why[#why + 1] = "stdout tail: " .. tail
                                    end
                                end
                            end
                            local errored = io.open(child.errors, "rb")
                            if errored then
                                local said = errored:read("*a") or ""
                                errored:close()
                                local status = said:match("__status__:(%d+)%s*$")
                                if status then
                                    local code = tonumber(status) or 0
                                    why[#why + 1] = code > 128 and ("killed by signal %d"):format(code - 128)
                                        or ("exit %d"):format(code)
                                    said = said:gsub("__status__:%d+%s*$", "")
                                end
                                -- The last suite the worker said it was starting. An
                                -- undecodable report does not prove the worker died: it
                                -- may have exited normally after a test failure but
                                -- failed to finish its private report. The marks
                                -- themselves are taken out of what gets printed: there
                                -- is one per suite, and a lane's worth of them would
                                -- bury the message they are here to qualify.
                                local inFlight
                                for name in said:gmatch("__suite__:([^\n]*)") do
                                    inFlight = name
                                end
                                local inFlightCase
                                for name in said:gmatch("__case__:([^\n]*)") do
                                    inFlightCase = name
                                end
                                said = said:gsub("__suite__:[^\n]*\n?", "")
                                said = said:gsub("__case__:[^\n]*\n?", "")
                                if inFlight then
                                    why[
                                        #why + 1
                                    ] = "last reported " .. inFlight .. (inFlightCase and " / " .. inFlightCase or "")
                                end
                                if #said > 0 then
                                    why[#why + 1] = "stderr: " .. said:sub(-2000)
                                end
                            end
                            reports[
                                #reports + 1
                            ] = {
                                names = {child.label},
                                failure = "the worker wrote no report (" .. table.concat(why, "; ") .. ")"
                            }
                        end
                    end
                end

                return reports
            end
        end

        sharded = {
            results = {},
            suites = {},
            shards = {},
            total = 0,
            passed = 0,
            skipped = 0,
            notExecuted = 0,
            failed = 0,
        }

        local function absorb(reports)
            for _, report in ipairs(reports) do
                if report ~= nil and report.failure then
                    -- A child that died says so as a failure of its own rather than
                    -- quietly removing its suites from the count.
                    sharded.total = sharded.total + 1
                    sharded.failed = sharded.failed + 1
                    sharded.results[
                        #sharded.results + 1
                    ] = {
                        id = table.concat(report.names, ",") .. "/<shard>",
                        suite = table.concat(report.names, ","),
                        name = "<shard>",
                        status = "failed",
                        durationMs = 0,
                        failure = {message = report.failure},
                    }
                    reportFailure(sharded.results[#sharded.results])
                elseif report ~= nil then
                    sharded.total = sharded.total + (report.total or 0)
                    sharded.passed = sharded.passed + (report.passed or 0)
                    sharded.skipped = sharded.skipped + (report.skipped or 0)
                    sharded.notExecuted = sharded.notExecuted + (report.notExecuted or 0)
                    sharded.failed = sharded.failed + (report.failed or 0)
                    for _, record in ipairs(report.tests or {}) do
                        sharded.results[#sharded.results + 1] = record
                        -- A worker's own output is silenced or captured, so what
                        -- --verbose shows of a passing case is shown here; a
                        -- failure's output is in the failure section already.
                        if verbose and record.status ~= "failed" and record.output then
                            showCaptured(record)
                        end
                    end
                    for _, record in ipairs(report.suites or {}) do
                        record.shard = report.shard and report.shard.index or nil
                        record.alone = report.shard and report.shard.alone or nil
                        record.executionLane = report.shard and report.shard.executionLane or nil
                        sharded.suites[#sharded.suites + 1] = record
                    end
                    if report.shard then
                        sharded.shards[
                            #sharded.shards + 1
                        ] = {
                            index = report.shard.index,
                            specs = report.shard.names,
                            alone = report.shard.alone,
                            executionLane = report.shard.executionLane,
                            durationMs = tonumber(report.durationMs) or 0,
                            startedAt = report.shard.startedAt,
                            collectedAt = report.shard.collectedAt,
                            tests = report.total or 0,
                        }
                    end
                end
            end
        end

        -- Prepare a dynamically-fed queue for either Nupp worker states or process
        -- workers. Starting and collecting are separate so the shell queue can join
        -- the end of the Nupp queue without involving process-global suites.
        local workerCount = singleSuiteWorkers or jobs or defaultJobs()

        local function prepareQueue(list, isolated, executionLane, limit)
            if #list == 0 then
                return nil
            end
            local count = singleSuiteWorkers or math.min(workerCount, #list)
            local order, prediction = planWork(list, count, recordedTimings())
            -- The plan starts from suite concurrency, then may split a heavy suite
            -- into several runnable pieces. Those pieces are real parallel work, so
            -- the worker pool is capped by the plan rather than by the suite count.
            local runnable = math.min(limit, #order)
            prediction.lanes = runnable
            prediction.floor = math.max(
                runnable > 0 and prediction.planned / runnable or prediction.planned,
                prediction.heaviest
            )
            predictions[executionLane] = prediction
            if not madeShardRoot then
                assert(
                    runnerShell.execute("mkdir -p '" .. shardCacheRoot .. "'") == 0,
                    "cannot create the test queue root"
                )
                madeShardRoot = true
            end
            local ticket = os.tmpname():match("[^/\\]+$") or tostring(#order)
            local queue = shardCacheRoot .. "/queue-" .. ticket
            assert(runnerShell.execute("mkdir '" .. queue .. "'") == 0, "cannot reserve a unique test queue")
            local listing = assert(io.open(queue .. "/order", "wb"))
            listing:write(table.concat(order, "\n") .. "\n")
            listing:close()
            for index = 1, #order do
                local piece = assert(io.open(("%s/piece-%d"):format(queue, index), "wb"))
                piece:write(order[index], "\n")
                piece:close()
            end
            local lanes = {}
            for index = 1, runnable do
                lanes[
                    #lanes + 1
                ] = {arg = "--queue=" .. queue, label = (isolated and "process worker " or "Nupp worker ") .. index}
            end

            return {
                count = #list,
                executionLane = executionLane,
                isolated = isolated,
                lanes = lanes,
                order = order,
                path = queue,
            }
        end

        local function collectQueue(queue, collect)
            if not queue then
                return
            end
            absorb(collect())
            runnerShell.execute("rm -rf '" .. queue.path .. "'")

            -- Work nobody reported having run. A worker that dies holding a piece
            -- takes it with it, and silently doing less than requested is a failure.
            local ran = {}
            for _, entry in ipairs(sharded.shards) do
                for _, spec in ipairs(entry.specs or {}) do
                    ran[spec] = true
                end
            end
            for _, spec in ipairs(queue.order) do
                if not ran[spec] then
                    sharded.total = sharded.total + 1
                    sharded.failed = sharded.failed + 1
                    sharded.results[
                        #sharded.results + 1
                    ] = {
                        id = (spec:match("^(.-)#") or spec) .. "/<unrun>",
                        suite = (spec:match("^(.-)#") or spec),
                        name = "<unrun>",
                        status = "failed",
                        durationMs = 0,
                        failure = {message = "no worker reported running " .. spec},
                    }
                    reportFailure(sharded.results[#sharded.results])
                end
            end
        end

        -- Claiming a piece does not free its worker. Starting a second full
        -- pool when the first has claimed its last pieces can double the
        -- worker count. Overlap the queues only when both fit, reserving
        -- one slot per shell suite before allocating extra slices.
        local join = #shareable > 0 and #shelling > 0 and #shareable + #shelling <= workerCount
        local isolatedQueue = prepareQueue(alone, true, "isolated", workerCount)
        local sharedQueue = prepareQueue(shareable, false, "shared", join and workerCount - #shelling or workerCount)
        local shellQueue = prepareQueue(
            shelling,
            true,
            "shell",
            join and workerCount - #sharedQueue.lanes or workerCount
        )
        if isolatedQueue then
            beginPhase(("%d isolated suites across %d process workers"):format(#alone, #isolatedQueue.lanes))
        elseif sharedQueue then
            beginPhase(("%d suites across %d %s"):format(sharedQueue.count, #sharedQueue.lanes, sharedWorkers))
        elseif shellQueue then
            beginPhase(("%d shell suites across %d process workers"):format(#shelling, #shellQueue.lanes))
        end
        marked = isolatedQueue ~= nil or sharedQueue ~= nil or shellQueue ~= nil

        -- Process-global suites go first: profiler and runtime-provider state must
        -- be exercised before worker threads have existed in this process. After
        -- that, the shared and shell queues may use separate slots concurrently.
        if isolatedQueue then
            collectQueue(isolatedQueue, startFanOut(isolatedQueue.lanes, true, true, "isolated"))
        end
        if sharedQueue and isolatedQueue then
            beginPhase(("%d suites across %d %s"):format(sharedQueue.count, #sharedQueue.lanes, sharedWorkers))
        end
        local collectShared = sharedQueue and startFanOut(sharedQueue.lanes, true, false, "shared") or nil
        local collectShell
        if shellQueue then
            if join then
                beginPhase(("%d shell suites joining across %d process workers"):format(#shelling, #shellQueue.lanes))
            elseif sharedQueue then
                collectQueue(sharedQueue, collectShared)
                sharedQueue, collectShared = nil, nil
                beginPhase(("%d shell suites across %d process workers"):format(#shelling, #shellQueue.lanes))
            end
            collectShell = startFanOut(shellQueue.lanes, true, true, "shell")
        end
        collectQueue(sharedQueue, collectShared)
        collectQueue(shellQueue, collectShell)

        -- Workers mark completed cases without a newline because none can know
        -- whether another lane has a final mark. The parent closes it once both
        -- phases are collected.
        if marked then
            progressWrite("\n")
            progressWidth = 0
        end

        -- Back into the order a serial run would have reported, so the output does not
        -- depend on which shard happened to finish first.
        table.sort(sharded.results, function(a, b)
            if a.suite ~= b.suite then
                return tostring(a.suite) < tostring(b.suite)
            end

            return tostring(a.name) < tostring(b.name)
        end)
        suites = {}
    end
end

--- Runs one suite, or the cases of it that one slice was given.
---
--- A parameter rather than a lookup, because the cases a process runs are
--- decided in two different ways: a shard was handed a list of specs before it
--- started, and a worker takes one spec at a time off a queue while it runs.
local restoreLane = function()
end

local function runSuite(suiteInfo, slices)
    local firstResult = #results + 1
    -- Loading is measured with the suite rather than left out of it. A Nupp suite
    -- is compiled here, and a Lua one runs its top level here, so a suite can cost
    -- seconds before its first case starts.
    local suiteBefore = now()
    if worktrace then
        worktrace.case(suiteInfo.name, "<setup>")
    end
    local loaded = preloadedSuites[suiteInfo.name]
    preloadedSuites[suiteInfo.name] = nil
    local suite, removeLoader, loadElapsed, hooks, cases
    if loaded ~= nil then
        suite = loaded.suite
        removeLoader = loaded.removeLoader
        loadElapsed = loaded.loadMs
        hooks = loaded.hooks
        cases = loaded.cases
    else
        local loadBefore = now()
        -- A suite that does not load or name its cases fails alone, as one
        -- `<load>` record, rather than ending the worker and every suite after
        -- it in the queue.
        local loads, problem = pcall(function()
            suite, removeLoader = loadSuite(suiteInfo)
            hooks, cases = suiteParts(suiteInfo, suite)
        end)
        loadElapsed = now() - loadBefore
        if not loads then
            if removeLoader then
                removeLoader()
            end
            recordResult(suiteInfo.name, "<load>", nil, false, problem, "", "", loadElapsed)
            return
        end
    end
    if chosenCaseCount > 0 and not wholeSuites[suiteInfo.name] then
        local selected = {}
        for _, name in ipairs(cases) do
            local id = suiteInfo.name .. "/" .. name
            if chosenCases[id] then
                selected[#selected + 1] = name
                seenCaseIds[id] = true
            end
        end
        cases = selected
    end
    local stateful = hooks.beforeAll or hooks.afterAll or hooks.beforeEach or hooks.afterEach
    -- One slice of the suite, when the parent decided it was too heavy to leave whole.
    -- A suite with lifecycle hooks is never sliced: `beforeAll` would run once per
    -- slice and any state its cases share would be split between processes, so the
    -- whole thing goes to slice zero and the other slices find nothing to do.
    local partial = false
    for _, slice in ipairs(slices or {}) do
        if slice.count > 1 then
            partial = true
        end
    end
    if partial then
        if stateful then
            -- Never sliced: `beforeAll` would run once per slice and whatever the cases
            -- share would be split between processes. Slice zero takes the whole suite
            -- and the others find nothing to do.
            local takesAll = false
            for _, slice in ipairs(slices) do
                if slice.index == 0 then
                    takesAll = true
                end
            end
            if not takesAll then
                -- Nothing at all: running the hooks here too ran beforeAll and
                -- afterAll twice, beside the slice that holds the cases, and
                -- recorded the suite twice.
                if removeLoader then
                    removeLoader()
                end
                return
            end
        else
            -- Packing is by cost, and a shard may legitimately hold two slices of one
            -- suite, so each slice is asked for its own cases and the answers are
            -- unioned back into the sorted order the suite reports in.
            local costs = recordedCaseTimings(suiteInfo.name)
            local taken = {}
            for _, slice in ipairs(slices) do
                local where = sliceAssignment(cases, costs, slice.count)
                for _, name in ipairs(cases) do
                    if where[name] == slice.index then
                        taken[name] = true
                    end
                end
            end
            local mine = {}
            for _, name in ipairs(cases) do
                if taken[name] then
                    mine[#mine + 1] = name
                end
            end
            cases = mine
        end
    end
    local before = now()
    local ready, setupProblem, setupOut, setupErr = capture(function()
        local ok, problem = call(hooks.beforeAll)
        if not ok then
            error(problem, 0)
        end
    end)
    local setupElapsed = now() - before
    local casesElapsed = 0
    local slowestCase, slowestCaseMs = nil, -1
    if not ready then
        recordResult(
            suiteInfo.name,
            "beforeAll",
            hooks.beforeAll,
            false,
            setupProblem,
            setupOut,
            setupErr,
            setupElapsed
        )
    else
        for _, name in ipairs(cases) do
            local case = suite[name]
            local caseHooks = hooks
            local unavailable = unavailableHere(suiteInfo.name .. "/" .. name)
            if unavailable then
                -- Nothing of it runs, beforeEach and afterEach included.
                case = function()
                    test.suite.notexecuted(unavailable)
                end
                caseHooks = {}
            end
            if workerReportPath or sharedProgressStream or traceCases then
                io.stderr:write("__case__:", name, "\n")
            end
            if buildTrace then
                pcall(buildTrace, suiteInfo.name, name)
            end
            local caseBefore = now()
            if worktrace then
                worktrace.case(suiteInfo.name, name)
            end
            local caseContext = {facts = {}, metrics = {}, capabilities = {}, fixtures = {}, fixture = resolveFixture,}
            local ok, err, stdout, stderr = capture(function()
                rawset(_G, "__NUPP_TEST_CASE_CONTEXT", caseContext)
                local ran, problem = pcall(runCase, caseHooks, case)
                rawset(_G, "__NUPP_TEST_CASE_CONTEXT", nil)
                if not ran then
                    error(problem, 0)
                end
            end)
            rawset(_G, "__NUPP_TEST_CASE_CONTEXT", nil)
            local caseElapsed = now() - caseBefore
            if buildTrace then
                pcall(buildTrace, suiteInfo.name, name, caseElapsed)
            end
            casesElapsed = casesElapsed + caseElapsed
            if caseElapsed > slowestCaseMs then
                slowestCase, slowestCaseMs = name, caseElapsed
            end
            recordResult(suiteInfo.name, name, suite[name], ok, err, stdout, stderr, caseElapsed, caseContext)
        end
    end
    local after = now()
    local afterOk, afterProblem, afterOut, afterErr = capture(function()
        local ok, problem = call(hooks.afterAll)
        if not ok then
            error(problem, 0)
        end
    end)
    local afterElapsed = now() - after
    if not afterOk then
        recordResult(suiteInfo.name, "afterAll", hooks.afterAll, false, afterProblem, afterOut, afterErr, afterElapsed)
    end
    if removeLoader then
        removeLoader()
    end
    suiteRecords[
        #suiteRecords + 1
    ] = {
        suite = suiteInfo.name,
        scope = suiteInfo.scope,
        package = suiteInfo.path:match("^(.*)/") or ".",
        durationMs = now() - suiteBefore + (loaded ~= nil and loadElapsed or 0),
        loadMs = loadElapsed,
        hooksMs = setupElapsed + afterElapsed,
        casesMs = casesElapsed,
        tests = #cases,
        slowestCase = slowestCase,
        slowestCaseMs = slowestCase and slowestCaseMs or nil,
        engine = engine,
    }
    for index = firstResult, #results do
        if results[index].status == "failed" then
            reportFailure(results[index])
        end
    end
end

-- Shared lanes keep modules loaded by earlier pieces. A shared lane can be
-- an embedded worker or a separate process. Restoring the original module
-- entries keeps their identity without recompiling newly loaded modules.
-- Other lanes put `package.loaded` back exactly between pieces.
--
-- `package.path` and `package.cpath` are in the baseline because a suite that
-- points the loader somewhere and does not put it back changes where the next
-- piece's modules come from, which is the same defect wearing a different hat.
local laneBaseline = nil

-- The globals that hold the handles of io's process and file modules
-- (io.internal.process, io.internal.portablefile), kept as runtime state is.
local RUNTIME_REGISTRIES = {__nuppProcessHandles = true, __nuppFileHandles = true}

if queueDir then
    local function copyTable(value)
        local copied = {}
        for key, item in pairs(value) do
            copied[key] = item
        end

        return copied
    end

    laneBaseline = {
        globals = copyTable(_G),
        loaded = copyTable(package.loaded),
        preload = copyTable(package.preload),
        path = package.path,
        cpath = package.cpath,
    }
end

restoreLane = function()
    if not laneBaseline then
        return
    end

    local function restore(value, baseline)
        for key in pairs(value) do
            if baseline[key] == nil then
                value[key] = nil
            end
        end
        for key, item in pairs(baseline) do
            value[key] = item
        end
    end

    --- Puts back what changed and leaves what was added.
    local function repair(value, baseline)
        for key, item in pairs(baseline) do
            if value[key] ~= item then
                value[key] = item
            end
        end
    end

    local shared = embedded or queueMode == "shared"
    if shared then
        repair(package.loaded, laneBaseline.loaded)
    else
        restore(package.loaded, laneBaseline.loaded)
    end
    restore(package.preload, laneBaseline.preload)
    -- The VM keeps each runtime module's state in a global under this prefix,
    -- created on first use. It belongs to modules the repair above keeps, so
    -- discarding it strands them: the timer kept a source registered in a
    -- suspension state nothing reads any more, and the next suite to sleep was
    -- told no readiness source was registered.
    --
    -- The handle registries are the same kind of state. The process and file
    -- modules make theirs on first use and keep a reference; `io.type` and
    -- `io.close` find a handle through the global. Discarding it left a lane's
    -- later process handles unknown to both: `io.type` answered nil, and
    -- `io.close` refused the handle as not a FILE*.
    local runtimeState = {}
    local replacements = {}
    for key, item in pairs(_G) do
        local state = type(key) == "string" and (key:sub(1, 18) == "\0nupp:local-state:" or RUNTIME_REGISTRIES[key])
        if state then
            runtimeState[key] = item
        elseif shared and laneBaseline.globals[key] ~= nil and laneBaseline.globals[key] ~= item then
            local kind = type(item)
            if kind == "function" or kind == "table" then
                replacements[key] = item
            end
        end
    end
    if next(replacements) ~= nil then
        -- A kept module can publish one of its exports as a global. Preserve
        -- that identity when it replaces an existing global.
        local published = {}

        local function remember(item)
            local kind = type(item)
            if kind == "function" or kind == "table" then
                published[item] = true
            end
        end

        for name, module in pairs(package.loaded) do
            if laneBaseline.loaded[name] == nil then
                remember(module)
                if type(module) == "table" then
                    for _, item in pairs(module) do
                        remember(item)
                    end
                end
            end
        end
        for key, item in pairs(replacements) do
            if published[item] then
                runtimeState[key] = item
            end
        end
    end
    restore(_G, laneBaseline.globals)
    for key, item in pairs(runtimeState) do
        _G[key] = item
    end
    package.path, package.cpath = laneBaseline.path, laneBaseline.cpath
end

--- What this process took off the queue, so the parent can tell work that was
--- run from work whose worker died holding it.
local claimed = {}

local function mergePieceReport(report)
    total = total + (report.total or 0)
    passed = passed + (report.passed or 0)
    skipped = skipped + (report.skipped or 0)
    notExecutedCount = notExecutedCount + (report.notExecuted or 0)
    failed = failed + (report.failed or 0)
    for _, record in ipairs(report.tests or {}) do
        results[#results + 1] = record
    end
    for _, record in ipairs(report.suites or {}) do
        suiteRecords[#suiteRecords + 1] = record
    end
end

local function recordPieceFailure(spec, message)
    local suite = spec:match("^(.-)#") or spec
    total = total + 1
    failed = failed + 1
    results[
        #results + 1
    ] = {
        id = suite .. "/<unrun>",
        suite = suite,
        name = "<unrun>",
        status = "failed",
        durationMs = 0,
        failure = {message = message},
    }
    reportFailure(results[#results])
end

--- Runs one claimed isolated piece in a new process.
---
--- The long-lived process owns only queue claims and aggregation. The child is
--- handed a shard rather than the queue, so it cannot claim a second piece and
--- no module, FFI registration, or nested global table survives into the next
--- child. The supervisor's cache environment is inherited, retaining the warm
--- per-lane compiler store without retaining its process state.
local function runFreshPiece(spec)
    local invocation = rawget(_G, "__NUPP_TEST_RUNNER_COMMAND") or ("luajit '%s'"):format(arg[0])
    local artifacts = workerArtifacts()
    local errors = artifacts.stderr
    local childProgressFd = progressFd and (package.config:sub(1, 1) == "\\" and 2 or progressFd) or nil
    local progress = childProgressFd and ("NUPP_TEST_PROGRESS_FD=%d "):format(childProgressFd) or ""
    local worker = (
        "%sNUPP_TEST_SUPERVISED_PIECE=1 %s --json --worker-report=%s --shard=%s --color=%s%s"
    ):format(
        progress,
        invocation,
        shellQuote(artifacts.report),
        shellQuote(spec),
        colorMode,
        verbose and " --verbose" or ""
    )
    local command = workerErrors(
        ("%s; printf '\n__piece_status__:%%d\n' $nupp_status"):format(groupedWorker(worker, errors)),
        errors,
        true
    )
    local pipe = runnerShell.popen(command, "r")
    if not pipe then
        recordPieceFailure(spec, "the isolated piece could not be started; artifacts: " .. artifacts.report)
        mark("E")
        return
    end
    local text = pipe:read("*a") or ""
    pipe:close()
    writeWorkerArtifact(artifacts.stdout, text)
    local status = tonumber(text:match("__piece_status__:(%d+)%s*$"))
    text = text:gsub("%s*__piece_status__:%d+%s*$", "")
    local stderr = readWorkerArtifact(errors) or ""
    local report, reportProblem = readWorkerReport(artifacts.report, status)
    if not report then
        local detail = {
            "the isolated piece wrote no report",
            status and ("exit " .. status) or "unreported exit status",
            #text .. " bytes on stdout",
        }
        detail[#detail + 1] = "artifacts: " .. artifacts.report .. ", " .. artifacts.stdout .. ", " .. errors
        detail[#detail + 1] = reportProblem
        if #text > 0 then
            detail[#detail + 1] = "stdout: " .. text:sub(-2000)
        end
        if #stderr > 0 then
            detail[#detail + 1] = "stderr: " .. stderr:sub(-2000)
        end
        recordPieceFailure(spec, table.concat(detail, "; "))
        mark("E")
        return
    end

    local beforePassed = passed
    local beforeFailed = failed
    local beforeNotExecuted = notExecutedCount
    mergePieceReport(report)
    mark(
        failed > beforeFailed and "E"
        or passed > beforePassed and "."
        or notExecutedCount > beforeNotExecuted and "N"
        or "S"
    )
end

--- Takes work until there is none left.
---
--- Packing the whole run in advance needs the cost of every suite known in
--- advance, and it is not: the record is what the last run measured under its
--- own load, and a run measures a suite two or three times slower when it lands
--- beside four heavy ones than when it lands beside nothing. Packed from that,
--- the busiest shard came out near twice the mean and the run waited on it.
---
--- So the parent orders the work longest-first and every worker takes the next
--- piece when it has finished the last. An estimate that was wrong then costs
--- the difference rather than the whole imbalance, and the makespan is the mean
--- plus one piece.
---
--- A claim is an exclusive file creation when the runtime exposes it. This is
--- atomic between the Lua states hosted by one process on Windows, where two
--- concurrent CRT renames have both reported success for one source. Portable
--- Lua falls back to the rename protocol used by its process workers.
local function takeWork()
    local file = io.open(queueDir .. "/order", "rb")
    if not file then
        return
    end
    local specs = {}
    for line in file:lines() do
        if line ~= "" then
            specs[#specs + 1] = line
        end
    end
    file:close()

    local cursor = 0
    while true do
        local took = nil
        for step = 1, #specs do
            local index = (cursor + step - 1) % #specs + 1
            local piece = ("%s/piece-%d"):format(queueDir, index)
            local mine = ("%s/taken-%d"):format(queueDir, index)
            local won
            if exclusiveCreate then
                won = exclusiveCreate(mine)
            else
                won = os.rename(piece, mine)
            end
            if won then
                if exclusiveCreate then
                    assert(os.remove(piece), "cannot retire a claimed test queue piece")
                end
                took, cursor = index, index
                break
            end
        end
        if not took then
            return
        end
        local spec = specs[took]
        claimed[#claimed + 1] = spec
        if queueMode == "isolated" then
            if workerReportPath or sharedProgressStream then
                io.stderr:write("__suite__:", spec, "\n")
            end
            runFreshPiece(spec)
            restoreLane()
        else
            local name, index, count = spec:match("^(.-)#(%d+)/(%d+)$")
            name = name or spec
            local suiteInfo = byName[name]
            if suiteInfo then
                -- Named before it is run, so that a worker which dies mid-suite says
                -- which one. A report arrives only when a shard finishes, so a killed
                -- worker sends nothing and every suite it claimed reads as `<unrun>`,
                -- including the ones it had already passed -- the crash is somewhere
                -- in a lane of dozens with nothing to say where. This goes to standard
                -- error, which for a worker is the file the parent keeps for exactly
                -- this question, and is marked so the parent can take the last one and
                -- leave the rest out of what it prints.
                if workerReportPath or sharedProgressStream then
                    io.stderr:write("__suite__:", spec, "\n")
                end
                local beforeTotal, beforePassed = total, passed
                local beforeFailed = failed
                local beforeNotExecuted = notExecutedCount
                runSuite(suiteInfo, index and {{index = tonumber(index), count = tonumber(count)}} or nil)
                if total > beforeTotal then
                    mark(
                        failed > beforeFailed and "E"
                        or passed > beforePassed and "."
                        or notExecutedCount > beforeNotExecuted and "N"
                        or "S"
                    )
                end
            end
            restoreLane()
        end
    end
end

if queueDir then
    takeWork()
else
    for _, suiteInfo in ipairs(suites) do
        -- Named before it is run, so that a worker which dies mid-suite says
        -- which one. A report arrives only when a shard finishes, so a killed
        -- worker sends nothing and every suite it was given reads as `<unrun>`,
        -- including the ones it had already passed -- the crash is somewhere in a
        -- lane of dozens with nothing to say where. This goes to standard error,
        -- which for a worker is the file the parent keeps for exactly this
        -- question, and is marked so the parent can take the last one and leave
        -- the rest out of what it prints.
        if workerReportPath or sharedProgressStream then
            io.stderr:write("__suite__:", suiteInfo.name, "\n")
        end
        runSuite(suiteInfo, wanted and wanted[suiteInfo.name] or nil)
    end
end
if chosenCaseCount > 0 then
    local missing = {}
    for id in pairs(chosenCases) do
        if not seenCaseIds[id] then
            missing[#missing + 1] = id
        end
    end
    if #missing > 0 then
        table.sort(missing)
        io.stderr:write("nupp: no test case named " .. table.concat(missing, ", ") .. "\n")
        os.exit(2)
    end
end
local duration = now() - started
if sharded then
    -- Added to what this process ran rather than replacing it: the exclusive
    -- suites were run here, after the shards, and are already in `results`.
    for _, record in ipairs(sharded.results) do
        results[#results + 1] = record
    end
    for _, record in ipairs(sharded.suites) do
        suiteRecords[#suiteRecords + 1] = record
    end
    total = total + sharded.total
    passed = passed + sharded.passed
    skipped = skipped + sharded.skipped
    notExecutedCount = notExecutedCount + sharded.notExecuted
    failed = failed + sharded.failed
    table.sort(results, function(a, b)
        if a.suite ~= b.suite then
            return tostring(a.suite) < tostring(b.suite)
        end

        return tostring(a.name) < tostring(b.name)
    end)
end

-- Recorded by the parent after all lanes are collected, so the next run packs
-- from every suite rather than whichever queue one worker happened to claim.
-- A shard was handed its share and a slice ran part of a suite, so neither has
-- anything to say about what a whole suite costs. Any other run does, however
-- narrow its selection was, because what it measured is merged over what was
-- there rather than written in place of it.
if #shard == 0 and not queueDir then
    rememberTimings(suiteRecords, results)
end

if restoreAudit then
    restoreAudit()
end
if resultCache and not audit then
    pcall(resultCache.save, results, suiteRecords)
    for _, package in pairs(resultCache.packages) do
        if package.hit then
            cachedPackages = cachedPackages + 1
            for _, record in ipairs(package.hit.tests) do
                record.status = "cached"
                results[#results + 1] = record
                total, cachedCount = total + 1, cachedCount + 1
            end
            for _, row in ipairs(package.hit.suites) do
                row.status = "cached"
                suiteRecords[#suiteRecords + 1] = row
            end
        end
    end
end

-- Coverage-generated modules share one small global counter table.  The runner owns
-- the process boundary, so it is the right place to turn that in-memory table into a
-- shard the parent `nupp test --coverage` command can merge after the test process
-- exits.
if coverageFile and coverage then
    local json = testJson
    local merged = {}
    local previous = io.open(coverageFile, "rb")
    if previous then
        local text = previous:read("*a")
        previous:close()
        local ok, old = pcall(json.decode, text)
        if ok and type(old) == "table" and type(old.hits) == "table" then
            merged = old.hits
        end
    end
    for path, counters in pairs(coverage.hits) do
        local into = merged[path] or {}
        merged[path] = into
        for id, count in pairs(counters) do
            into[id] = (into[id] or 0) + count
        end
    end
    local f, coverageErr = io.open(coverageFile, "wb")
    if not f then
        io.stderr:write("nupp: cannot write coverage data: " .. tostring(coverageErr) .. "\n")
    else
        f:write(json.encode({hits = merged}) .. "\n")
        f:close()
    end
end

if progressWidth ~= 0 then
    progressWrite("\n")
end

table.sort(suiteRecords, function(a, b)
    local left, right = tonumber(a.durationMs) or 0, tonumber(b.durationMs) or 0
    if left ~= right then
        return left > right
    end

    return tostring(a.suite) < tostring(b.suite)
end)

local metricTotalsByKey = {}
for _, record in ipairs(results) do
    for _, metric in ipairs(record.status ~= "cached" and record.metrics or {}) do
        local key = metric.name .. "\0" .. (metric.unit or "")
        local totalMetric = metricTotalsByKey[key]
        if totalMetric == nil then
            totalMetric = {name = metric.name, value = 0, unit = metric.unit}
            metricTotalsByKey[key] = totalMetric
        end
        totalMetric.value = totalMetric.value + metric.value
    end
end
local metricTotals = {}
for _, metric in pairs(metricTotalsByKey) do
    metricTotals[#metricTotals + 1] = metric
end
table.sort(metricTotals, function(a, b)
    return a.name .. "\0" .. (a.unit or "") < b.name .. "\0" .. (b.unit or "")
end)

--- Where the run's time went, in the two units a person can act on.
---
--- Wall clock is what was waited for; work is what was spent, added up across the
--- shards. The distance between them is the parallelism actually achieved, and
--- the longest single shard is the floor no amount of extra shards moves -- which
--- is why the shard line reports the busiest one rather than only the average.
local function timingReport()
    local out = {}

    local function say(text)
        out[#out + 1] = text
    end

    -- Seconds once there are seconds to report, milliseconds while there are not.
    -- Most suites are under a second and a column of `0.0s` says nothing about
    -- which of them is a hundred times the others.
    local function seconds(ms)
        ms = tonumber(ms) or 0
        if ms < 1000 then
            return ("%.0fms"):format(ms)
        end

        return ("%.1fs"):format(ms / 1000)
    end

    local work = 0
    for _, record in ipairs(suiteRecords) do
        if record.status ~= "cached" then
            work = work + (tonumber(record.durationMs) or 0)
        end
    end
    local packages = {}
    for _, record in ipairs(suiteRecords) do
        local packageName = record.package
            or (byName[record.suite] and byName[record.suite].path:match("^(.*)/"))
            or "."
        packages[packageName] = (packages[packageName] or 0) + (tonumber(record.durationMs) or 0)
    end
    for name, elapsed in pairs(packages) do
        if elapsed > 60000 then
            say(("  package %s exceeds 60s of suite work (%s)\n"):format(name, seconds(elapsed)))
        end
    end
    local headline = (
        "\n%s %s wall, %s of suite work"
    ):format(paint("1;36", "Timing:"), seconds(duration), seconds(work))
    -- Process-global work runs first, then the Nupp queue with shell workers
    -- joining its tail. Keep those three costs separate in the report.
    local byExecutionLane = {isolated = {}, shared = {}, shell = {},}
    for _, entry in ipairs(sharded and sharded.shards or {}) do
        local executionLane = entry.executionLane or (entry.alone and "isolated" or "shared")
        local entries = byExecutionLane[executionLane]
        entries[#entries + 1] = entry
    end

    local function phase(label, entries, prediction)
        if #entries == 0 then
            return
        end
        local busiest, idlest, spent = 0, math.huge, 0
        for _, entry in ipairs(entries) do
            local ms = tonumber(entry.durationMs) or 0
            spent = spent + ms
            if ms > busiest then
                busiest = ms
            end
            if ms < idlest then
                idlest = ms
            end
        end
        headline = headline .. (
            "\n  %d %s: busiest %s, idlest %s, mean %s"
        ):format(#entries, label, seconds(busiest), seconds(idlest), seconds(spent / #entries))
        -- The busiest lane is the phase's critical path. Beside it, what the
        -- packer predicted from the last run's timings: close together means the
        -- plan was right and the phase is as short as this much work gets, and
        -- far apart means either the timings are stale or one lane was starved.
        if prediction then
            headline = headline .. (
                ", predicted %s from %s over %d lanes, heaviest piece %s"
            ):format(
                seconds(prediction.floor),
                seconds(prediction.planned),
                prediction.lanes,
                seconds(prediction.heaviest)
            )
        end
    end

    phase("isolated process workers", byExecutionLane.isolated, predictions.isolated)
    phase("Nupp worker shards", byExecutionLane.shared, predictions.shared)
    phase("shell process workers", byExecutionLane.shell, predictions.shell)
    say(headline .. "\n")

    local shown = 0
    say(
        "\n" .. paint(
            "1;36",
            ("  %-27s %8s %8s %8s %8s %6s"):format("slowest suites", "wall", "load", "hooks", "cases", "tests")
        ) .. "\n"
    )
    for _, record in ipairs(suiteRecords) do
        if shown >= timingRows then
            say(("  %-27s (%d more)\n"):format("", #suiteRecords - shown))
            break
        end
        shown = shown + 1
        say(
            (
                "  %-27s %8s %8s %8s %8s %6d\n"
            ):format(
                tostring(record.suite):sub(1, 27),
                seconds(record.durationMs),
                seconds(record.loadMs),
                seconds(record.hooksMs),
                seconds(record.casesMs),
                tonumber(record.tests) or 0
            )
        )
    end

    local slowest = {}
    for _, record in ipairs(results) do
        slowest[#slowest + 1] = record
    end
    table.sort(slowest, function(a, b)
        local left, right = tonumber(a.durationMs) or 0, tonumber(b.durationMs) or 0
        if left ~= right then
            return left > right
        end

        return tostring(a.suite) .. tostring(a.name) < tostring(b.suite) .. tostring(b.name)
    end)
    shown = 0
    say("\n" .. paint("1;36", ("  %-53s %8s"):format("slowest tests", "wall")) .. "\n")
    for _, record in ipairs(slowest) do
        if shown >= timingRows then
            say(("  %-53s (%d more)\n"):format("", #slowest - shown))
            break
        end
        shown = shown + 1
        local label = ("%s / %s"):format(tostring(record.suite), tostring(record.name))
        say(("  %-53s %8s\n"):format(label:sub(1, 53), seconds(record.durationMs)))
    end

    return table.concat(out)
end

--- The triage record's disposition of each suite (tests/triage.nupp), which
--- decides which over-budget suites fail.
local function triageDispositions()
    local file, problem = io.open(dir .. "/triage.nupp", "rb")
    if not file then
        return nil, problem
    end
    local text = file:read("*a") or ""
    file:close()

    return budgetPolicy.dispositions(text)
end

-- Budgets are judged where the whole run is known: not in a shard, a queue
-- worker or a runner another one embeds.
local overBudget = {}
if budgetPolicy and #shard == 0 and not queueDir and not embedded then
    overBudget = budgetPolicy.over(suiteRecords, laneOfName)
    if #overBudget > 0 and budgetPolicy.enforced(os.getenv) then
        local dispositions, problem = triageDispositions()
        local failing = dispositions and budgetPolicy.failing(overBudget, function(suite)
            return dispositions[suite]
        end) or {{suite = "nupp", problem = problem}}
        for _, entry in ipairs(failing) do
            local message = entry.problem
                and ("cannot read the triage record to judge budgets: %s"):format(entry.problem)
                or (
                    "its cases took %.1fs, more than %d%% over its %ds budget (tests/budgets.lua)"
                ):format(
                    entry.casesMs / 1000,
                    math.floor(budgetPolicy.SLACK * 100 + 0.5),
                    math.floor(entry.budgetMs / 1000 + 0.5)
                )
            results[
                #results + 1
            ] = {
                id = entry.suite .. "/<budget>",
                suite = entry.suite,
                name = "<budget>",
                status = "failed",
                durationMs = 0,
                failure = {message = message},
            }
            total, failed = total + 1, failed + 1
        end
    end
end

--- The suites over budget, as many of each kind as the timing report shows: the
--- ones over a budget they declare, the furthest over first, then the slowest of
--- those over their lane's default, which fail nothing.
local function budgetReport()
    local out = {("\n%d suites over budget (nupp test --budgets lists every budget)\n"):format(#overBudget)}

    local function rows(entries)
        for index, entry in ipairs(entries) do
            if index > timingRows then
                out[#out + 1] = ("  %-36s (%d more)\n"):format("", #entries - timingRows)
                break
            end
            out[
                #out + 1
            ] = (
                "  %-36s %7.1fs of %ds\n"
            ):format(entry.suite, entry.ms / 1000, math.floor(entry.budgetMs / 1000 + 0.5))
        end
    end

    local declared = {}
    for _, entry in ipairs(overBudget) do
        if entry.declared then
            declared[#declared + 1] = entry
        end
    end
    rows(declared)
    local undeclared = budgetPolicy.undeclared(overBudget)
    if #undeclared > 0 then
        out[#out + 1] = ("%d of them declare no budget, the slowest first\n"):format(#undeclared)
        rows(undeclared)
    end

    return table.concat(out)
end

local report = {
    ok = failed == 0,
    total = total,
    passed = passed,
    cached = cachedCount,
    cachedPackages = cachedPackages,
    skipped = skipped,
    notExecuted = notExecutedCount,
    failed = failed,
    durationMs = duration,
    tests = results,
    metrics = metricTotals,
    suites = suiteRecords,
    shards = sharded and sharded.shards or {},
    claimed = #claimed > 0 and claimed or nil
}

if embedded then
    cleanupTempNames()
    return report
elseif asJson then
    local json = testJson
    utf8Strings(results)
    local document = json.encode({
        schemaVersion = REPORT_SCHEMA_VERSION,
        ok = report.ok,
        total = total,
        passed = passed,
        cached = cachedCount,
        cachedPackages = cachedPackages,
        skipped = skipped,
        notExecuted = notExecutedCount,
        failed = failed,
        durationMs = duration,
        tests = json.asArray(results),
        metrics = json.asArray(metricTotals),
        suites = json.asArray(suiteRecords),
        shards = json.asArray(sharded and sharded.shards or {}),
        -- What the packer said each phase could not finish under, beside
        -- what it did. A phase far above its prediction was packed from
        -- stale timings or starved a lane; one at its prediction is as
        -- short as that much work gets, and only less work shortens it.
        prediction = (predictions.isolated or predictions.shared or predictions.shell)
        and {processIsolated = predictions.isolated, shared = predictions.shared, shell = predictions.shell,}
        or nil,
        -- What this process took off a queue, which is how the parent tells work
        -- that ran from work whose worker died holding it. A run that was not
        -- handed a queue took nothing, and says nothing.
        claimed = #claimed > 0 and json.asArray(claimed) or nil
    }) .. "\n"
    if workerReportPath then
        writeWorkerArtifact(workerReportPath, document)
    else
        io.write(document)
    end
else
    if failed > 0 then
        io.write("\n" .. paint("1;31", "Failures:") .. "\n")
        for _, record in ipairs(results) do
            if record.status == "failed" then
                local label = ("%s / %s"):format(record.suite, record.name)
                io.write(
                    (
                        "\n  %s\n      %s\n"
                    ):format(paint("1;31", label), indentContinuation(failureText(record), "      "))
                )
                io.write(captured(record))
            end
        end
    end
    local summary = notExecutedCount > 0
        and (
            "%d tests, %d passed, %d skipped, %d not executed, %d failed (%.1fms)"
        ):format(total, passed, skipped, notExecutedCount, failed, duration)
        or ("%d tests, %d passed, %d skipped, %d failed (%.1fms)"):format(total, passed, skipped, failed, duration)
    if cachedCount > 0 then
        summary = summary .. (", %d cached (%d packages)"):format(cachedCount, cachedPackages)
    end
    io.write("\n" .. paint(failed == 0 and "1;32" or "1;31", summary) .. "\n")
    if timingRows > 0 and #suiteRecords > 0 then
        io.write(timingReport())
    end
    if timingRows > 0 and #overBudget > 0 then
        io.write(budgetReport())
    end
end
-- A run that discovered nothing is a broken run, not a passing one. Reported
-- only where the whole selection is known: a shard child is handed its share of
-- the work, and a slice of a suite that carries lifecycle hooks is legitimately
-- empty because slice zero took every case.
if #shard == 0 and not queueDir and total == 0 then
    io.stderr:write("nupp: no tests were discovered\n")
    os.exit(1)
end

os.exit(failed == 0 and 0 or 1)
