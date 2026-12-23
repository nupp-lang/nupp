-- Execute contract fixtures against one real project environment. The compiler
-- and its library modules stay warm; project modules keep a per-case lifetime.
local compile = require("nupp.tools.cli.compile")
local envmod = require("nupp.compiler.project.env")

local regex = require("regex")
local ABSOLUTEPATTERN = regex.compile([=[^[A-Za-z]:[/\\]]=])

local M = {}

function M.open(root)
    local env

    local function environment()
        env = env or envmod.new(root)
        return env
    end

    local project = {}

    local function absolute(path)
        if path:startswith("/") or ABSOLUTEPATTERN:test(path) then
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

    function project.run(file, capturePrint)
        local calls = rawget(_G, "__NUPP_TEST_HOST_CALLS")
        if not capturePrint and calls and calls.chdir then
            -- On the native core, as `nupp run` does it (nupp.tools.cli.run):
            -- the core's chunk compiler, on this project's environment, compiles
            -- the program, and loading the chunk runs it; what it requires the
            -- core's own `require` compiles in the same environment. One
            -- environment for every fixture keeps the library checked once.
            local compiler = require("nupp.compiler.vm.corechunk")
            -- Put back afterwards: the environment also names the roots this
            -- process's `require` finds module sources under, and a suite that
            -- runs after this one in the same worker needs the runner's.
            local previous = compiler.environmentInUse()
            compiler.useEnvironment(environment())
            local path = absolute(file)
            -- From the project's directory, as the process ran.
            -- Not in a shared-lane worker: the working directory is the process's,
            -- and other suites' threads run in it.
            local fs = require("nupp.compiler.fs")
            local before = rawget(_G, "__NUPP_TEST_CAPTURE") == nil
                and assert(require("io.internal.path").cwd()):tostring()
                or nil
            if before then
                assert(calls.chdir(root) == 0, "cannot enter " .. root)
                fs.forgetWorkingDirectory()
            end
            local ok, problem = pcall(function()
                local chunk
                if file:endswith(".nupp") then
                    local text = assert(require("nupp.compiler.fs").readFile(path))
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
            end)
            compiler.useEnvironment(previous)
            if before then
                calls.chdir(before)
                fs.forgetWorkingDirectory()
            end
            for name in pairs(package.loaded) do
                if name:startswith("contract.") or name:startswith("example.") or name == "main" then
                    package.loaded[name] = nil
                end
            end
            assert(ok, problem)

            return ""
        end
        -- A native fixture runs through the CLI in its own project.
        -- A child also captures prints that go directly to the runtime.
        local executable = require("helpers.paths").absoluteTests .. "/../bin/nupp"
        local status, output = require("nupp.compiler.process").capture({executable, "run", absolute(file)}, {
            cwd = root
        })
        assert(status == 0, output)

        return capturePrint and output or ""
    end

    return project
end

return M
