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
-- The working directory and the variables belong to the process, so a suite
-- that runs commands here needs a process of its own: the runner gives a suite
-- that loads this helper, or one built on it, a process worker rather than the
-- shared lane, whose workers share their process with other suites' threads.
local fs = require("nupp.compiler.fs")

local M = {}

-- What a command run here needs of the runner's host calls, by their POSIX
-- names on either host: the Windows C runtime's `_chdir`, `_putenv_s` (which an
-- empty value clears), `_dup`, `_dup2`, `_open` and `_close` stand in for them
-- there. Nil where the runner hands none.
local function host()
    local handed = rawget(_G, "__NUPP_TEST_HOST_CALLS")
    if type(handed) ~= "table" or handed._putenv_s == nil then
        return handed
    end

    return {
        chdir = handed._chdir,
        setenv = function(name, value)
            return handed._putenv_s(name, value)
        end,
        unsetenv = function(name)
            return handed._putenv_s(name, "")
        end,
        dup = handed._dup,
        dup2 = handed._dup2,
        open = handed._open,
        close = handed._close,
        fflush = handed.fflush,
        windows = true,
    }
end

local EXIT = {}

-- `open` flags for a file written from its start: write-only, create, truncate.
local writeFlags = nil

local function truncating(calls)
    if calls.windows then
        -- `_O_WRONLY | _O_CREAT | _O_TRUNC | _O_BINARY`.
        return 0x1 + 0x100 + 0x200 + 0x8000
    end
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
    local out = calls.open(outPath, truncating(calls), 384)
    local err = errPath and calls.open(errPath, truncating(calls), 384) or out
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

-- The host calls, once this is known to be a process the suite has to itself.
local function ownProcess()
    local calls = host()
    assert(
        type(calls) == "table" and calls.chdir and calls.setenv,
        "running a command in this process needs the runner's chdir and setenv host calls"
    )
    assert(
        rawget(_G, "__NUPP_TEST_CAPTURE") == nil,
        "a shared-lane worker shares its directory and variables with other suites: "
        .. "the runner gives a suite that loads helpers.incli a process worker"
    )

    return calls
end

-- Enters `cwd` with `env` set (`false` unsets a variable), as `cd DIR &&
-- NAME=V` would, and returns the function that puts both back.
local function enter(calls, cwd, env)
    cwd = cwd and fs.absolute(cwd) or nil
    local before = cwd and assert(require("io.internal.path").cwd()):tostring() or nil
    local restoreEnv = {}
    for name, value in pairs(env or {}) do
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

    return function()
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
    end
end

local function inProcess(argv, options)
    local calls = ownProcess()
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
    local leave = enter(calls, options.cwd, options.env)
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
            if not loadedBefore[name] and not name:match("^nupp%.") then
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
    leave()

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
    return inProcess(argv, options or {})
end

--- Calls `body` from `cwd` with `env` set, as `run` runs a command, and returns
--- what it returns; an error it raises is raised once both are put back.
function M.within(cwd, env, body)
    local leave = enter(ownProcess(), cwd, env)
    local results = table.pack(pcall(body))
    leave()
    if not results[1] then
        error(results[2], 0)
    end

    return table.unpack(results, 2, results.n)
end

--- Splits a command line as the tests here write one: words separated by
--- spaces, a word in single or double quotes kept whole, no escapes.
function M.words(line)
    local argv, index = {}, 1
    while true do
        index = line:find("%S", index)
        if index == nil then
            return argv
        end
        local word = ""
        while index <= #line and not line:sub(index, index):match("%s") do
            local char = line:sub(index, index)
            if char == "'" or char == '"' then
                local close = assert(line:find(char, index + 1, true), "unclosed quote in: " .. line)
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
