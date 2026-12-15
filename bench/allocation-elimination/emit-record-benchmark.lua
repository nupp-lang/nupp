local route = require("nupp.compiler.pe.route")
local guestbuild = require("nupp.core.guestbuild")
local producer = require("nupp.core.guestprogramproducer")

local profile = route.profile
local keepRecords = os.getenv("NUPP_RECORD_SCALARS") == "0"
route.profile = function(options)
    local chosen = {keepRecords = keepRecords}
    for key, value in pairs(options or {}) do
        chosen[key] = value
    end

    return profile(chosen)
end

guestbuild.singleProgram()
local fixture = os.getenv("NUPP_RECORD_FIXTURE") or "bench/allocation-elimination/pcm-meter"
local case = guestbuild.declareProgram(fixture)
local output = assert(io.open(assert(os.getenv("NUPP_RECORD_OUTPUT")), "wb"))
assert(output:write(producer.bundle(case, 1024 * 1024)))
assert(output:close())
