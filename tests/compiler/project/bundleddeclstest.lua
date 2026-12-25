local testAssert = require("assert")
-- The declarations shipped with the compiler have to survive the consumer's
-- opinions about its own source.
--
-- `loadBundled` discards a declaration that produces any diagnostic, and
-- strictness was inherited from the project's manifest -- so `strict = true`, which
-- is the setting a careful project turns on, made every consumer re-judge nupp's
-- own declarations under a rule they were not written to. Foreign declarations
-- can legitimately accept any; strict consumers must still receive their types.
local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local envMod = require("nupp.compiler.project.env")
local program = require("program")
local T = require("nupp.compiler.types")

local HERE = require("helpers.paths").tests
local ROOT = HERE .. "/.."
local M = {}

-- An environment the strict checks below run in.
--
-- Built once and answered again: every case wants the same one, and building it
-- means checking the prelude from source.
local strict = nil

local function strictEnv()
    strict = strict or envMod.new(ROOT, {config = {include = {"src"}}})

    return strict
end

function M.namespacesComeFromTheCheckedContract()
    local env = strictEnv()
    for _, name in ipairs({"nupp", "types", "own"}) do
        local binding = assert(env.globals[name], name)
        testAssert.eq(binding.t.tag, "shape", name)
        testAssert.eq(binding.definition.filename, "nupp:namespaces.nupp", name)
    end
    assert(not env.globals.Namespaces and not env.globalTypes.Namespaces)
    assert(not env.globals.__NuppTypesFormatArguments)
end

function M.globalsComeFromTheCheckedContract()
    local env = strictEnv()
    for _, name in ipairs({"print", "io", "math", "table", "ipairs", "assert", "_G"}) do
        local binding = assert(env.globals[name], name)
        testAssert.eq(binding.definition.filename, "nupp:globals.nupp", name)
        testAssert.eq(binding.constant, name == "table" or name == "ipairs", name)
    end
    for _, name in ipairs({"string", "os"}) do
        testAssert.eq(env.globals[name].definition.filename, "nupp:libraries.nupp")
    end
    assert(env.globalTypes.Set)
    assert(require("nupp.compiler.types.settypes").counted(env.globalTypes["table.Set"]))
    assert(not env.globals.Libraries and not env.globalTypes.Libraries)
    assert(not env.globals.Globals and not env.globalTypes.Globals)
    assert(not env.globals.FileCleanup and not env.globalTypes.FileCleanup)
    assert(not env.globals.__nuppCloseFile)
end

-- Every module the compiler ships a declaration for.
local BUNDLED = {
    "nupp.runtime.bitops",
    "ffi",
    "nupp.mem.span",
    "nupp.array",
    "nupp.array.internal.api",
    "nupp.util.internal.pool",
    "nupp.util.internal.structpool",
    "bytes.internal.sharedbytes",
    "events",
    "nupp.runtime.contracts",
    "os.host",
}

