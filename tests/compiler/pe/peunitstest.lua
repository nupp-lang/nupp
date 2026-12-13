-- The runtime's native units routed between the partial evaluator and
-- `functiongraph` (nupp.compiler.pe.units): every unit of the runtime's
-- service closure is lowered through `units.graph`, a unit the evaluator
-- builds verifies and selects under the owned backend, and the route
-- summary records which lowering built each unit and why the evaluator
-- refused the rest.
local test = require("assert")
local paths = require("helpers.paths")
local graph = require("nupp.compiler.vm.graph")
local service = require("nupp.compiler.vm.nativeservice")
local guestbuild = require("nupp.core.guestbuild")
local units = require("nupp.compiler.pe.units")
local basegraph = require("nupp.compiler.vm.nativegraph")
local cleanup = require("nupp.compiler.vm.nativecleanup")
local sink = require("nupp.compiler.s0.nativegraph")
local fs = require("nupp.compiler.fs")
local M = {}

local REPORT = paths.root .. "/build/pe-units-measure.md"

-- The fewest units the evaluator builds: the count only goes up.
local FLOOR = 500

local routed

-- Every unit of the runtime lowered once, as the unit runner lowers it.
local function runtime()
    if routed ~= nil then
        return routed
    end
    local fixtures, roots, handlers = guestbuild.runtimeUnits(paths.root, false)
    local built = service.buildUnits(fixtures, roots, handlers)
    local scoped = cleanup.profile(basegraph)
    local owners = service.owners(built.catalog)
    local resolved = {}
    for _, owner in ipairs(owners) do
        local name = owner.scope.name .. "." .. owner.name
        owner.nativeABI = handlers[name] and "handler" or "leaf"
        local options = service.options(built.catalog, owner)
        local profile = service.needsCleanup(service.signature(owner, options)) and scoped or basegraph
        resolved[name] = {graph = units.graph(owner, options, profile), owner = owner}
    end
    routed = {built = built, owners = owners, resolved = resolved, summary = units.summary(owners)}

    return routed
end

function M.everyUnitTakesOnePathAndTheSummaryCountsThem()
    local r = runtime()
    local made = r.summary
    test.eq(made.format, units.FORMAT)
    test.eq(made.units, #r.owners, "every unit is routed")
    test.eq(made.evaluator + made.functiongraph, made.units)
    local refused = 0
    for _, reason in ipairs(made.reasons) do
        refused = refused + reason.count
    end
    test.eq(refused, made.functiongraph, "every unit functiongraph built has one reason")
    local lines = {
        "# Runtime units by lowering",
        "",
        (
            "%d of %d units through the evaluator, %d through functiongraph."
        ):format(made.evaluator, made.units, made.functiongraph),
        "",
        "| Units | Refusal |",
        "| ---: | --- |"
    }
    for _, reason in ipairs(made.reasons) do
        lines[#lines + 1] = ("| %d | %s |"):format(reason.count, (reason.reason:gsub("|", "\\|"):gsub("\n", " ")))
    end
    fs.mkdir(paths.root .. "/build")
    fs.writeFile(REPORT, table.concat(lines, "\n") .. "\n")
    fs.writeFile(paths.root .. "/build/pe-units-measure.json", require("serde.json").encodevalue(made))
    assert(made.evaluator >= FLOOR, "the evaluator builds " .. made.evaluator .. " units, fewer than " .. FLOOR)
end

function M.evaluatedUnitsVerifyAndSelect()
    local r = runtime()
    local context = r.built.session.module("nupp.runtime.core.context")
    for _, owner in ipairs(r.owners) do
        if units.taken(owner) == true then
            local name = owner.scope.name .. "." .. owner.name
            local item = r.resolved[name]
            local ok, problem = pcall(graph.verify, item.graph)
            assert(ok, name .. ": " .. tostring(problem))
            local selected, why = pcall(
                sink.compilerGraph,
                item.graph,
                owner.name,
                owner,
                r.resolved,
                owner.nativeABI == "handler" and context or nil
            )
            assert(selected, name .. ": " .. tostring(why))
        end
    end
end

return M
