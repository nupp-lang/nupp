-- A Lua suite of the core guests' testrunner case (tests/core/guests/run.lua)
-- that loads a helper chunk: modules instanced through helpers.providerstate,
-- and factories called through references held apart from their modules.
local state = require("helpers.providerstate")
local M = {}

function M.aDeclarationLoadsWithoutItsImplementation()
    local load = state.instance({["io.internal.pathtypes"] = true}, nil, {
        ["io.internal.path"] = function()
            error("loading a Path declaration loaded its implementation")
        end
    })
    assert(type(load("io.internal.pathtypes").Path.of) == "function")
end

function M.heldFactoriesStayCallable()
    local io = require("nupp.runtime.standardio")
    local read = io.Reader.of
    local source = read("held factory")
    assert(source:read(4) == "held")
    source:close()
    local path = io.Path.of
    assert(path("src", "main.nupp") == path("src", "main.nupp"), "the path factory retains interning")
end

return M
