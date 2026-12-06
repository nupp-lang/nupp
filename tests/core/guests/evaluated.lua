-- Compiles a guest case's checked program with its entry module's functions
-- built by the partial evaluator (case peRecords, perecordstest) and every
-- other owner by the tagged profile, and answers the compiled program. Every
-- function owner of the entry module must be the evaluator's.
--
-- guestbuild loads this from the tests rather than requiring the evaluator,
-- so nothing under src/ reaches it (pewiringtest).
local coreform = require("nupp.compiler.pe.coreform")
local evaluate = require("nupp.compiler.pe.evaluate")
local programgraph = require("nupp.compiler.vm.programgraph")

return function(catalog)
    local module = catalog.modules[#catalog.modules]
    local core = coreform.desugar(module.parsed.root, module.path)
    local evaluated = {}
    local profile = evaluate.programProfile(core, {module = module.name, path = module.path}, evaluated)
    local compiled = programgraph.compile(catalog, profile)
    for _, owner in ipairs(catalog.owners) do
        if owner.kind == "function" and owner.scope.name == module.name then
            assert(evaluated[owner.id] == true, owner.name .. " was not evaluated: " .. tostring(evaluated[owner.id]))
        end
    end

    return compiled
end
