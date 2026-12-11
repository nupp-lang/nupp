local testAssert = require("assert")
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local program = require("program")
local envMod = require("nupp.compiler.project.env")
local runtime = require("nupp.compiler.runtime")

local HERE = require("helpers.paths").tests
local cwdPipe = assert(io.popen("pwd"))
local currentDir = assert(cwdPipe:read("*l"))
cwdPipe:close()
local ROOT = HERE:sub(1, 1) == "/" and (HERE .. "/..") or (currentDir .. "/" .. HERE .. "/..")

local function readFile(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("*a")
    file:close()
    return text
end

local function writeFile(path, text)
    local parent = assert(path:match("^(.*)[/\\]"))
    assert(os.execute("mkdir -p '" .. parent .. "'") == 0)
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
end

local function withProject(files, callback)
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p '" .. dir .. "'") == 0)
    for path, text in pairs(files) do
        writeFile(dir .. "/" .. path, text)
    end
    local ok, result = pcall(callback, dir)
    os.execute("rm -rf '" .. dir .. "'")
    if not ok then
        error(result, 0)
    end

    return result
end

local function compile(path, env, name, source)
    local result = parser.parse(source or readFile(path), path)
    if #result.errors > 0 then
        return nil, "syntax errors"
    end
    local diags = check.check(result, path, env)
    if #diags > 0 then
        return nil, "type errors"
    end
    local ok, image = pcall(program.image, result, name, path)
    if not ok then
        return nil, "lowering errors: " .. tostring(image)
    end

    return image
end

-- The project loader, running what `compile` lowered as a VM image.
local function install(env, compiler)
    return runtime.install(env, compiler, nil, nil, function(image)
        return rawget(_G, "__nupp_load_image")(image)
    end)
end

local function projectEnv(dir)
    return envMod.new(dir, {config = {include = {"src"}}})
end

local M = {}

local function withCarriedModule(dir, compileModule, callback)
    local bundled = require("nupp.compiler.bundled")
    local original = bundled.source
    local previousLoaded = package.loaded.runtimecarried
    local previousPreload = package.preload.runtimecarried
    local previousPath = package.path
    local source = "return {value = 42}\n"
    local env = projectEnv(dir)
    env.bundledImplementation = function(name)
        return name == "runtimecarried" and "/runtimecarried.nupp" or nil
    end
    bundled.source = function(path)
        return path == "/runtimecarried.nupp" and source or original(path)
    end
    package.loaded.runtimecarried = nil
    package.preload.runtimecarried = nil
    local count = #package.loaders
    local removeLoader = install(env, compileModule)
    local ok, failure = pcall(callback, source)
    removeLoader()
    removeLoader()
    bundled.source = original
    package.loaded.runtimecarried = previousLoaded
    package.preload.runtimecarried = previousPreload
    package.path = previousPath
    testAssert.eq(#package.loaders, count, "both installed loaders are removed")
    if not ok then
        error(failure, 0)
    end
end

function M.cliRunLoadsACarriedRootWithoutACompiledLibrary()
    withProject({["main.nupp"] = 'local serde = require("serde")\nprint(type(serde))\n'}, function(dir)
        local process = require("nupp.compiler.process")
        local code, output = process.capture({ROOT .. "/bin/nupp", "run", "main.nupp"}, {cwd = dir})
        testAssert.eq(code, 0, output)
        testAssert.eq(output, "table\n", "the carried root executes")
    end)
end

function M.cliRunChecksCycleModulesAgainInEitherRequireOrder()
    withProject(
        {
            ["nupp.lua"] = 'return {include = {"src"}}\n',
            [
                "src/m.nupp"
            ] = [[
module m
const d = require("d")
export const K: integer = 7
export function f(): integer
    return K + d.one()
end
]],
            [
                "src/d.nupp"
            ] = [[
module d
export function one(): integer
    return 1
end
export function late(): integer
    const u: any = require("u")
    return u.g() as integer
end
]],
            ["src/u.nupp"] = [[
module u
const m = require("m")
export function g(): integer
    return m.K + m.f()
end
]],
            ["fails.nupp"] = 'local m = require("m")\nlocal u = require("u")\nprint("loaded", m.K, u.g())\n',
            ["loads.nupp"] = 'local u = require("u")\nlocal m = require("m")\nprint("loaded", m.K, u.g())\n',
        },
        function(dir)
            local process = require("nupp.compiler.process")
            for _, entry in ipairs({"fails.nupp", "loads.nupp"}) do
                local code, output = process.capture({ROOT .. "/bin/nupp", "run", entry}, {cwd = dir})
                testAssert.eq(code, 0, output)
                testAssert.eq(output, "loaded\t7\t15\n", entry)
            end
        end
    )
end

function M.cliRunLoadsStdlibFromALuaEntry()
    withProject(
        {["nupp.lua"] = "return { include = { 'src' } }\n", ["main.lua"] = [[

print(type(os.monotonic()))
]],},
        function(dir)
            local output = dir .. "/output.txt"
            local errors = dir .. "/errors.txt"
            local command = (
                "cd '%s' && '%s/bin/nupp' run main.lua " .. "> '%s' 2> '%s'"
            ):format(dir, ROOT, output, errors)
            local status = os.execute(command)
            testAssert.eq(status, 0, "nupp run stdlib exit status: " .. readFile(errors))
            testAssert.eq(readFile(output), "number\n", "nupp run stdlib output")
        end
    )
end

-- A plain module a program requires sees the same additions its entry would,
-- though the program itself names none of them.
function M.cliRunLoadsStdlibFromARequiredLuaModule()
    withProject(
        {
            ["nupp.lua"] = "return { include = { 'src' } }\n",
            ["main.nupp"] = [[
local clock = require("runtimeluaclock")
print(clock.kinds())
]],
            [
                "src/runtimeluaclock.lua"
            ] = [[
local M = {}
function M.kinds()
   return type(os.monotonic()) .. " " .. type(coroutine.scope)
end
return M
]],
        },
        function(dir)
            local output = dir .. "/output.txt"
            local errors = dir .. "/errors.txt"
            local command = (
                "cd '%s' && '%s/bin/nupp' run main.nupp " .. "> '%s' 2> '%s'"
            ):format(dir, ROOT, output, errors)
            local status = os.execute(command)
            testAssert.eq(status, 0, "nupp run required stdlib exit status: " .. readFile(errors))
            testAssert.eq(readFile(output), "number function\n", "nupp run required stdlib output")
        end
    )
end

-- tostring of a function once recursed in the VM until its stack overflowed.
function M.cliRunPrintsFunctionsAsTheirIdentity()
    withProject(
        {
            ["nupp.lua"] = "return { include = { 'src' } }\n",
            [
                "main.lua"
            ] = [[
print(tostring(print):match("^function: 0x") ~= nil, tostring(function() end):match("^function: 0x") ~= nil)
]],
        },
        function(dir)
            local output = dir .. "/output.txt"
            local errors = dir .. "/errors.txt"
            local command = (
                "cd '%s' && '%s/bin/nupp' run main.lua " .. "> '%s' 2> '%s'"
            ):format(dir, ROOT, output, errors)
            local status = os.execute(command)
            testAssert.eq(status, 0, "nupp run tostring exit status: " .. readFile(errors))
            testAssert.eq(readFile(output), "true\ttrue\n", "nupp run tostring output")
        end
    )
end

return M
]],
        },
        function(dir)
            local output = dir .. "/output.txt"
            local errors = dir .. "/errors.txt"
            local command = (
                "cd '%s' && '%s/bin/nupp' run main.nupp " .. "> '%s' 2> '%s'"
            ):format(dir, ROOT, output, errors)
            local status = os.execute(command)
            assert(status ~= 0, "a lying .lua dependency ran")
            local said = readFile(errors)
            assert(said:find("NUPP2002", 1, true), "the contract violation was not reported: " .. said)
            assert(
                said:find("error checking lua module 'runtimelyingcats'", 1, true),
                "the run was not refused for the dependency: " .. said
            )
            testAssert.eq(readFile(output), "", "the program ran anyway")
        end
    )
