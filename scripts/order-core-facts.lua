local codec = require("nupp.compiler.project.nativeplaincodec")

local input = assert(io.open(arg[1], "rb"))
local facts = codec.decode(assert(input:read("*a")))
assert(input:close())

local output = assert(io.open(arg[2], "wb"))
assert(output:write(codec.encode(facts, true)))
assert(output:close())

local compatible, reason = pcall(function()
    require("nupp.core.guestartifact").checkCatalogFacts(facts.facts)
    -- Builders from before the zstd binding lower the provider but leave
    -- its foreign calls unresolved. That image can build its replacement,
    -- but must never become the compiler that runs user programs.
    local zstd = require("bytes").compress("zstd")
    assert(zstd:decompress(zstd:compress("probe")) == "probe", "unusable zstd binding")
end)
if not compatible then
    local refusal = assert(io.open(arg[3], "wb"))
    assert(refusal:write(tostring(reason), "\n"))
    assert(refusal:close())
end
