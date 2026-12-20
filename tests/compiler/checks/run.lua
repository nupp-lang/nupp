local started = os.monotonic()
package.path = "tests/?.lua;tests/?/init.lua;" .. package.path
local runner = require("compiler.checks.runner")
local name = assert(arg[1], "a compiler check name is required")
assert(name:match("^[%a][%w%-]*$"), "invalid compiler check name")
local descriptor = dofile("tests/compiler/checks/" .. name .. ".check.lua")
local journal = arg[2] and assert(io.open(arg[2], "wb"))
local check = runner.new(os.monotonic, started, 60000, journal and function(event, case)
    journal:write(event, "\t", case, "\n")
    journal:flush()
end)
descriptor.run(check)
if journal then
    journal:close()
end
check:finish(descriptor.floor, function(row)
    io.stderr:write(row)
end)
