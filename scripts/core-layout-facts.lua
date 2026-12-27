-- Writes the runtime's facts to the file named, but with none of its raises,
-- for a compiler that can't hold the whole runtime (scripts/core-self-build).
--
-- Every runtime module is checked whatever its roots are, so one small root
-- gives each layout. Only the raises need a closure over every function.
local guestbuild = require("nupp.core.guestbuild")
local service = require("nupp.compiler.vm.nativeservice")
local codec = require("nupp.compiler.project.nativeplaincodec")

local SMALL_ROOT = "nupp.runtime.core.guestscope"

local fixtures, roots = guestbuild.runtimeUnits(assert(os.getenv("NUPP_COMPILER_ROOT")), false)
local small
for _, root in ipairs(roots) do
    if root[1] == SMALL_ROOT then
        small = small or root
    end
end
assert(small, "the runtime has no root in " .. SMALL_ROOT)
local facts = guestbuild.catalogRuntimeFacts(service.buildUnits(fixtures, {small}, {}))
facts.raises = {}

local output = assert(io.open(arg[1], "wb"))
assert(output:write(codec.encode(facts, true)))
assert(output:close())
