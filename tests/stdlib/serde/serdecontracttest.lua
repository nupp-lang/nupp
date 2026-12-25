-- The serde contract package (bench/serde-spike/contracts): its programs run
-- and its negative fixtures are refused. A table of programs per case runs in
-- this process on one project environment; the few whose answer needs a
-- process of their own say so where they run.
local contract = require("helpers.serdecontract")
local call = contract.call
local json = require("testjson")
local M = {}

local function runs(file)
    local status, output = call({"run", file})
    assert(status == 0, file .. ": " .. output)
end

-- Each case's programs, run in order; every one has to succeed.
local PROGRAMS = {
    codecExtensionsReuseOperationsWithBoundedRetention = {"codec_extensions.nupp", "codec_cache_scope.lua"},
    typedStructureOperationsKeepConstructionAndSelectionChecked = {"structure.nupp"},
    declarationAccessPreservesConstructorsDefaultsAndPrivateStorage = {"access.nupp"},
    declarationBindingsRoundTripRecursiveRecordsAndExactCarriers = {"declaration.nupp"},
    streamingMembersStayOutsideFiniteSerialization = {"streaming.nupp"},
    indexedMappingsPreservePresenceFactoriesAndInspectableAccess = {"indexed.nupp"},
    owningDecodeResultsAndAbortedConstructionKeepCleanup = {"owned_decode.nupp"},
    syntaxRetainsNumbersAndValidatesSkippedValues = {"jsonsyntax.lua"},
    directOutputAndStructuredFailuresPreserveTheirContracts = {
        "buffer_output.nupp",
        "errors.nupp",
        "output_guards.nupp"
    },
    ordinaryProgramsNeedNoMappingTablesOrPreparation = {"ergonomics.nupp"},
    ordinaryBindingsUseDefaultJsonWithoutImplicitModelSelection = {"default_json.nupp"},
    declarationMappingsWhitelistRenameAndValidateConstruction = {"mapping.nupp"},
    scopedReadersRejectRetention = {"reader_scope.lua"},
    externalModelsRoundTripBothRepresentationsAndDocuments = {"rich.nupp"},
    documentContextsKeepTypedSchemaAndMemberValues = {"context.nupp"},
    richDocumentsRetainSemanticValuesAcrossReadersAndProfiles = {
        "documents.nupp",
        "model_document.nupp",
        "semantic_bridge.nupp",
        "scalars.lua",
        "document_scope.lua",
        "document_cache_scope.lua",
        "json_document_scope.lua",
        "selection.lua"
    },
    nativePersistenceKeepsExactTreesAndRestoresStoresTransactionally = {
        "native.nupp",
        "native_scope.lua",
        "native_owned.nupp"
    },
    typedViewsRetainBindingsAndSnapshotWithoutAliasing = {"view.nupp"},
    runtimeSmithyModelsKeepIdentitiesTraitsAndProtocolContexts = {"smithy.nupp"},
    protocolRoutingReusesBindingsAcrossBodiesHeadersAndQueries = {"routing.nupp"},
    loadedSmithyModelsShareTypedIndexedAndDocumentPolicies = {"smithy_access.nupp"},
    transportBackpressureAndCancellationRetainOwnedBytesOnly = {"transport_scope.lua"},
    independentOpenApiPoliciesKeepTheirOwnUnionAndPropertyRules = {"openapi.nupp"},
    protocolFieldIdentitiesRetainNamespacesAndWireTypes = {"protocolsyntax.nupp", "xmlassembly.nupp"},
    binaryCodecUsesSchemaDirectedNumbersTuplesAndOwnedUnknownFields = {"binarynumbers.nupp", "binarycodec.nupp"},
    xmlCodecSharesSmithyRecordsAndDocumentsWithOwnedSubtrees = {"xmlcodec.nupp"},
    protocolReadersCloseOnEveryExitAndCacheFailedSelections = {"protocol_scope.lua"},
}

for name, files in pairs(PROGRAMS) do
    M[name] = function()
        for _, file in ipairs(files) do
            runs(file)
        end
    end
end

-- Negative fixtures each refused with exactly one diagnostic of a code, or,
-- without a code, with output that names `says`.
local REFUSALS = {
    scopedReadersRejectAnEscapingReader = {file = "negative/reader-escape.nupp", code = "NUPP2603"},
    documentContextKeysAreTyped = {file = "negative/context-key.nupp", code = "NUPP2006"},
    typedViewsRefuseAnOwningView = {file = "negative/owning-view.nupp", says = "Copyable"},
}

