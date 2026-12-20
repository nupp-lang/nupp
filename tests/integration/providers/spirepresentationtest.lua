local testAssert = require("assert")
local fixtures = require("helpers.providerstate")
local M = {}

local function runtime(storage)

    return fixtures.instance(
        {['bytes._representation'] = true, ['nupp.runtime.storage'] = true, ['nupp.runtime.structvalue'] = true,},
        -- The VM binds its storage provider by name rather than selecting one.
        {['nupp.vm.storagebinding'] = storage}
    )
end

function M.facadesRetainSelectedRepresentationMembers()
    local allocateBytes = function()
        return 'allocated'
    end
    local structs = {}
    local storage = {representation = 'native', structs = structs, allocbytes = allocateBytes}
    local load = runtime(storage)

    assert(load('nupp.runtime.storage').allocateBytes == allocateBytes)
    assert(storage.allocateBytes == nil, 'the implementation has no preceding public allocation key')
    assert(load('nupp.runtime.structvalue') == structs)
end

-- base-passes: byte storage and arrays already share these private span constructors.
function M.spanKeepsItsPrivateStorageHooks()
    local span = require("nupp.mem.span")
    for _, name in ipairs({
        "__foreignByteSpan",
        "__foreignByteWriteSpan",
        "__foreignSpan",
        "__arrayRead",
        "__arrayWrite",
        "__columnRead",
        "__columnWrite",
        "__sharedRef"
    }) do
        local hook = rawget(span, name)
        testAssert.eq(type(hook), "function", name)
        testAssert.eq(rawget(require("nupp.mem.span"), name), hook, name)
    end
end

function M.missingStorageStructsUseTheTableFallback()
    local load = runtime({representation = 'native'})
    assert(load('nupp.runtime.structvalue').referencevalued)
end

function M.incompatibleStorageIsRejectedBeforeUse()
    local load = runtime({representation = 'linear32'})
    local ok, problem = pcall(load, 'bytes._representation')
    assert(not ok and tostring(problem):find('target requires native pointer storage', 1, true))
end

return M
