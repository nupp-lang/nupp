-- Emits the linked ARM64 runtime's assembler input through the checked
-- compiler. The caller selects the platform assembler and bridge.
local root = assert(os.getenv("NUPP_COMPILER_ROOT"))
local target = assert(arg[1], "ARM64 target required")
local output = assert(arg[2], "output directory required")
local fs = require("nupp.compiler.fs")
local factsPath = os.getenv("NUPP_CORE_RUNTIME_FACTS")

local function publishFacts(facts)
    local pending = factsPath .. ".tmp"
    local codec = require("nupp.compiler.project.nativeplaincodec")
    assert(fs.writeFile(pending, codec.encode(facts, true)))
    assert(os.rename(pending, factsPath))
end

local assembly = assert(io.open(output .. "/runtime.s", "wb"))
local count, header = require("nupp.core.armruntime").emit(
    root,
    target,
    function(text)
        assert(assembly:write(text))
    end,
    factsPath and publishFacts
)
assert(assembly:close())
assert(fs.writeFile(output .. "/runtime-layout.h", header))
if arg[3] then
    local transport = require("nupp.core.transportbundle")
    local legacy = assert(fs.readFile(arg[3]))
    assert(fs.writeFile(output .. "/compiler.catalog.bundle", transport.promoteBootstrap(legacy)))
end
io.stderr:write(("nupp: selected %d ARM64 runtime functions\n"):format(count))
