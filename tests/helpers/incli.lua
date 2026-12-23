-- A `nupp` command, run in this process.
--
-- `nupp.tools.main` is two lines around `nupp.tools.cli`: read the arguments,
-- exit with the status `cli.main` returns. A suite about what a command prints
-- and answers can call `cli.main` itself and skip starting a compiler, loading
-- it and checking the prelude again for every command. `run` does that from a
-- working directory and with environment settings, as `cd DIR && NAME=V nupp
-- ARGS` would, and gives back the status, what went to stdout, what went to
-- stderr, and both in the order they were written.
--
-- Everything it changes it puts back: the output functions, `os.exit`, the
-- working directory and the variables. A command that calls `os.exit` ends the
-- call with that status. One that raises ends it as an uncaught error ends a
-- process: status 1, the message on stderr.
--
-- Where this process cannot change its working directory (the runner's host
-- calls have no `chdir`, as on Windows, or the suite runs in a shared-lane
-- worker beside other suites), the command runs as a process instead,
-- on the compiler pair `helpers.nuppcommand` names, with the same answer.
local fs = require("nupp.compiler.fs")
local nuppcommand = require("helpers.nuppcommand")

local regex = require("regex")
local CODEPATTERN = regex.compile([=[([0-9]+)[[:space:]]*$]=])
local INDEXPATTERN = regex.compile([=[[^[:space:]]]=])
local SPACEPATTERN = regex.compile([=[[[:space:]]]=])

local M = {}

local function host()
    return rawget(_G, "__NUPP_TEST_HOST_CALLS")
end

local function quote(text)
    return "'" .. tostring(text):replace("'", "'\\''") .. "'"
end

local EXIT = {}

-- `open` flags for a file written from its start: write-only, create, truncate.
local writeFlags = nil

local function truncating()
    if writeFlags == nil then
        local darwin = io.open("/System/Library/CoreServices/SystemVersion.plist", "rb")
        if darwin then
            darwin:close()
        end
        writeFlags = 1 + (darwin and 0x200 or 0x40) + (darwin and 0x400 or 0x200)
    end

    return writeFlags
end

local function slurp(path)
    local file = io.open(path, "rb")
    local text = file and file:read("*a") or ""
    if file then
        file:close()
    end
    os.remove(path)

    return text
end

-- Points descriptors 1 and 2 at files until the returned function is called,
-- which puts them back and answers what was written to each. `merge` sends
-- both to one file, as `2>&1` does, and answers it for both.
local function redirect(calls, merge)
    local function flush()
        io.stdout:flush()
        io.stderr:flush()
        calls.fflush(nil)
    end

    local outPath, errPath = os.tmpname(), not merge and os.tmpname() or nil
    flush()
    local savedOut, savedErr = calls.dup(1), calls.dup(2)
    local out = calls.open(outPath, truncating(), 384)
    local err = errPath and calls.open(errPath, truncating(), 384) or out
    assert(savedOut >= 0 and savedErr >= 0 and out >= 0 and err >= 0, "cannot capture command output")
    assert(calls.dup2(out, 1) >= 0 and calls.dup2(err, 2) >= 0, "cannot redirect command output")
    calls.close(out)
    if err ~= out then
        calls.close(err)
    end

    return function()
        flush()
        assert(calls.dup2(savedOut, 1) >= 0 and calls.dup2(savedErr, 2) >= 0, "cannot restore command output")
        calls.close(savedOut)
        calls.close(savedErr)
        local outText = slurp(outPath)

        return outText, errPath and slurp(errPath) or outText
    end
end

