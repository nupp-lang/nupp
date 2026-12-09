-- Compiles a guest case's checked program through the tagged profile alone,
-- every owner lowered by functiongraph, and answers the compiled program: the
-- side a case built by the partial evaluator (evaluated.lua) is held to
-- (the pe cases ending in Lowered, with their pe*test suites).
local programgraph = require("nupp.compiler.vm.programgraph")
local tagged = require("nupp.compiler.vm.taggedprofile")

return function(catalog)
    return programgraph.compile(catalog, tagged.forVersion(8))
end