-- Checks a strict program against the prelude and answers its diagnostics as
-- "CODE:line" strings, which is what a case about one declaration wants to see.
local function diagsUnderPrelude(source, moduleName)
    local result = parser.parse(source, "test.nupp")
    testAssert.eq(
        #result.errors,
        0,
        "syntax errors in test source: " .. (result.errors[1] and result.errors[1].msg or "")
    )
    local out = {}
    for _, d in ipairs(check.check(result, "test.nupp", strictEnv(), {strict = true, moduleName = moduleName}) or {}) do
        if d.severity == "error" then
            out[#out + 1] = d.code .. ":" .. d.line
        end
    end

    return table.concat(out, " ")
end

function M.onlyImplementedInspectionAndLibraryCallsAreDeclared()
    for _, name in ipairs({"bit", "gcinfo", "getfenv", "setfenv", "newproxy"}) do
        testAssert.eq(diagsUnderPrelude("print(" .. name .. ")"), "NUPP2105:1", name)
    end
    for _, name in ipairs({
        "debug.gethook",
        "debug.sethook",
        "debug.getlocal",
        "debug.setlocal",
        "debug.getupvalue",
        "debug.setupvalue",
        "debug.upvaluejoin",
        "debug.getmetatable",
        "debug.setmetatable",
        "debug.getregistry",
        "table.maxn",
        "package.loadlib",
        "package.searchers",
        "string.dump"
    }) do
        testAssert.eq(diagsUnderPrelude("print(" .. name .. ")"), "NUPP2004:1", name)
    end
    testAssert.eq(
        diagsUnderPrelude(
            [[
local info = debug.getinfo
local trace = debug.traceback
print(info(1, "S"), trace("here"), collectgarbage("count"))
debug.log.info("ready")
print(debug.reload.generation())
]]
        ),
        ""
    )
end

function M.theForeignContractCannotSupplyAMissingHostLibrary()
    local env = envMod.new("/private/tmp/nupp-host-contract", {cache = false, typeRoots = {}})
    local contract = assert(env.bundled["nupp.host.internal.ffi"])
    testAssert.eq(contract.declared, true)
    testAssert.eq(env.bundled.ffi, contract)
    testAssert.eq(env.bundledImplementation("ffi"), nil)
    testAssert.eq(envMod.findRuntimeModulePath(env, "ffi"), nil)
    assert(envMod.moduleAccess(env, "app", "nupp.host.internal.ffi"))
end

function M.ffiImportsExposeOnlyTheRemainingHostOperations()
    local imports = 'local ffi = require("ffi")\nlocal alias = ffi\n'
    for _, name in ipairs({"typeinfo", "offsetof", "metatype", "errno"}) do
        local reads = "print(ffi." .. name .. ")\nprint(alias." .. name .. ")"
        testAssert.eq(diagsUnderPrelude(imports .. reads), "NUPP2004:3 NUPP2004:4", name)
        testAssert.eq(diagsUnderPrelude('local {' .. name .. '} = require("ffi")'), "NUPP2004:1", name)
    end
    testAssert.eq(
        diagsUnderPrelude(
            imports
            .. [[
local witness: ctype<uint8> = ffi.typeof<uint8>()
local alignment: integer = alias.alignof("int")
local little: boolean = alias.abi("le")
print(witness, alignment, little)
]]
        ),
        ""
    )
end

function M.tlsOverviewExampleChecksAgainstItsPublicApi()
    local source = assert(require("nupp.compiler.bundled").source("/io/net/init.nupp"))
    local example = assert(source:match("## TLS.-```nupp\n(.-)\n```"))
    testAssert.eq(diagsUnderPrelude(example), "")
end

function M.byteStorageMovesWithoutChangingItsNominalIdentity()
    local env = envMod.new("/private/tmp/nupp-bytes-consumer", {cache = false})
    local storage = assert(env.resolveModuleExports(env, "nupp.io.internal.bytes"))
    local public = assert(env.resolveModuleExports(env, "bytes"))
    local streams = assert(env.resolveModuleExports(env, "nupp.runtime.standardio"))
    testAssert.eq(T.unwrapOwnership(public.types.Buffer), T.unwrapOwnership(storage.types.Buffer))
    testAssert.eq(T.unwrapOwnership(public.types.BufferWriteLease), T.unwrapOwnership(storage.types.BufferWriteLease))
    testAssert.eq(streams.types.Buffer, nil)
    testAssert.eq(streams.values.Buffer, nil)
    testAssert.eq(streams.types.SharedBytes, nil)
    testAssert(not env.bundled["binary"])
    testAssert(not env.bundled["binary.span"])
    testAssert.eq(T.unwrapOwnership(streams.types.Reader), T.unwrapOwnership(storage.types.Reader))
    testAssert.eq(T.unwrapOwnership(streams.types.Writer), T.unwrapOwnership(storage.types.Writer))
    testAssert.eq(
        diagsUnderPrelude(
            [[
local buffer = bytes.Buffer.create("hello")
bytes.Buffer.writeu8(buffer, 0, 72)
buffer:put("!")
do
    local view = buffer:span()
    assert(#view == 6)
    assert(view[1] == 72)
end
buffer:close()
]]
        ),
        ""
    )
end

function M.compressionFactoriesAndTypesLiveOnBytes()
    testAssert.eq(
        diagsUnderPrelude(
            [[
local {compress, formats, type CompressionFormat,
    type CompressionReaderOptions, type CompressionWriterOptions} = require("bytes")
local gzip: CompressionFormat = compress("gzip")
local writerOptions: CompressionWriterOptions = {gzip = {level = 6}}
local readerOptions: CompressionReaderOptions = {maxoutputbytes = 1024}
assert(gzip:decompress(gzip:compress("hello", writerOptions), readerOptions) == "hello")
assert(#formats("compression") == 3)
assert(gzip is bytes.CompressionFormat)
]]
        ),
        ""
    )
end

function M.bytesDescriptorsAndFamilyEnumCheckOutsideTheCheckout()
    testAssert.eq(
        diagsUnderPrelude(
            [[
local {digest, checksum, mac, formats, type FormatKind,
    type DigestFormat, type ChecksumFormat, type MacFormat} = require("bytes")
local sha: DigestFormat = digest("sha256")
local crc: ChecksumFormat = checksum("crc32c")
local hmac: MacFormat = mac("hmac-sha256")
local kind: FormatKind = "digest"
assert(#formats(kind) > 0)
assert(#sha:computehex("hello") == 64)
assert(crc:compute("123456789") == 0xe3069283ULL)
assert(#hmac:compute("key", "hello") == 32)
]]
        ),
        ""
    )
    assert(diagsUnderPrelude('bytes.formats("unknown")'):find("NUPP2006", 1, true))
    for _, expression in ipairs({
        "bytes.compression",
        "bytes.compressionformats",
        "bytes.Digest.create",
        "bytes.Checksum.compute",
        "bytes.Mac.Algorithm"
    }) do
        assert(diagsUnderPrelude("return " .. expression):find("NUPP2004", 1, true), expression)
    end
end

function M.retiredNamespacesAreNotBundled()
    local env = strictEnv()
    for _, name in ipairs({
        "nupp.text",
        "nupp.text.internal.buffer",
        "nupp.mem.arena",
        "nupp.mem",
        "nupp.mem.array",
        "nupp.mem.heap",
        "nupp.mem.soa",
        "nupp.mem.sharedbytes",
        "bytes.checksum.spi",
        "bytes.digest.spi",
        "bytes.mac.spi",
        "bytes.compress",
        "bytes.compress.internal.contracts",
        "bytes.compress.spi",
        "serde.json.spi",
        "io.spi",
        "io.files.spi",
        "io.files",
        "io.files.messages",
        "io.net.spi",
        "io.http.spi",
        "io.gpu.spi",
        "coroutine.sus",
        "coroutine.sus.host",
        "coroutine.sus.spi",
        "coroutine.workers.spi",
        "coroutine.workers",
        "coroutine.sus.cancellation",
        "coroutine.suspension",
        "coroutine.suspension.host",
        "coroutine.suspension.spi",
        "coroutine.suspension.cancellation",
        "io.uri",
        "io.uri.spi",
        "io.path",
        "io.path.spi",
        "io.net.tls",
        "io.net.tls.spi",
        "bytes.hash",
        "bytes.hash.digest",
        "bytes.hash.checksum",
        "bytes.hash.mac",
        "nupp.host",
        "nupp.host.pump",
        "os.host.pump",
        "nupp.random",
        "nupp.spi"
    }) do
        testAssert.eq(env.bundledImplementation(name), nil, name)
    end
end

function M.retiredVmServicesHaveNoCheckedExports()
    local env = strictEnv()
    for _, name in ipairs({
        "nupp.tools.bytecodecache",
        "nupp.vm.ownedCoroutine",
        "nupp.vm.coroutine",
        "nupp.vm.persist",
        "nupp.foreign",
        "nupp.vm.foreign",
        "nupp.vm.tasks",
        "nupp.vm.taskScope"
    }) do
        testAssert(not env.bundled[name], name)
        testAssert.eq(envMod.findModulePath(env, name), nil, name)
        testAssert.eq(env.resolveModuleExports(env, name), nil, name)
    end
end

local function carriedSources()
    local manifest = assert(loadfile(ROOT .. "/nupp.lua"))()
    local resources = {}
    for _, resource in ipairs(manifest.build.targets.dist.resources) do
        if type(resource) == "table" then
            resources[resource.output] = resource.source
        end
    end

    return resources
end

local function refusedClock(source)
    local name = "nupp.runtime.clockcalls"
    local env = envMod.new("/private/tmp/nupp-clock-binding-consumer", {cache = false, typeRoots = {}})
    local _, errors = envMod.checkModuleSource(env, "src/nupp/runtime/clockcalls.nupp", source, {moduleName = name})
    testAssert.eq(#errors, 0)
    local _, diagnostics = envMod.checkModuleSource(
        env,
        "src/nupp/clockconsumer.nupp",
        [[
module nupp.clockconsumer
const clock = require("nupp.runtime.clockcalls")
const now = clock.walltime
export function read(): number
    return now()
end
]],
        {moduleName = "nupp.clockconsumer"}
    )
    for _, diagnostic in ipairs(diagnostics) do
        if diagnostic.code == "NUPP2144" and diagnostic.msg:find(name, 1, true) then
            return
        end
    end
    error("a project implementation must not be replaced with a VM call by name")
end

function M.registeredOperationsRejectReplacementSources()
    refusedClock([[
@!internal
module nupp.runtime.clockcalls
export function walltime(): number
    return 17
end
]])
    local source = assert(require("nupp.compiler.bundled").source("/nupp/runtime/clockcalls.nupp"))
    for _, replacement in ipairs({"function(): string", "@nosuspend function(): number"}) do
        local altered, count = source:gsub("function%(%)%: number", replacement)
        testAssert.eq(count, 1)
        refusedClock(altered)
    end
end

function M.registeredOperationsCarryCheckedModules()
    local env = envMod.new("/private/tmp/nupp-call-binding-consumer", {cache = false, typeRoots = {}})
    local resources = carriedSources()
    local registry = require("nupp.compiler.vm.corelibrary").callmodules()
    for name in pairs(registry) do
        local path = "/" .. name:gsub("%.", "/") .. ".nupp"
        testAssert.eq(resources["nupp/compiler" .. path], "src" .. path, name)
        testAssert.eq(env.bundledImplementation(name), path, name)
        local loaded = assert(env.loadBundledModule(name), name)
        testAssert(loaded.declared and not loaded.declarationOnly, name)
        testAssert.eq(env.moduleAccess(env, "nupp.consumer", name), nil, name)
    end
    local clock = assert(env.resolveModule(env, "nupp.runtime.clockcalls"))
    testAssert.eq(clock.of.byname.walltime.tag, "func")
    local _, diagnostics = envMod.checkModuleSource(
        env,
        "src/nupp/clockreader.nupp",
        [[
module nupp.clockreader
const clock = require("nupp.runtime.clockcalls")
const now = clock.walltime
export function read(): (number, number)
    return now(), clock.walltime()
end
]],
        {moduleName = "nupp.clockreader"}
    )
    testAssert.eq(#diagnostics, 0)
end

function M.vmSourcesAndPackagedProvidersUseTheSameModule()
    local env = envMod.new(ROOT, {config = {include = {"vm/lib", "src"}}})
    local packaged = envMod.new("/private/tmp/nupp-vm-provider-consumer", {cache = false, typeRoots = {}})
    local resources = carriedSources()
    for _, name in ipairs({
        "nupp.cli.internal.terminalhost",
        "nupp.compiler.hostpid",
        "nupp.compiler.nativehash",
        "nupp.runtime.provider.nativestorage",
        "nupp.digest.internal.sha256",
        "nupp.compiler.nativecdecl",
        "nupp.workers.native",
        "nupp.generator",
        "nupp.vm",
        "nupp.vm.snapshot",
        "nupp.vm.uri",
        "nupp.vm.clock",
        "nupp.vm.files",
        "nupp.vm.http",
        "nupp.vm.net",
        "nupp.vm.process",
        "nupp.vm.cryptobinding",
        "nupp.vm.storagebinding",
        "nupp.vm.systembinding",
    }) do
        local path = "/" .. name:gsub("%.", "/") .. ".nupp"
        local source = assert(envMod.findModulePath(env, name))
        local origin = "/src" .. path
        testAssert.eq(source:sub(-#origin), origin, name)
        testAssert.eq(resources["nupp/compiler" .. path], "src" .. path, name)
        testAssert.eq(packaged.bundledImplementation(name), path, name)
        testAssert.eq(packaged.bundledInternal(name), true, name)
        local loaded = assert(packaged.loadBundledModule(name), name)
        testAssert(loaded.declared and not loaded.declarationOnly, name)
    end
end

function M.vmServicesShareTheirProviderTypes()
    local env = envMod.new("/private/tmp/nupp-vm-service-consumer", {cache = false, typeRoots = {}})
    for service, provider in pairs({
        clock = "coreclock",
        files = "corefiles",
        http = "corehttp",
        net = "corenethost",
        process = "coreprocesshost",
        uri = "coreuri",
    }) do
        local implementation = assert(env.resolveModule(env, "nupp.runtime.provider." .. provider), provider)
        local adapter = assert(env.resolveModule(env, "nupp.vm." .. service), service)
        testAssert.eq(adapter, implementation, service)
    end
    local vm = assert(env.resolveModule(env, "nupp.vm"))
    local games = assert(env.resolveModule(env, "nupp.runtime.provider.coregames"))
    testAssert.eq(vm.byname.spawn, T.withSendable(games.byname.spawn))
    testAssert.eq(vm.byname.spawn.tag, "func")
    testAssert.eq(vm.byname._serve, nil)
    local snapshot = assert(env.resolveModule(env, "nupp.vm.snapshot"))
    local core = assert(env.resolveModule(env, "nupp.runtime.provider.coresnapshot"))
    testAssert.eq(snapshot.byname.save, T.withSendable(core.byname.save))
    testAssert.eq(snapshot.byname.save.tag, "func")
    testAssert.eq(snapshot.byname.copyWorkerOutline, nil)
end

function M.workerBindingOnlyExposesImplementedOperations()
    local env = envMod.new("/private/tmp/nupp-worker-binding-consumer", {cache = false, typeRoots = {}})
    local native = assert(env.resolveModule(env, "nupp.workers.native"))
    local implementation = assert(env.resolveModule(env, "nupp.runtime.provider.coreworkersnative"))
    testAssert.eq(native, implementation)
    testAssert.eq(native.byname.endpointReady.tag, "func")
    testAssert.eq(native.byname.messagePrepare.tag, "func")
    testAssert.eq(native.byname.workerSpawn, nil)
    testAssert.eq(native.byname.endpointBind, nil)
end

function M.vmAdaptersExportTheirDeclaredProviderTypes()
    local env = envMod.new("/private/tmp/nupp-vm-adapter-consumer", {cache = false, typeRoots = {}})
    local contracts = assert(env.resolveModuleExports(env, "nupp.runtime.contracts"))
    for name, contract in pairs({
        ["nupp.vm.cryptobinding"] = "EntropyProvider",
        ["nupp.vm.storagebinding"] = "CstorageProvider",
        ["nupp.vm.systembinding"] = "SystemProvider",
    }) do
        local actual = assert(env.resolveModule(env, name), name)
        testAssert.eq(actual, assert(contracts.types[contract]), name)
    end
end

function M.reIsNotACompilerProvidedModule()
    local env = envMod.new("/private/tmp/nupp-retired-re-consumer", {
        memoryOnly = true,
        nativeCompilerServices = false,
        typeRoots = {},
    })
    testAssert(not env.bundled.re, "re must not have a bundled declaration")
    testAssert.eq(env.bundledImplementation("re"), nil)
    testAssert.eq(env.resolveModuleExports(env, "re"), nil)
    local manifest = assert(loadfile(ROOT .. "/nupp.lua"))()
    for _, resource in ipairs(manifest.build.targets.dist.resources) do
        if type(resource) == "table" then
            testAssert.ne(resource.source, "src/re.nupp")
            testAssert.ne(resource.source, "src/nupp/compiler/decls/re.d.nupp")
        end
    end
end

function M.compilerCarriesEveryFeatureRuntimeSource()
    local resources = carriedSources()
    local native = require("nupp.compiler.native")
    for _, effect in ipairs(native.effectNames()) do
        local feature = native.feature(effect)
        local module = feature.runtimeModule
        if module and not module:match("^nupp%.compiler%.") and not module:match("^nupp%.tools%.") then
            local path = "nupp/compiler/" .. module:gsub("%.", "/")
            assert(
                resources[path .. ".nupp"] or resources[path .. "/init.nupp"] or resources[path .. ".lua"],
                effect .. " has no carried runtime source: " .. module
            )
        end
    end
end

function M.applicationDirectoriesReturnTheUnifiedPathOutsideTheCheckout()
    local env = envMod.new("/private/tmp/nupp-app-path-consumer", {config = {include = {"src"}}, cache = false})
    local source = [[
os.setappid("example", "notes")
local root: io.Path = assert(os.appdir("data"))
local path: io.Path = assert(root:resolve("draft.txt")):withfilename("notes.txt")
local named: os.Path = path
local file = assert(io.open(named, "w"))
assert(file:write("notes"))
]]
    local parsed = parser.parse(source, "app-path.nupp")
    testAssert.eq(#parsed.errors, 0)
    local diagnostics = check.check(parsed, "app-path.nupp", env)
    testAssert.eq(#diagnostics, 0, diagnostics[1] and diagnostics[1].msg)
    local public = assert(env.loadBundledModule("nupp.runtime.standardos"))
    testAssert.eq(public.exports.types.AppPath, nil, "the separate public type is removed")
end

function M.movedFacadesKeepTheirTypesOutsideTheCompilerCheckout()
    local env = envMod.new("/private/tmp/nupp-bundled-layout-consumer", {config = {include = {"src"}}, cache = false})
    testAssert.eq(env.bundledImplementation("debug.profile"), nil, "LuaJIT profiling is retired")
    testAssert.eq(env.bundledImplementation("debug.profile.zone"), nil, "LuaJIT profiling is retired")
    local sources = {
        ["nupp.runtime.contracts"] = "/nupp/runtime/contracts.nupp",
        ["bytes"] = "/bytes/init.nupp",
        ["bytes.span"] = "/bytes/span.nupp",
        ["nupp.runtime.entropy"] = "/nupp/runtime/entropy.nupp",
        ["nupp.runtime.standardtable"] = "/nupp/runtime/standardtable.nupp",
        ["coroutine.host"] = "/coroutine/host.nupp",
        ["nupp.suspension.contracts"] = "/nupp/suspension/contracts.nupp",
        ["nupp.workers.contracts"] = "/nupp/workers/contracts.nupp",
        ["io.internal.files"] = "/io/internal/files/init.nupp",
        ["io.internal.files.messages"] = "/io/internal/files/messages.nupp",
        ["io.http"] = "/io/http/init.nupp",
        ["nupp.io.http.contracts"] = "/nupp/io/http/contracts.nupp",
        ["io.net"] = "/io/net/init.nupp",
        ["io.net.internal.contracts"] = "/io/net/internal/contracts.nupp",
        ["io.cli"] = "/io/cli.nupp",
        ["io.net.internal.tls"] = "/io/net/internal/tls.nupp",
        ["nupp.runtime.standardcoroutine"] = "/nupp/runtime/standardcoroutine.nupp",
    }
    for name, path in pairs(sources) do
        testAssert.eq(env.bundledImplementation(name), path, name)
        local loaded = env.loadBundledModule(name)
        assert(loaded and loaded.exports, name .. " has checked carried exports")
    end
    local host = env.loadBundledModule("coroutine.host")
    local privateHost = env.loadBundledModule("nupp.suspension.host")
    local install = host.exports.values.install
    testAssert.eq(install.tag, "func", "install retains its checked signature")
    testAssert.eq(install.rets[1].tag, "affine", "installation requires cleanup")
    testAssert.eq(
        host.exports.types.Handler,
        privateHost.exports.types.Handler,
        "the facade preserves nominal identity"
    )
    local coroutineModule = env.loadBundledModule("nupp.runtime.standardcoroutine")
    testAssert.eq(coroutineModule.exports.values.handled, nil, "handler introspection stays internal")
    testAssert.eq(coroutineModule.exports.values.poll, nil, "polling belongs to hosts")
    testAssert.eq(coroutineModule.exports.values.source.tag, "func")
    testAssert.eq(host.exports.values.poll.tag, "func")
    testAssert.eq(coroutineModule.exports.values.suspend.tag, "func")
    local workerContract = env.loadBundledModule("nupp.workers.contracts")
    testAssert.eq(coroutineModule.exports.types.Worker, workerContract.exports.types.Worker)
    testAssert.eq(coroutineModule.exports.values.newcancellation.tag, "func")
    testAssert.eq(coroutineModule.exports.values.iscancellation.rets[1].tag, "boolean")
end

function M.providerHelpersKeepTheirTypesOutsideTheCompilerCheckout()
    local surface = require("nupp.compiler.standardsurface")
    local env = envMod.new("/private/tmp/nupp-provider-helper-consumer", {
        config = {include = {"src"}},
        typeRoots = {},
        cache = false,
    })
    for _, helper in ipairs({
        {name = "io.internal.boundedcache", path = "/io/internal/boundedcache.nupp", member = "create"},
        {name = "nupp.workers.internal.support", path = "/nupp/workers/internal/support.nupp", member = "pack"},
    }) do
        testAssert.eq(env.bundledImplementation(helper.name), helper.path)
        testAssert.eq(surface.classify(helper.name).kind, "common")
        testAssert.eq(env.bundledInternal(helper.name), true, "carrying a helper keeps it private")
        local cold = assert(env.resolveModuleExports(env, helper.name), helper.name .. " has checked carried exports")
        testAssert.eq(cold.values[helper.member].tag, "func")
        local warm = assert(env.resolveModuleExports(env, helper.name))
        testAssert.eq(warm, cold, "warm resolution keeps the checked export identity")
    end
    local paths = assert(env.resolveModuleExports(env, "io.internal.path"))
    testAssert.eq(paths.values.newpath.tag, "func", "the Path owner resolves through its private helper")
    local native = assert(env.resolveModuleExports(env, "nupp.runtime.provider.workers"))
    testAssert.eq(native.values.openscope.tag, "func", "the native provider resolves through its private helper")
end

function M.directSuspendKeepsItsGenericTypeOutsideTheCheckout()
    local env = envMod.new("/private/tmp/nupp-coroutine-sus-consumer", {config = {include = {"src"}}, cache = false})
    local source = [[
local function wait(): string
    return coroutine.suspend("ready", function(resume: function(string), context: coroutine.Context): function()?
        resume("ready")
        return nil
    end)
end
local co = coroutine
local function viaAlias(): integer
    return co.suspend("ready", function(resume: function(integer)): function()?
        resume(42)
        return nil
    end)
end
return wait(), viaAlias()
]]
    local parsed = parser.parse(source, "suspend-consumer.nupp")
    testAssert.eq(#parsed.errors, 0)
    for _, diag in ipairs(check.check(parsed, "suspend-consumer.nupp", env) or {}) do
        testAssert.ne(diag.severity, "error", diag.msg)
    end
    local text, number = program.run(parsed, "suspend-consumer")
    testAssert.eq(text, "ready")
    testAssert.eq(number, 42)
end

function M.finalNamespaceHomesKeepCheckedTypesOutsideTheCheckout()
    local env = envMod.new("/private/tmp/nupp-bundled-layout-consumer", {config = {include = {"src"}}, cache = false})
    local source = [[
local bytes = require("bytes")
local client: io.net.TlsClientOptions = {hostname = "example.com"}
local server: io.net.TlsServerOptions = {certificate = "certificate", privatekey = "key"}
local function ready(borrows session: io.net.TlsSession): boolean
    return session:isready()
end
local {type Pool} = require("table")
local {Pool} = require("table")
local record Value
    number: integer
end
local bits: bytes.Bitset = bytes.Bitset(64)
local values: Pool<Value> = Pool(Value, 4)
local qualified: table.Pool<Value> = table.Pool(Value, 4)
do
    local bytes: string = os.randombytes(0)
    return bits, values, qualified, bytes
end
]]
    local parsed = parser.parse(source, "final-namespace-homes.nupp")
    testAssert.eq(#parsed.errors, 0)
    local errors = {}
    for _, item in ipairs(check.check(parsed, "final-namespace-homes.nupp", env)) do
        if item.severity == "error" then
            errors[#errors + 1] = item.code .. ": " .. item.msg
        end
    end
    testAssert.eq(table.concat(errors, "\n"), "")
    assert(parsed.effects["runtime.crypto"])
    local bytes = env.resolveModuleExports(env, "bytes")
    local private = env.resolveModuleExports(env, "nupp.util.internal.bitset")
    testAssert.eq(bytes.types.Bitset, private.types.Bitset)
end

function M.providerContractImportErasesWithoutLoadingAnImplementation()
    local parsed = parser.parse(
        [[
module nupp.test.providercontract
local {type ClockProvider} = require("nupp.runtime.contracts")
export function now(clock: ClockProvider): number return clock.now() end
]],
        "provider-contract-import.nupp"
    )
    testAssert.eq(#parsed.errors, 0)
    for _, diagnostic in ipairs(
        check.check(parsed, "provider-contract-import.nupp", strictEnv(), {
            moduleName = "nupp.test.providercontract"
        })
    ) do
        assert(diagnostic.severity ~= "error", diagnostic.msg)
    end
    local image = program.image(parsed, "provider_contract_import")
    assert(not program.names(image, "nupp.runtime.contracts"), "a type-only contract import loads nothing")
end

function M.uuidUsesItsContractWithoutNativeCompilerServices()
    local env = envMod.new(".", {memoryOnly = true, nativeCompilerServices = false, typeRoots = {},})
    local result = parser.parse(
        "local function make(version: 4 | 7): string return os.uuid(version) end\nreturn make(4), make(7)",
        "uuid-contract.nupp"
    )
    testAssert.eq(#result.errors, 0)
    local diagnostics = check.check(result, "uuid-contract.nupp", env)
    testAssert.eq(#diagnostics, 0, diagnostics[1] and diagnostics[1].msg)
    local uuid = env.globals.os.t
    testAssert.eq(uuid.byname.uuid.tag, "func", "uuid has a checked function signature")
    testAssert.eq(T.tostring(uuid.byname.uuid.params[1]), "4 | 7", "uuid accepts only supported versions")
    testAssert.eq(uuid.byname.uuid.rets[1].tag, "string", "uuid returns a string")
    testAssert.eq(uuid.byname.uuid4, nil, "the retired version 4 entry is absent")
    testAssert.eq(uuid.byname.uuid7, nil, "the retired version 7 entry is absent")
    for _, source in ipairs({
        "return os.uuid(5)",
        "return os.uuid(4.5)",
        'return os.uuid("4")',
        "local function make(version: integer): string return os.uuid(version) end\nreturn make(4)",
    }) do
        local refused = parser.parse(source, "uuid-invalid-version.nupp")
        testAssert.eq(#refused.errors, 0)
        local rejected = false
        for _, diagnostic in ipairs(check.check(refused, "uuid-invalid-version.nupp", env)) do
            rejected = rejected or diagnostic.code == "NUPP2006"
        end
        assert(rejected, "unsupported UUID version type was accepted: " .. source)
    end
    local exports = assert(env.resolveModuleExports(env, "os"))
    testAssert.eq(exports.values.uuid, uuid.byname.uuid, "module and export resolution agree")
    testAssert.eq(rawget(env.bundled, "nupp.runtime.provider.osuuid"), nil, "the native implementation was not loaded")
end

-- What `pcall` hands back on failure is whatever was raised, so the error slot is
-- `unknown`: an unguarded read of it cannot launder into a typed binding, while
-- the correlated `ok` test still reveals the callee's own results.
function M.pcallErrorSlotIsUnknown()
    testAssert.eq(
        diagsUnderPrelude(
            [[
local function g(): integer
    error("boom")
end
local ok, v = pcall(g)
if ok then
    local n: integer = v
    print(n)
else
    print(tostring(v))
end
local ok2, v2 = pcall(g)
local m: integer = v2
print(ok2, m)
]]
        ),
        "NUPP2001:12"
    )
end

-- An iterator function answers nil once it runs out, and `string.gmatch`'s answers
-- a match's captures or nothing, so calling one by hand yields optionals. A
-- `for ... in` loop runs its body only while the first value is not nil, which is
-- why the loop variables are exactly what an iteration holds.
function M.manualIteratorCallsAreOptionalWhereLoopsAreNot()
    testAssert.eq(
        diagsUnderPrelude(
            [[
local lines = io.lines("x")
local line: string = lines()
local matches = ("a=1"):gmatch("(%a+)=(%d+)")
local key: string, value: string = matches()
print(line, key, value)
]]
        ),
        "NUPP2001:2 NUPP2001:4 NUPP2001:4"
    )
    testAssert.eq(
        diagsUnderPrelude(
            [[
for line in io.lines("x") do
    local s: string = line
    print(s)
end
for word in ("a b"):gmatch("%a+") do
    local w: string = word
    print(w)
end
for key, value in ("a=1"):gmatch("(%a+)=(%d+)") do
    local k: string, v: string = key, value
    print(k, v)
end
]]
        ),
        ""
    )
end

function M.tableIteratorCallsAreOptionalWhereLoopsAreNot()
    testAssert.eq(
        diagsUnderPrelude(
            [[
local keyed = pairs({one = 1})
local key: string, value: integer = keyed()
local indexed = ipairs({1})
local index: integer, item: integer = indexed()
print(key, value, index, item)
]]
        ),
        "NUPP2001:2 NUPP2001:2 NUPP2001:4 NUPP2001:4"
    )
    testAssert.eq(
        diagsUnderPrelude(
            [[
for key, value in pairs({one = 1}) do
    local name: string, count: integer = key, value
    print(name, count)
end
for index, item in ipairs({1}) do
    local at: integer, value: integer = index, item
    print(at, value)
end
]]
        ),
        ""
    )
end

-- A metatable the receiver declared nothing for still has the fields Lua reads:
-- `__index` is a table or a function, and it may be absent.
function M.aMetatableExposesItsIndexHandlers()
    testAssert.eq(
        diagsUnderPrelude(
            [[
local t = setmetatable({}, {__metatable = "locked"})
local mt = getmetatable(t)
if mt then
    local handler = mt.__index
    if type(handler) == "table" then
        print(handler)
    end
    local n: integer = mt.__index
    print(n)
end
]],
            "nupp.fixtures.bundleddeclstest"
        ),
        "NUPP2001:8"
    )
end

-- A computed module name is a boundary nothing declared, so a strict file gets
-- `unknown` back and has to narrow or cast before reading anything from it.
function M.aDynamicRequireIsUnknownUnderStrict()
    testAssert.eq(
        diagsUnderPrelude([[
local name: string = "os"
local m = require(name)
local s: string = m.nothing
print(s)
]]),
        "NUPP2004:3"
    )
end

function M.everyBundledDeclarationResolvesUnderStrict()
    local env = strictEnv()
    local lost = {}
    for _, name in ipairs(BUNDLED) do
        local t = env.resolveModule(env, name)
        if not t or t == T.any or t.tag == "unknown" then
            lost[#lost + 1] = name
        end
    end
    testAssert.eq(
        #lost,
        0,
        "a project's strictness must not discard the compiler's own declarations; " .. "lost: " .. table.concat(
            lost,
            ", "
        )
    )
end

function M.bitOperationsStayPrivate()
    local env = strictEnv()
    testAssert(not env.bundled.bit, "the former bit library is no longer bundled")
    testAssert.eq(env.resolveModuleExports(env, "bit"), nil)
    local ops = assert(env.bundled["nupp.runtime.bitops"])
    testAssert(not ops.declarationOnly)
    testAssert.eq(ops.resource, "/nupp/runtime/bitops.nupp")
end

function M.hostJitControlsAreNotPartOfThePrelude()
    testAssert.eq(diagsUnderPrelude("print(jit)"), "NUPP2105:1")
    local env = strictEnv()
    for _, name in ipairs({"jit", "jit.opt", "jit.util", "jit.profile", "jit.zone", "jit.vmdef"}) do
        testAssert(not env.bundled[name], name)
        testAssert.eq(env.resolveModuleExports(env, name), nil, name)
    end
end

function M.stringBufferKeepsItsMembersUnderStrict()
    -- The one that actually failed, checked through a program rather than through
    -- the module type, because the symptom was at the use site.
    local env = strictEnv()
    local result = parser.parse(
        [[
const sb = require("bytes")
const b = sb.Buffer.create()
b:put("x")
return b:tostring()
]],
        "test"
    )
    testAssert.eq(#result.errors, 0, "syntax errors")
    for _, d in ipairs(check.check(result, "test", env, {strict = true}) or {}) do
        if d.severity == "error" then
            error(("%s: %s"):format(d.code, d.msg), 2)
        end
    end
end

function M.aStrictProjectStillJudgesItsOwnSource()
    -- The fix must not turn strictness off for the project itself.
    local env = strictEnv()
    local result = parser.parse([[
local m = {}

function m.leaky(x: any): any
    return x
end

return m
]], "test")
    testAssert.eq(#result.errors, 0, "syntax errors")
    local found = false
    for _, d in ipairs(check.check(result, "test", env, {strict = true}) or {}) do
        if d.severity == "error" then
            found = true
        end
    end
    testAssert.eq(found, true, "an exported signature mentioning any is still reported")
end

function M.anEmbeddedCompilerDoesNotProbeDiskForMissingDeclarations()
    local instances = require("helpers.providerstate")
    local host = {
        open = function(path)
            error("embedded declaration lookup reached disk: " .. path)
        end
    }
    for _, prefix in ipairs({"/compiler", "/nupp/compiler"}) do
        local load = instances.instance(
            {["nupp.compiler.bundled"] = true},
            {["nupp.runtime.standardio"] = {value = host},},
            {
                ["nupp.embedded"] = function()
                    return {[prefix .. "/coroutine.nupp"] = "module coroutine"}
                end,
            },
            {io = host, __nuppCleanupRegistry = {}}
        )
        local bundled = load("nupp.compiler.bundled")
        testAssert.eq(bundled.source("/coroutine/init.nupp"), nil)
        testAssert.eq(bundled.source("/coroutine.nupp"), "module coroutine")
        testAssert.eq(bundled.source("/missing.nupp"), nil)
    end
end

-- A declaration the build copied beside the compiled modules goes stale the moment
-- `src` changes it, and the compiler then checks today's source against yesterday's
-- interface. That surfaces as an ordinary type error about a field that is plainly
-- in the file, so the compiler says which carried file it is instead of leaving it
-- to be worked out. Twice now that has cost an afternoon.

function M.aTreeInSyncReportsNothingStale()
    -- The risk this carries is the false positive: it would nag on every command in
    -- every checkout, which is worse than the error it explains.
    local bundled = require("nupp.compiler.bundled")
    for _, relative in ipairs({"/prelude/namespaces.nupp", "/nupp/mem/span.nupp",}) do
        assert(bundled.source(relative), "the compiler carries " .. relative)
    end
    local stale = bundled.staleDeclarations()
    testAssert.eq(#stale, 0, "a tree whose build is current reports " .. table.concat(stale, ", "))
end

function M.embeddedListingsNormalizeBothPackagingRoots()
    local bundled = require("nupp.compiler.bundled")
    local found = bundled.embeddedUnder(
        {
            ["/compiler/prelude/first.nupp"] = "first",
            ["/nupp/compiler/prelude/second.nupp"] = "second",
            ["/compiler/prelude/shared.nupp"] = "shared",
            ["/nupp/compiler/prelude/shared.nupp"] = "shared",
            ["/other/file"] = "other",
        },
        "/prelude"
    )
    table.sort(found)
    testAssert.eq(
        table.concat(found, ","),
        "/prelude/first.nupp,/prelude/second.nupp,/prelude/shared.nupp",
        "both bundle roots list the same relative paths"
    )
end

-- A public standard module the compiler ships but cannot load the types of
-- resolves to `unknown` at every consumer, and a field read on `unknown` says
-- "no field X in unknown" rather than naming the module that was never loaded.
-- That is how `nupp.io.net` and `io.net` sat unresolvable: both were
-- staged into the distribution and classified as public, and neither was in
-- the table the checker loads types from. A consumer got `unknown` for the
-- whole module, so a call to a function that does not exist read the same as
-- one that does.
--
-- The list is derived rather than restated. Both of the tables that drifted
-- were hand-maintained, so a test naming its own modules would drift the same
-- way and pass while the next addition went missing.

function M.everyPublicStandardModuleResolves()
    local surface = require("nupp.compiler.standardsurface")
    local env = strictEnv()
    local lost = {}
    for name, classification in pairs(surface.all()) do
        -- `members` classifies a namespace that holds no module of its own, and
        -- the compiler's own internals are not something a project requires.
        local public = name:match("^nupp%.")
            and classification.kind ~= "members"
            and not name:match("^nupp%.compiler%.")
            and not name:match("^nupp%.runtime%.")
            and not name:match("^nupp%.browser%.")
        if public then
            local resolved = env.resolveModule(env, name)
            if not resolved or resolved == T.any or resolved.tag == "unknown" then
                lost[#lost + 1] = name
            end
        end
    end
    table.sort(lost)
    testAssert.eq(
        #lost,
        0,
        "a module classified public must have loadable types; unresolvable: " .. table.concat(lost, ", ")
    )
end

function M.openFilesKeepTheirLexicalCleanupAcrossThePublicFacade()
    for _, root in ipairs({".", "/project/src"}) do
        local env = {roots = {root}}
        testAssert.eq(envMod.moduleNameForPath(env, "nupp:globals.nupp"), "nupp:globals")
    end
    local source = [[
do
    local file, reason = io.open("input.txt")
    if file == nil then error(reason) end
    print(file)
end
]]
    local parsed = parser.parse(source, "files-owner.nupp")
    testAssert.eq(#parsed.errors, 0, "syntax errors")
    local diagnostics = check.check(parsed, "files-owner.nupp", strictEnv(), {strict = true}) or {}
    for _, diagnostic in ipairs(diagnostics) do
        if diagnostic.severity == "error" then
            error(("%s: %s"):format(diagnostic.code, diagnostic.msg), 2)
        end
    end
    -- The program never names `close`; the chunk reads the host file close
    -- from the cleanup registry, by its checked key, because the lowering runs
    -- the File terminal at lexical scope exit.
    local terminal = false
    for constant in pairs(program.constants(program.image(parsed, "files-owner"))) do
        terminal = terminal or constant == "nupp:globals#__nuppCloseFile"
    end
    assert(terminal, "the public File terminal runs at lexical scope exit")
end

-- base-passes: the compiler already follows the current debug hook.
function M.bundledDirectoryTracksTheCurrentSourceName()
    local bundled = require("nupp.compiler.bundled")
    local saved = debug.getinfo
    local source = "@/one/two.lua"
    debug.getinfo = function()
        return {source = source}
    end
    local ok, err = pcall(function()
        testAssert.eq(bundled.moduleDir(), "/one")
        testAssert.eq(bundled.moduleDir(), "/one")
        source = "@C:\\two\\three.lua"
        testAssert.eq(bundled.moduleDir(), "C:\\two")
        source = "=embedded"
        testAssert.eq(bundled.moduleDir(), ".")
        source = "@/one/two.lua"
        testAssert.eq(bundled.moduleDir(), "/one")
    end)
    debug.getinfo = saved
    assert(ok, err)
end

function M.compilerRootDoesNotNeedAProjectToFindTheCheckout()
    local bundled = require("nupp.compiler.bundled")
    local getinfo, getenv = debug.getinfo, os.getenv
    local source = "@C:\\tree\\src\\nupp\\compiler\\bundled.nupp"
    local root = "/active"
    debug.getinfo = function()
        return {source = source}
    end
    os.getenv = function(key)
        if key == "NUPP_COMPILER_ROOT" then
            return root
        end

        return getenv(key)
    end
    local ok, err = pcall(function()
        testAssert.eq(bundled.compilerRoot(), root)
        testAssert.eq(envMod.compilerRoot(), root)
        root = ""
        testAssert.eq(bundled.compilerRoot(), "C:/tree")
        root, source = nil, "@/checkout/src/nupp/compiler/bundled.nupp"
        testAssert.eq(bundled.compilerRoot(), "/checkout")
        source = "=embedded"
        testAssert.eq(bundled.compilerRoot(), nil)
        testAssert.eq(envMod.compilerRoot(), nil)
    end)
    debug.getinfo, os.getenv = getinfo, getenv
    assert(ok, err)
end

function M.runnerResourceMapsToItsManifestSource()
    local bundled = require("nupp.compiler.bundled")
    local saved = debug.getinfo
    debug.getinfo = function()
        return {source = "@" .. ROOT .. "/build/nupp/compiler/bundled.lua"}
    end
    local ok, path = pcall(bundled.sourcePathFor, "/nupp/test/runner.lua")
    debug.getinfo = saved
    assert(ok, path)
    testAssert.eq(path, ROOT .. "/tests/run.lua", "the carried runner maps to the manifest source")
end

-- A file's byte views are affine owners that borrow their file: dropping one, letting
-- it outlive its file, or closing the file under it is refused.
function M.fileByteViewsCannotOutliveOrBeAbandonedByTheirFile()
    local escape = [[
local function escape(): affine(io.%s)
    local file = assert(io.open("input.bin", "r+"))
    return file:%s()
end
]]
    local closedUnder = [[
local file = assert(io.open("input.bin", "r+"))
local view = file:%s()
file:close()
view:%s
view:close()
]]
    for _, source in ipairs({
        'local file = assert(io.open("input.bin", "r+"))\nfile:reader()\n',
        'local file = assert(io.open("input.bin", "r+"))\nfile:writer()\n',
        escape:format("Reader", "reader"),
        escape:format("Writer", "writer"),
        closedUnder:format("reader", "read(1)"),
        closedUnder:format("writer", "write(\"x\")"),
        [[
local function escape(): affine(io.Lines)
    local file = assert(io.open("input.bin", "rb"))
    local reader = file:reader()
    return reader:lines(32)
end
]],
    }) do
        local diagnostics = diagsUnderPrelude(source)
        assert(diagnostics:find("NUPP26", 1, true), source .. diagnostics)
    end
end

function M.fileByteViewsCheckWhenEachIsClosedBeforeItsFile()
    for _, source in ipairs({
        [[
local file = assert(io.open("input.bin", "r+"))
local reader = file:reader()
reader:read(1)
reader:close()
file:seek("set", 0)
local writer = file:writer()
writer:write("x")
writer:close()
file:flush()
file:close()
]],
        -- Bounded lines consume a view rather than the file.
        [[
local file = assert(io.open("input.bin", "rb"))
local reader = file:reader()
local lines = reader:lines(32)
local line, reason = lines:read()
if line == nil then assert(reason == nil, reason) end
lines:close()
file:seek("set", 0)
file:close()
]],
        -- The standard streams hand out the same view types a file does.
        [[
local function acceptReader(exclusive reader: io.Reader): nil end
local function acceptWriter(exclusive writer: io.Writer): nil end
local reader = io.stdin:reader()
acceptReader(reader)
reader:close()
local output = io.stdout:writer()
acceptWriter(output)
output:close()
local errors = io.stderr:writer()
acceptWriter(errors)
errors:close()
]],
    }) do
        testAssert.eq(diagsUnderPrelude(source), "", source)
    end
end

function M.fileParametersGetByteViewsWithoutAnAcquisitionExpression()
    local source = [[
local function useFile(exclusive file: io.File): nil
    local reader = file:reader()
    reader:read(1)
    reader:close()
    local writer = file:writer()
    writer:write("x")
    writer:close()
end
return useFile
]]
    testAssert.eq(diagsUnderPrelude(source), "")
    local parsed = parser.parse(source, "file-parameter.nupp")
    testAssert.eq(#parsed.errors, 0)
    for _, diagnostic in ipairs(check.check(parsed, "file-parameter.nupp", strictEnv(), {strict = true}) or {}) do
        testAssert.ne(diagnostic.severity, "error", diagnostic.msg)
    end
    local image = program.image(parsed, "file-parameter")
    assert(program.names(image, "reader") and program.names(image, "writer"), "byte view calls lower to the image")
end

function M.movedPrivateBundledSourcesKeepFileAndTreePrivacyDistinct()
    local bundled = require("nupp.compiler.bundled")
    local originalSource = bundled.source
    local originalEnv = package.loaded["nupp.compiler.project.env"]
    -- This fixture tests each child marker independently of the shipped root.
    local overrides = {
        ["/nupp/init.nupp"] = "const nupp = {}\nreturn nupp\n",
        ["/nupp/io/init.nupp"] = false,
        ["/nupp/io.nupp"] = "@!internal\nmodule nupp.io\nexport record Token value: integer end\n",
        ["/nupp/io/child/init.nupp"] = "module nupp.io.child\nexport const answer: integer = 29\n",
        ["/nupp/tasks.nupp"] = false,
        ["/nupp/tasks/init.nupp"] = "@!internal\nmodule nupp.tasks\nexport record Token value: integer end\n",
    }
    bundled.source = function(path)
        if overrides[path] ~= nil then
            return overrides[path] or nil
        end
        return originalSource(path)
    end
    package.loaded["nupp.compiler.project.env"] = nil
    local ok, problem = pcall(function()
        local fresh = require("nupp.compiler.project.env")
        local env = fresh.new("/private/tmp/nupp-bundled-privacy-consumer", {
            config = {include = {"src"}},
            cache = false
        })
        local ioModule = env.loadBundledModule("nupp.io")
        assert(ioModule and ioModule.exports.types.Token)
        testAssert.eq(ioModule.exports.types.Token.moduleName, "nupp.io")
        testAssert.eq(ioModule.resource, "/nupp/io.nupp")
        testAssert.eq(env.bundledImplementation("nupp.io"), "/nupp/io.nupp")
        assert(env.moduleAccess(env, "application", "nupp.io"))
        testAssert.eq(env.moduleAccess(env, "application", "nupp.io.child"), nil)
        testAssert.eq(env.moduleAccess(env, "io.facade", "nupp.io"), nil)
        local tasks = env.loadBundledModule("nupp.tasks")
        assert(tasks and tasks.exports.types.Token)
        testAssert.eq(tasks.resource, "/nupp/tasks/init.nupp")
        testAssert.eq(env.bundledImplementation("nupp.tasks"), "/nupp/tasks/init.nupp")
        assert(env.moduleAccess(env, "application", "nupp.tasks.child"))
    end)
    package.loaded["nupp.compiler.project.env"] = originalEnv
    bundled.source = originalSource
    assert(ok, problem)
end

-- A test build's key lists every carried file, and the first build in a fresh
-- checkout writes this cache: counted as carried, it moved the key of the build
-- that wrote it, which was then never reused.
function M.aBuildCacheUnderTheLibraryIsNotCarried()
    local fs = require("nupp.compiler.fs")
    local bundled = require("nupp.compiler.bundled")
    local root = os.tmpname()
    os.remove(root)
    local original = bundled.sourceDirectory
    local originalEmbedded = package.preload["nupp.embedded"]
    local ok, problem = pcall(function()
        assert(fs.writeFile(root .. "/src/kept/init.nupp", "return 1\n"))
        assert(fs.writeFile(root .. "/src/.nupp/build/cache/type-functions.buf", "cache"))
        package.preload["nupp.embedded"] = nil
        bundled.sourceDirectory = function()
            return root .. "/src"
        end
        local originalDir = bundled.moduleDir
        bundled.moduleDir = function()
            return root .. "/src/nupp/compiler"
        end
        local listed, found = pcall(require("nupp.compiler.bundledlist").list, "/")
        bundled.moduleDir = originalDir
        assert(listed, found)
        testAssert.eq(table.concat(found, "\n"), "/kept/init.nupp")
    end)
    package.preload["nupp.embedded"] = originalEmbedded
    bundled.sourceDirectory = original
    os.remove(root, true)
    assert(ok, problem)
end

function M.retiredUtilRootIsNotCarriedButItsPrivateOwnersRemain()
    local env = envMod.new("/private/tmp/nupp-retired-util-consumer", {
        memoryOnly = true,
        nativeCompilerServices = false,
        typeRoots = {},
    })
    testAssert(not env.bundled["nupp.util"], "retired module is not bundled: nupp.util")
    testAssert(
        not env.bundled["nupp.util.internal.protected"],
        "retired module is not bundled: nupp.util.internal.protected"
    )
    testAssert.eq(env.resolveModuleExports(env, "nupp.util"), nil)
    local bytes = assert(env.resolveModuleExports(env, "bytes"))
    local bitset = assert(env.resolveModuleExports(env, "nupp.util.internal.bitset"))
    testAssert.eq(bytes.types.Bitset, bitset.types.Bitset)
    testAssert.eq(bytes.values.WORD_BITS, nil)
    testAssert.eq(bitset.values.WORD_BITS, nil)
end

function M.bootstrapFilesystemAdaptersKeepCurrentPrivateTypes()
    local environment = envMod.new(ROOT)
    local prior = assert(environment.resolveModuleExports(environment, "io.files.internal.contracts"))
    local current = assert(environment.resolveModuleExports(environment, "io.internal.files.contracts"))
    testAssert.eq(T.unwrapOwnership(prior.types.File), T.unwrapOwnership(current.types.File))
    testAssert.eq(prior.types.Provider, current.types.Provider)
    testAssert.eq(T.unwrapOwnership(prior.types.TemporaryPath), T.unwrapOwnership(current.types.TemporaryPath))
    local tree = parser.parse('return require("io.files")', "bootstrap-adapter-consumer.nupp")
    local refused = false
    for _, diagnostic in ipairs(check.check(tree, "bootstrap-adapter-consumer.nupp", environment)) do
        refused = refused or diagnostic.code == "NUPP2144"
    end
    assert(refused, "the bootstrap path must remain private")
end

return M
