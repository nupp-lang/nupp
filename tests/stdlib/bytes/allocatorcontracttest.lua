local contractproject = require("helpers.contractproject")
local root = require("helpers.paths").absoluteTests .. "/fixtures/allocator-contract"
local project = contractproject.open(root)
local M = {}

function M.growableStorageUsesBothProviders()
    project.run("src/main.nupp")
end

function M.systemArenaAndLimitUseMatchingCleanup()
    project.run("src/providers.nupp")
end

function M.blockCannotCloseWhileItsViewIsLive()
    local ok, diagnostics = project.check({"invalid/borrowafterclose.nupp"})
    assert(not ok and #diagnostics == 1, "expected the live view to prevent closing the block")
    assert(diagnostics[1].code == "NUPP2602", diagnostics[1].message)
end

return M