end

-- The loader compiles a dependency under the path the searcher found, which a root
-- of "." spelled "./src/...", while the check that loaded its types for the entry
-- had spelled it "src/...". Taken for two files, the module's interface was
-- declared twice into one type, and a record claiming it was then held to a self
-- binder the interface no longer carried.
function M.cliRunCompilesAModuleClaimingAnInterfaceItDeclares()
    withProject(
        {
            ["nupp.lua"] = "return { include = { 'src' } }\n",
            ["main.nupp"] = [[
local claims = require("runtimeclaims")
print(claims.make():label())
]],
            [
                "src/runtimeclaims.nupp"
            ] = [[
module runtimeclaims

export interface Labeled
    label: function(self): string
end

local record Impl is Labeled
    text: string
    function label(self): string
        return self.text
    end
end

export function make(): Labeled
    return Impl(text = "claimed")
end
]],
        },
        function(dir)
            local output = dir .. "/output.txt"
            local errors = dir .. "/errors.txt"
            local command = (
                "cd '%s' && '%s/bin/nupp' run main.nupp " .. "> '%s' 2> '%s'"
            ):format(dir, ROOT, output, errors)
            local status = os.execute(command)
            assert(status == 0, "the run was refused: " .. readFile(errors))
            testAssert.eq(readFile(output), "claimed\n", "the claiming module did not run")
        end
    )
end

function M.cliRunLoadsCrossModuleDeriveDependencies()
    withProject(
        {
            ["nupp.lua"] = "return { include = { 'src' } }\n",
            [
                "main.nupp"
            ] = [[
local models = require("runtime_derive_models")
@derive(types.debug)
local record Outer inner: models.Inner end
local value = Outer(inner = models.Inner())
print(value:debug())
local out = bytes.Buffer.create()
local writer = serde.json.Writer.of(out)
require("serde.json").writevalue(serde.binding(Outer), value, writer)
writer:close()
print(out:tostring())
]],
            [
                "src/runtime_derive_models.nupp"
            ] = [[
local models = {}
@derive(types.debug)
record models.Inner value: integer = 0 end
return models
]],
        },
        function(dir)
            package.loaded.runtime_derive_models = nil
            local output = dir .. "/output.txt"
            local errors = dir .. "/errors.txt"
            local command = (
                "cd '%s' && '%s/bin/nupp' run main.nupp " .. "> '%s' 2> '%s'"
            ):format(dir, ROOT, output, errors)
            local status = os.execute(command)
            package.loaded.runtime_derive_models = nil
            testAssert.eq(status, 0, "nupp run derive exit status: " .. readFile(errors))
            testAssert.eq(
                readFile(output),
                "Outer { inner = Inner { value = 0LL } }\n{\"inner\":{\"value\":0}}\n",
                "nupp run derive output"
            )
        end
    )
end

return M
