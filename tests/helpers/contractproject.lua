-- Execute contract fixtures against one real project environment. The compiler
-- and its library modules stay warm; project modules keep a per-case lifetime.
local compile = require("nupp.tools.cli.compile")
local envmod = require("nupp.compiler.project.env")

local M = {}

function M.open(root)
    local env

    local function environment()
        env = env or envmod.new(root)
        return env
    end

    local project = {}

    local function absolute(path)
        if path:match("^/") or path:match("^%a:[/\\]") then
            return path
        end
        return root .. "/" .. path
    end

    function project.check(files)
        local diagnostics, ok = {}, true
        for _, file in ipairs(files) do
            local result = compile.check(absolute(file), environment(), {}, diagnostics)
            ok = result ~= nil and ok
        end

        return ok, require("nupp.tools.cli.report").diagnosticValues(diagnostics)
    end

    -- What the program printed, when `capturePrint` asks: Lua's output
    -- functions point at a buffer while it runs, as `helpers.incli` points them
    -- for a command.
    local function capturing(body)
        local printed = {}

        local function append(...)
            for index = 1, select("#", ...) do
                printed[#printed + 1] = tostring((select(index, ...)))
            end
        end

        local sink = {}
        function sink:write(...)
            append(...)

            return self
        end

        function sink:flush()
            return self
        end

        function sink:setvbuf()
            return true
        end

        local saved = {print = print, write = io.write, stdout = io.stdout}
        print = function(...)
            local parts = {}
            for index = 1, select("#", ...) do
                parts[index] = tostring((select(index, ...)))
            end
            append(table.concat(parts, "\t"), "\n")
        end
        io.write = function(...)
            append(...)

            return sink
        end
        io.stdout = sink
        local ok, problem = pcall(body)
        print, io.write, io.stdout = saved.print, saved.write, saved.stdout
        assert(ok, problem)

        return table.concat(printed)
    end

    function project.run(file, capturePrint)
        -- On the native core, as `nupp run` does it (nupp.tools.cli.run): the
        -- core's chunk compiler, on this project's environment, compiles the
        -- program, and loading the chunk runs it; what it requires the core's
        -- own `require` compiles in the same environment. One environment for
        -- every fixture keeps the library checked once.
        local compiler = require("nupp.compiler.vm.corechunk")
        -- Put back afterwards: the environment also names the roots this
        -- process's `require` finds module sources under, and a suite that
        -- runs after this one in the same worker needs the runner's.
        local previous = compiler.environmentInUse()
        compiler.useEnvironment(environment())
        local path = absolute(file)
        -- From the project's directory, as the process ran, where this process
        -- may change its own. Not in a shared-lane worker: the working
        -- directory is the process's, and other suites' threads run in it.
        local calls = rawget(_G, "__NUPP_TEST_HOST_CALLS")
        local fs = require("nupp.compiler.fs")
        local before = type(calls) == "table"
            and calls.chdir
            and rawget(_G, "__NUPP_TEST_CAPTURE") == nil
            and assert(require("io.internal.path").cwd()):tostring()
            or nil
        if before then
            assert(calls.chdir(root) == 0, "cannot enter " .. root)
            fs.forgetWorkingDirectory()
        end

        local function execute()
            local chunk
            if file:match("%.nupp$") then
                local text = assert(fs.readFile(path))
                local bytes, why = compiler.compileProgram(text, path, "@" .. path, "main", true)
                if bytes == nil then
                    error(file .. " does not compile: " .. tostring(why), 0)
                end
                -- On the core, loading a program chunk is running it.
                chunk = function()
                    local _, failure = load(bytes, "@" .. path, "b")
                    if failure ~= nil then
                        error(failure, 0)
                    end
                end
            else
                chunk = assert(loadfile(path))
            end
            chunk()
        end

        local ok, output = pcall(
            capturePrint and capturing or function(body)
                body()

                return ""
            end,
            execute
        )
        compiler.useEnvironment(previous)
        if before then
            calls.chdir(before)
            fs.forgetWorkingDirectory()
        end
        for name in pairs(package.loaded) do
            if name:match("^contract%.") or name:match("^example%.") or name == "main" then
                package.loaded[name] = nil
            end
        end
        assert(ok, output)

        return output
    end

    return project
end

return M
