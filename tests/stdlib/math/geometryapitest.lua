-- The proposed `math.geometry` API, checked before the library is built: the
-- example in tests/fixtures/geometry-api declares the everyday-geometry
-- spec's types, families, returned and destination forms and alias rules,
-- reads back their layouts, and runs the worked examples of its conventions
-- and exceptional inputs against their expected results.
local fs = require("nupp.compiler.fs")
local contractproject = require("helpers.contractproject")

local regex = require("regex")
local ROOTPATTERN = regex.compile([=[(?s)^@(.*)[/\\]]=])
local ROOT = fs.absolute(assert(ROOTPATTERN:find(debug.getinfo(1, "S").source)?.:get(1)) .. "/../../..")

local M = {}

local function project()
    return contractproject.open(ROOT .. "/tests/fixtures/geometry-api")
end

local SOURCES = {
    "src/main.nupp",
    "src/layouts.nupp",
    "src/conventions.nupp",
    "src/example/geometry/f64.nupp",
    "src/example/geometry/f32.nupp"
}

function M.apiChecks()
    local ok, diagnostics = project().check(SOURCES)
    assert(ok and #diagnostics == 0, diagnostics[1] and diagnostics[1].message)
end

function M.overlappingDestinationsAreRefused()
    local ok, diagnostics = project().check({"refused/overlap.nupp"})
    assert(not ok, "an overlapping destination checks clean")
    local lines = {}
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.code == "NUPP2607", diagnostic.code .. ": " .. diagnostic.message)
        lines[diagnostic.range.start.line] = true
    end
    for _, line in ipairs({9, 10, 13, 16}) do
        assert(lines[line], "no NUPP2607 on line " .. line)
    end
end

function M.layoutsAndWorkedExamplesHold()
    project().run("src/main.nupp")
end

function M.standardOperationsCheckAndRunInBothPrecisions()
    local vectors = contractproject.open(ROOT .. "/tests/fixtures/geometry-operations")
    local ok, diagnostics = vectors.check({"src/main.nupp"})
    assert(ok and #diagnostics == 0, diagnostics[1] and diagnostics[1].message)
    vectors.run("src/main.nupp")
end

function M.standardOperationsRejectOverlappingDestinations()
    local vectors = contractproject.open(ROOT .. "/tests/fixtures/geometry-operations")
    local ok, diagnostics = vectors.check({"refused/overlap.nupp"})
    assert(not ok and #diagnostics == 6, diagnostics[1] and diagnostics[1].message)
    for _, diagnostic in ipairs(diagnostics) do
        assert(diagnostic.code == "NUPP2607", diagnostic.code .. ": " .. diagnostic.message)
    end
end

-- base-passes: the analytic references verify geometry already on the base.
function M.geometryMatchesIndependentNumericalReferences()
    local geometry = contractproject.open(ROOT .. "/tests/fixtures/geometry-operations")
    local ok, diagnostics = geometry.check({"src/reference.nupp"})
    assert(ok and #diagnostics == 0, diagnostics[1] and diagnostics[1].message)
    geometry.run("src/reference.nupp")
end

-- base-passes: these precision and failure contracts already hold on the base.
function M.geometryPreservesItsFloatingPointAndFailureContracts()
    local geometry = contractproject.open(ROOT .. "/tests/fixtures/geometry-operations")
    local ok, diagnostics = geometry.check({"src/edgecases.nupp"})
    assert(ok and #diagnostics == 0, diagnostics[1] and diagnostics[1].message)
    geometry.run("src/edgecases.nupp")
end

return M
