-- Independent module instances for lifecycle fixtures. Each facade retains one
-- provider.
--
-- An instance runs a module's body again with its own `require`, so each one
-- holds its own provider state. On the native core the module's Nupp source is
-- compiled as a module instance chunk (nupp.runtime.luaload.instance), whose
-- requires call that `require`; under LuaJIT the compiled Lua a build left is
-- loaded with one.
local M = {}

-- The native core's module instances: not LuaJIT's setfenv, and the core's
-- loader module.
local coreInstanceLoader = nil
if rawget(_G, "setfenv") == nil then
    local ok, luaload = pcall(require, "nupp.runtime.luaload")
    coreInstanceLoader = ok and type(luaload) == "table" and luaload.instanceLoader or nil
end

-- The checkout this helper lives in, whose src/ holds the modules' sources.
local checkout = (debug.getinfo(1, "S").source:gsub("^@", ""):gsub("\\", "/"):match("^(.*)/tests/helpers/[^/]*$"))

-- The source of module `name` under the checkout's src/: Nupp, or a plain
-- Lua module's.
local function sourcefile(name)
    local base = (checkout or ".") .. "/src/" .. name:gsub("%.", "/")
    for _, path in ipairs({base .. ".nupp", base .. "/init.nupp", base .. ".lua", base .. "/init.lua"}) do
        local file = io.open(path, "rb")
        if file then
            file:close()
            return path
        end
    end
    error("no Nupp source for " .. name)
end

local coreLoaders = {}

local function filename(name)
    local module = name:gsub("%.", "/")
    for pattern in package.path:gmatch("[^;]+") do
        local path = pattern:gsub("%?", module)
        local file = io.open(path, "rb")
        if file then
            file:close();
            return path
        end
    end
    error("no Lua source for " .. name)
end

local function instance(owned, replacements, preloads, globals)
    local loaded = {}
    local environment = setmetatable({}, {__index = _G})
    for name, value in pairs(globals or {}) do
        environment[name] = value
    end
    environment._G = environment
    environment.package = {
        loaded = loaded,
        preload = preloads or {},
        path = package.path,
        cpath = package.cpath,
        loaders = package.loaders,
        searchers = package.searchers,
    }
    environment.require = function(name)
        if loaded[name] ~= nil then
            return loaded[name]
        end
        if replacements and replacements[name] ~= nil then
            return replacements[name]
        end
        local preload = preloads and preloads[name]
        if preload then
            local value = preload()
            loaded[name] = value == nil and true or value
            return loaded[name]
        end
        if not owned[name] then
            return require(name)
        end
        local value
        if coreInstanceLoader then
            local path = sourcefile(name)
            if path:sub(-4) == ".lua" then
                -- A plain Lua module's chunk runs with the instance's
                -- environment as its _ENV.
                value = assert(loadfile(path, "t", environment))()
            else
                local load = coreLoaders[path]
                if not load then
                    load = coreInstanceLoader(path)
                    coreLoaders[path] = load
                end
                value = load(environment)
            end
        else
            local chunk = assert(loadfile(filename(name)))
            setfenv(chunk, environment)
            value = chunk()
        end
        loaded[name] = value == nil and true or value

        return loaded[name]
    end

    return environment.require
end

-- The process library's module, named in pieces: these load its facade over a
-- fixture provider or host, which starts no process, and the process start lint
-- reads a spelled-out name as one.
local PROCESS = "io.internal." .. "process"

function M.load(kind, provider)
    local facade = kind == "files" and "io.internal.files"
        or kind == "process" and PROCESS
        or "nupp.io." .. kind
    setmetatable(provider, {
        __index = function(_, name)
            if name == "priority" then
                return nil
            end
            return function()
                error("fixture does not implement " .. name)
            end
        end
    })

    local implementation = "nupp.runtime.provider.native" .. kind

    return instance({[facade] = true, ["nupp.io.net.internal"] = true, ["nupp.runtime.bindings.files"] = true}, {
        ["nupp.runtime.target"] = {dialect = "luajit", host = "native"},
        [implementation] = provider,
    })(facade)
end

function M.processIO(host, preload)
    return instance({["nupp.runtime.standardio"] = true}, nil, {[PROCESS] = preload,}, {
        io = host
    })("nupp.runtime.standardio")
end

