local tagged = require("nupp.compiler.vm.taggedprofile")
local guestbuild = require("nupp.core.guestbuild")
local producer = require("nupp.core.guestprogramproducer")

local forVersion = tagged.forVersion
local eliminate = os.getenv("NUPP_RECORD_SCALARS") ~= "0"
tagged.forVersion = function(version)
    return forVersion(version, eliminate)
end

guestbuild.singleProgram()
local fixture = os.getenv("NUPP_RECORD_FIXTURE") or "bench/allocation-elimination/pcm-meter"
local case = guestbuild.declareProgram(fixture)
local output = assert(io.open(assert(os.getenv("NUPP_RECORD_OUTPUT")), "wb"))
assert(output:write(producer.bundle(case, 1024 * 1024)))
assert(output:close())
