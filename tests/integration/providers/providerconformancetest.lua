local parser = require("nupp.compiler.syntax.parser")
local check = require("helpers.fragment")
local program = require("program")
local env = require("nupp.compiler.project.env")
local providerState = require("helpers.providerstate")
local HERE = require("helpers.paths").tests
local M = {}

local function verify(contract, provider)
    local path = HERE .. "/integration/providers/contracts/" .. contract .. ".nupp"
    local file = assert(io.open(path, "rb"))
    local source = file:read("*a");
    file:close()
    local tree = parser.parse(source, path)
    assert(#tree.errors == 0, tree.errors[1] and tree.errors[1].msg)
    local diagnostics = check.check(tree, path, env.new(HERE .. "/.."))
    assert(#diagnostics == 0, diagnostics[1] and diagnostics[1].msg)
    local suite = program.run(tree, "contract_" .. contract, path)
    local ok, problem = suite.test(require(provider))
    assert(ok, provider .. ": " .. tostring(problem))
end

function M.scalarBitopsMatchSignedWordVectors()
    verify("bitops", "nupp.runtime.provider.scalarbitops")
end

function M.nativeBitopsMatchSignedWordVectors()
    verify("bitops", "bit")
end

function M.jsonPreservesMarkersAndGenericArrays()
    verify("json", "nupp.runtime.provider.lunajson")
end

function M.tableStructsPreserveValueOperations()
    verify("structvalue", "nupp.runtime.provider.tablestruct")
end

-- The native storage family is the guest-heap provider, which answers
-- `nupp.vm.storagebinding`.
function M.nativeStorageMatchesTheByteContract()
    verify("cstorage", "nupp.runtime.provider.heapstorage")
end

function M.suspensionPreservesOwnershipAndHandlerIdentity()
    verify("suspension", "nupp.runtime.provider.suspension")
end

function M.pathOperationsMatchTheContract()
    verify("path", "nupp.io.path.provider")
end

function M.uriOperationsMatchTheContract()
    verify("uri", "nupp.io.uri.provider")
end

function M.uuidOperationsMatchTheContract()
    verify("uuid", "nupp.runtime.uuidprovider")
end

function M.systemFactsMatchTheContract()
    verify("system", "nupp.runtime.system")
end

-- base-passes: protects the retained target provider aliases.
function M.targetBindingsReturnTheSelectedProviderByIdentity()
    local targets = {
        {"nupp.runtime.bindings.entropy", "nupp.vm.cryptobinding", "nupp.runtime.browser.crypto"},
        {"nupp.runtime.bindings.files", "nupp.runtime.provider.nativefiles", "nupp.runtime.browser.files"},
        {"nupp.runtime.bindings.gpu", "nupp.runtime.provider.nativegpu", "nupp.runtime.browser.webgpu.internal"},
        {"nupp.runtime.bindings.host", "nupp.runtime.provider.nativehost", "nupp.runtime.browser.host"},
        {"nupp.runtime.bindings.http", "nupp.runtime.provider.nativehttp", "nupp.runtime.browser.http"},
        {"nupp.runtime.bindings.suspension", "nupp.runtime.provider.suspension", "nupp.runtime.browser.suspension"},
        {"nupp.runtime.bindings.system", "nupp.vm.systembinding", "nupp.runtime.browser.system"},
        {"nupp.io.path.provider", "nupp.runtime.provider.nativepath", "nupp.runtime.browser.path"},
        {"nupp.io.uri.provider", "nupp.runtime.provider.nativeuri", "nupp.runtime.browser.uri"},
    }
    for _, target in ipairs(targets) do
        local name, nativeName, browserName = target[1], target[2], target[3]
        local native, browser = {}, {}
        for host, expected in pairs({native = native, browser = browser}) do
            local load = providerState.instance({[name] = true}, {
                ["nupp.runtime.target"] = {host = host},
                [nativeName] = native,
                [browserName] = browser,
            })
            assert(rawequal(load(name), expected), name .. " " .. host)
        end
    end
end

-- base-passes: protects the retained provider and symbol namespace aliases.
function M.directAliasesKeepTheProviderObject()
    assert(rawequal(require("nupp.codec.json.provider"), require("nupp.runtime.provider.lunajson")))
    assert(rawequal(require("nupp.runtime.bitops"), require("bit")))
    assert(rawequal(require("nupp.runtime.provider.suspension"), require("nupp.suspension.internal.provider")))
    assert(rawequal(require("nupp.runtime.structvalue"), require("bytes._representation").structs))

    local name = "nupp.runtime.provider.nativecrc"
    local symbols = {}
    local load = providerState.instance({[name] = true}, {["nupp.runtime.native"] = {C = symbols}})
    assert(rawequal(load(name), symbols))
end

-- base-passes: hot reload already publishes its exact module to generated code.
function M.reloadPublishesItsOwnTable()
    local reload = require("nupp.runtime.hotreload")
    assert(type(reload) == "table" and rawequal(reload, _G.__nuppHotReload))
end

-- base-passes: the browser provider owns the installed handler slots.
function M.browserInstallationRestoresItsProviderSlot()
    local name = "nupp.runtime.browser.suspension"
    local load = providerState.instance({[name] = true}, {["nupp.runtime.browser.effects"] = {}})
    local provider = load(name)
    local thread = coroutine.running()

    local function current()
        return thread == nil and provider._main or provider._installed[thread]
    end

    local original = current()
    local outer = provider.install({})
    local inner = load(name).install({})
    assert(rawequal(current(), inner))
    inner:close()
    assert(rawequal(current(), outer))
    outer:close()
    assert(rawequal(current(), original))
end

return M