for name, refusal in pairs(REFUSALS) do
    M[name] = function()
        local status, output = call({"check", "--json", refusal.file})
        assert(status ~= 0, output)
        if refusal.code then
            local checked = json.decode(output)
            assert(#checked.diagnostics == 1, output)
            assert(checked.diagnostics[1].code == refusal.code, output)
        else
            assert(output:find(refusal.says, 1, true), output)
        end
    end
end

function M.reflectionGraphsCannotBeReplacedThroughCheckedViews()
    for _, name in ipairs({"reflection-mutation.nupp", "reflection-nested-mutation.nupp"}) do
        local status, output = call({"check", "--json", "negative/" .. name})
        assert(status ~= 0, output)
        local checked = json.decode(output)
        assert(not checked.ok and #checked.diagnostics > 0, output)
        for _, diagnostic in ipairs(checked.diagnostics) do
            assert(diagnostic.severity == "error", output)
        end
    end
end

function M.retainedDataAndCopyableBindingsRejectOwners()
    local names = {
        "owning-copyable-binding.nupp",
        "owning-context.nupp",
        "owning-projection.nupp",
        "owning-witness.nupp"
    }
    local args = {"check", "--json"}
    for _, name in ipairs(names) do
        args[#args + 1] = "negative/" .. name
    end
    local status, output = call(args)
    local checked = json.decode(output)
    assert(status ~= 0, output)
    -- Retaining an owner is refused at the Copyable bound; what an owner left
    -- unconsumed afterwards also says is not this contract's business.
    local refused = {}
    for _, diagnostic in ipairs(checked.diagnostics) do
        local expected = diagnostic.file:match("owning%-witness.nupp$") and "NUPP2001" or "NUPP2116"
        if diagnostic.code == expected then
            refused[diagnostic.file:match("([^/\\]+)$")] = true
        end
    end
    for _, name in ipairs(names) do
        assert(refused[name], "missing refusal: " .. name .. "\n" .. output)
    end
end

function M.bindingsAreInvariant()
    local expected = {["widen.nupp"] = "NUPP2001", ["narrow.nupp"] = "NUPP2002",}
    local status, output = call({"check", "--json", "negative/widen.nupp", "negative/narrow.nupp"})
    assert(status ~= 0, "negative contracts passed")
    local checked = json.decode(output)
    assert(checked.ok == false, output)
    local seen = {}
    for _, diagnostic in ipairs(checked.diagnostics) do
        local name = diagnostic.file:match("([^/\\]+)$")
        assert(expected[name] == diagnostic.code and diagnostic.severity == "error", output)
        assert(not seen[name], output)
        seen[name] = true
    end
    for name in pairs(expected) do
        assert(seen[name], "missing refusal: " .. name .. "\n" .. output)
    end
end

function M.externalMembersEraseBehindACheckedBinding()
    local status, output = call({
        "check",
        "--json",
        "erasure.nupp",
        "src/contract/dispatch.nupp",
        "src/contract/render.nupp",
        "src/example/model.nupp",
        "src/example/other.nupp"
    })
    assert(status == 0, output)
    local checked = json.decode(output)
    assert(checked.ok and #checked.diagnostics == 0, output)
end

-- Programs whose answer depends on a fresh runtime: a cold capability lookup
-- (erasure removes the 64-bit carrier deliberately), and debug's type
-- witnesses and lazy schema extensions. Each runs in a process of its own.
local FRESH = {
    externalMembersEraseInAFreshRuntime = {"erasure.nupp"},
    declarationBindingsCheckCarrierCapabilitiesBeforeReading = {"declaration_capabilities.nupp"},
    debugKeepsItsOwnPolicyAndReleasesLazySchemaExtensions = {"debug.nupp", "debug_scope.lua"},
}

for name, files in pairs(FRESH) do
    M[name] = function()
        local nupp = require("nupp.compiler.fs").absolute(require("helpers.paths").tests .. "/../bin/nupp")
        for _, file in ipairs(files) do
            local status, output = require("nupp.compiler.process").capture({nupp, "run", file}, {
                cwd = contract.PROJECT
            })
            assert(status == 0, file .. ": " .. output)
        end
    end
end

return M