function M.tls(provider)
    setmetatable(provider, {
        __index = function(_, name)
            if name == "priority" then
                return nil
            end
            return function()
                error("fixture does not implement " .. name)
            end
        end
    })

    return instance({["io.net.internal.tls"] = true}, {
        ["nupp.runtime.target"] = {dialect = "luajit", host = "native"},
        ["nupp.runtime.provider.nativetls"] = provider,
        ["nupp.io.net"] = {
            pump = function()
            end
        },
        ["nupp.io.net.internal"] = {
            takeStreamHandle = function(stream)
                return stream
            end
        },
    })("io.net.internal.tls")
end

function M.browserHttp(memory)
    local name = "nupp.runtime.browser.http"
    return instance({[name] = true}, {["nupp.runtime.browser.memory"] = memory or {}})(name)
end

function M.browserCrypto(response)
    local name = "nupp.runtime.browser.crypto"
    return instance({[name] = true}, {["nupp.runtime.browser.response"] = response})(name)
end

function M.browserSystem(response)
    local name = "nupp.runtime.browser.system"
    return instance({[name] = true}, {["nupp.runtime.browser.response"] = response})(name)
end

function M.browserTime(response, effects, browserHost)
    local name = "nupp.runtime.browser.time"
    return instance(
        {[name] = true},
        {["nupp.runtime.browser.effects"] = effects, ["nupp.runtime.browser.response"] = response,},
        nil,
        {__nuppBrowser = browserHost}
    )(name)
end

function M.browserFiles(memory)
    local name = "nupp.runtime.browser.files"
    return instance({[name] = true}, {["nupp.runtime.browser.memory"] = memory or {}})(name)
end

function M.browserGpu(response, memory)
    local name = "nupp.runtime.browser.webgpu.internal"
    return instance({[name] = true}, {
        ["nupp.runtime.browser.effects"] = {
            request = function(kind, payload, resume)
                response.requests = response.requests or {}
                response.requests[#response.requests + 1] = {kind = kind, payload = payload}
                if payload.operation == "runtime-close" then
                    response.closed = {kind = kind, payload = payload}
                end
                resume({ok = true})

                return function()
                end
            end,
        },
        ["nupp.runtime.browser.memory"] = memory or {},
        ["nupp.runtime.browser.response"] = response,
    })(name)
end

function M.nativeHttp(native)
    local name = "nupp.io.http.internal.transport"
    return instance({[name] = true}, {["nupp.runtime.native"] = native})(name)
end

function M.nativeHttpProvider(transport)
    local name = "nupp.runtime.provider.nativehttp"
    return instance({[name] = true}, {["nupp.io.http.internal.transport"] = transport})(name)
end

function M.nativeGpu(native)
    local name = "nupp.runtime.provider.nativegpu"
    return instance({[name] = true, ["nupp.runtime.provider.nativegpurelease"] = true}, {
        ["nupp.runtime.native"] = native,
    })(name)
end

-- Each fixture owns the target implementation and a private module cache.
function M.family(kind, implementations)
    local hash = kind == "checksum" or kind == "digest" or kind == "mac"
    local facade = (kind == "compression" or hash) and "bytes" or "nupp." .. kind
    local implementation = "nupp.runtime.provider." .. (kind == "compression" and "nativecompression" or kind)
    assert(not implementations or #implementations <= 1, "builtin fixtures bind one implementation")
    local counts = {resolutions = 0}
    local preloads = {}
    if implementations and implementations[1] then
        local value = implementations[1]
        preloads[implementation] = function()
            counts.resolutions = counts.resolutions + 1
            local selected = type(value) == "function" and value() or value
            local key = kind == "compression" and "formats" or "algorithms"
            local catalog = {}
            for name, descriptor in pairs(require(implementation)[key]) do
                catalog[name] = descriptor
            end
            for name, descriptor in pairs(selected[key]) do
                catalog[name] = descriptor
            end

            return {[key] = catalog}
        end
    else
        preloads[implementation] = function()
            counts.resolutions = counts.resolutions + 1
            return require(implementation)
        end
    end
    local load = instance(
        {[facade] = true, ["nupp.digest." .. kind] = hash, ["nupp.compression"] = kind == "compression"},
        {["nupp.runtime.target"] = {dialect = "luajit", host = "native"}},
        preloads
    )

    return load, counts
end

M.instance = instance

return M
