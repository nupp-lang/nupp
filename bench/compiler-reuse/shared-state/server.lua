-- The sharing pilot's server as a process: `tests/helpers/sharedserver.lua`
-- serving the project at SCS_ROOT on the local socket SCS_SOCKET until it is
-- told to stop. One JSON line per piece of work goes to SCS_LOG, saying where
-- its time went; "ready" goes to stdout once the socket is listening and the
-- session is built.
local checkout = assert(os.getenv("SCS_CHECKOUT"))
local shared = dofile(checkout .. "/tests/helpers/sharedserver.lua")
local json = require("serde.json")

local log = assert(io.open(assert(os.getenv("SCS_LOG")), "ab"))
local stop = assert(os.getenv("SCS_STOP"))
local eviction = os.getenv("SCS_EVICT") or ""
local server = shared.new({
    root = assert(os.getenv("SCS_ROOT")),
    listen = {path = assert(os.getenv("SCS_SOCKET"))},
    log = function(record)
        log:write(json.encodevalue(record), "\n")
        log:flush()
    end,
})
io.write("ready\n")
io.stdout:flush()
-- The harness asks the server to stop by creating SCS_STOP, which costs one
-- file check per idle turn rather than a signal handler.
-- While idle it logs its own CPU time once a second, which is how the harness
-- measures idle CPU without reading another process.
local clock = require("nupp.runtime.provider.wallclock")
local idle = 0
local reported = 0
while true do
    if server.step(50) then
        idle = 0
    else
        idle = idle + 1
        local now = clock.now()
        if now - reported >= 1000 then
            reported = now
            log:write(json.encodevalue({kind = "status", at = now, cpu = os.clock()}), "\n")
            log:flush()
        end
        if idle % 4 == 0 then
            local request = eviction ~= "" and io.open(eviction, "rb")
            if request then
                request:close()
                server.evict()
                collectgarbage("collect")
                assert(os.remove(eviction))
            end
            local file = io.open(stop, "rb")
            if file then
                file:close()
                break
            end
        end
    end
end
server.close(os.getenv("SCS_PERSIST") == "1")
log:close()
