-- The geometry controls: the Tecs camera matrices, scalar dot and cross chains,
-- and batch point and bounds transforms, written as game code writes them today
-- and run against their current outputs. The geometry library is measured
-- against these, so they stay as they are while the library changes.
local fs = require("nupp.compiler.fs")

local regex = require("regex")
local ROOTPATTERN = regex.compile([=[(?s)^@(.*)[/\\]]=])
local ROOT = fs.absolute(assert(ROOTPATTERN:find(debug.getinfo(1, "S").source)?.:get(1)) .. "/../../..")

local M = {}

local function project()
    return require("helpers.contractproject").open(ROOT .. "/tests/fixtures/geometry-controls")
end

function M.controlsCheck()
    local ok, diagnostics = project().check({"src/main.nupp", "src/camera.nupp", "src/chains.nupp", "src/batch.nupp"})
    assert(ok, diagnostics[1] and diagnostics[1].message)
end

function M.controlsReproduceTheirOutputs()
    project().run("src/main.nupp")
end

function M.cameraAdapterPreservesTheControlConvention()
    local camera = project()
    local ok, diagnostics = camera.check({"src/cameraadapter.nupp"})
    assert(ok, diagnostics[1] and diagnostics[1].message)
    camera.run("src/cameraadapter.nupp")
end

function M.cameraFixtureKeepsItsMatricesWhenUsingGeometry()
    local camera = project()
    local ok, diagnostics = camera.check({"src/camerareplacement.nupp"})
    assert(ok, diagnostics[1] and diagnostics[1].message)
    camera.run("src/camerareplacement.nupp")
end

return M