local function inProcess(argv, options)
    local calls = host()
    local chunks, out, err = {}, {}, {}

    local function sink(list)
        local stream = {}
        function stream:write(...)
            for index = 1, select("#", ...) do
                local text = tostring((select(index, ...)))
                list[#list + 1] = text
                chunks[#chunks + 1] = text
            end

            return self
        end

        function stream:flush()
            return self
        end

        function stream:setvbuf()
            return true
        end

        function stream:close()
            return true
        end

        return stream
    end

    local stdout, stderr = sink(out), sink(err)
    local saved = {
        write = io.write,
        print = print,
        stdout = io.stdout,
        stderr = io.stderr,
        exit = os.exit,
        output = io.output,
    }
    local cwd = options.cwd and fs.absolute(options.cwd) or nil
    local before = cwd and assert(require("io.internal.path").cwd()):tostring() or nil
    local restoreEnv = {}
    for name, value in pairs(options.env or {}) do
        restoreEnv[name] = os.getenv(name) or false
        if value == false then
            calls.unsetenv(name)
        else
            calls.setenv(name, tostring(value), 1)
        end
    end
    if cwd then
        restoreEnv.PWD = os.getenv("PWD") or false
        assert(calls.chdir(cwd) == 0, "cannot enter " .. cwd)
        calls.setenv("PWD", cwd, 1)
        fs.forgetWorkingDirectory()
    end

    local restore = nil
    if options.descriptors then
        restore = redirect(calls, options.merge)
    else
        io.write = function(...)
            return stdout:write(...)
        end
        print = function(...)
            local parts = {}
            for index = 1, select("#", ...) do
                parts[index] = tostring((select(index, ...)))
            end
            stdout:write(table.concat(parts, "\t"), "\n")
        end
        io.stdout, io.stderr = stdout, stderr
        io.output = function(file)
            if file == nil then
                return stdout
            end
            return saved.output(file)
        end
    end
    os.exit = function(code)
        error({[EXIT] = code == true and 0 or code == false and 1 or tonumber(code) or 0}, 0)
    end

    -- A program `run` loads its modules into this process's `package.loaded`,
    -- where the next program of the same name would find them. A new process
    -- starts without them, so the program's own are let go afterwards; the
    -- compiler's (`nupp.*`) stay loaded.
    local loadedBefore = nil
    if argv[1] == "run" then
        loadedBefore = {}
        for name in pairs(package.loaded) do
            loadedBefore[name] = true
        end
    end

    -- `run` names the environment the core's chunk compiler checks in, which
    -- is also where this process's `require` finds module sources; put back.
    local carried, corechunk = pcall(require, "nupp.compiler.vm.corechunk")
    local chunkEnvironment = carried and corechunk.environmentInUse() or nil

    local cliMain = require("nupp.tools.cli").main
    local ok, result = pcall(cliMain, argv)
    if carried then
        corechunk.useEnvironment(chunkEnvironment)
    end
    if loadedBefore then
        for name in pairs(package.loaded) do
            if not loadedBefore[name] and not name:startswith("nupp.") then
                package.loaded[name] = nil
            end
        end
    end

    io.write, print, io.stdout, io.stderr = saved.write, saved.print, saved.stdout, saved.stderr
    io.output, os.exit = saved.output, saved.exit
    if restore then
        local outText, errText = restore()
        out[#out + 1], err[#err + 1] = outText, errText
        chunks[#chunks + 1] = options.merge and outText or (outText .. errText)
    end
    if cwd then
        calls.chdir(before)
        fs.forgetWorkingDirectory()
    end
    for name, value in pairs(restoreEnv) do
        if value == false then
            calls.unsetenv(name)
        else
            calls.setenv(name, value, 1)
        end
    end

    local code
    if ok then
        code = tonumber(result) or 0
    elseif type(result) == "table" and result[EXIT] then
        code = result[EXIT]
    else
        code = 1
        local text = tostring(result) .. "\n"
        err[#err + 1] = text
        chunks[#chunks + 1] = text
    end

    return code, table.concat(out), table.concat(err), table.concat(chunks)
end

local function asProcess(argv, options)
    local parts = {}
    if options.cwd then
        parts[#parts + 1] = "cd " .. quote(options.cwd) .. " &&"
    end
    for name, value in pairs(options.env or {}) do
        parts[#parts + 1] = value == false and ("unset " .. name .. ";") or (name .. "=" .. quote(value))
    end
    parts[#parts + 1] = nuppcommand.command
    for _, argument in ipairs(argv) do
        parts[#parts + 1] = quote(argument)
    end
    local base = os.tmpname()
    local command = table.concat(parts, " ")
    local errTarget = options.merge and "&1" or (" " .. quote(base .. ".err"))
    local pipe = assert(io.popen(("%s > %s 2>%s; echo $?"):format(command, quote(base .. ".out"), errTarget)))
    local code = tonumber(CODEPATTERN:find((pipe:read("*a")))?.:get(1))
    pipe:close()

    local out = slurp(base .. ".out")
    local err = options.merge and out or slurp(base .. ".err")
    os.remove(base)
    if options.merge then
        return code, out, err, out
    end
    -- shortcut: a process's two streams arrive separately, so `combined` is
    -- stdout then stderr rather than interleaved.

    return code, out, err, out .. err
end

--- Runs `nupp ARGV...` and returns status, stdout, stderr, and both streams.
--- `options.cwd` is the directory it runs from, `options.env` maps names to
--- values (`false` unsets one) for the duration of the call.
---
--- `options.descriptors` captures descriptors 1 and 2 rather than Lua's output
--- functions, for a command whose output does not pass through them: a program
--- `run` executes, which writes through the runtime, or a child it starts, which
--- inherits the descriptors. `options.merge` then writes both to one file, as
--- `2>&1` does, so the combined text keeps its order.
function M.run(argv, options)
    options = options or {}
    local calls = host()
    -- A shared-lane worker shares its process, so its working directory and
    -- environment, with other suites' threads: a command runs as a process there.
    if calls and calls.chdir and calls.setenv and rawget(_G, "__NUPP_TEST_CAPTURE") == nil then
        return inProcess(argv, options)
    end

    return asProcess(argv, options)
end

--- Splits a command line as the tests here write one: words separated by
--- spaces, a word in single or double quotes kept whole, no escapes.
function M.words(line)
    local argv, index = {}, 1
    while true do
        index = INDEXPATTERN:find(line, index)?.start
        if index == nil then
            return argv
        end
        local word = ""
        while index <= #line and not SPACEPATTERN:test(line:sub(index, index)) do
            local char = line:sub(index, index)
            if char == "'" or char == '"' then
                local close = assert(line:index(char, index + 1), "unclosed quote in: " .. line)
                word = word .. line:sub(index + 1, close - 1)
                index = close + 1
            else
                word = word .. char
                index = index + 1
            end
        end
        argv[#argv + 1] = word
    end
end

return M
