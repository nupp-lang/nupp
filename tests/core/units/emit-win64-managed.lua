-- Emit the fixed x64 services from the reviewed startup snapshot.
-- Run from the checkout root with NUPP_COMPILER_ROOT naming the staged sources.
local nativegraph = require("nupp.compiler.s0.nativegraph")
local json = require("serde.json")

local regex = require("regex")
local NAMEPATTERN = regex.compile([[[^\x00]+$]])
local out = assert(arg[1], "output directory required")
local linux = arg[2] == "linux-x64"
assert(arg[2] == nil or linux, "expected linux-x64 or no target argument")
local target = linux and "Linux x64" or "Win64"
local generated = linux and nativegraph.emitLinuxX64Startup() or nativegraph.emitWin64Startup()
local count = 0
for _ in pairs(generated.entries) do
    count = count + 1
end
assert(count == 12, target .. " startup entry count changed")
assert(#generated.imports == (linux and 26 or 25), target .. " startup import count changed")
local required = {nupp_http_scope_detach = false, nuppnetdetach = false, calloc = false, getenv = false, write = false}
if linux then
    required.nupp_core_page_size = false
    required.nupp_core_map_pages = false
    required.nupp_core_release_pages = false
end
for _, import in ipairs(generated.imports) do
    local name = NAMEPATTERN:find(import.name)?.text
    if required[name] ~= nil then
        required[name] = true
    end
end
for name, present in pairs(required) do
    assert(present, target .. " startup import missing: " .. name)
end

local function write(file, text)
    local output = assert(io.open(out .. "/" .. file, "wb"))
    assert(output:write(text))
    assert(output:close())
end

write("services.s", generated.assembly)
write("links.json", json.encodevalue({entries = generated.entries, imports = generated.imports}))
print(("emitted %d %s startup entries and %d external imports"):format(count, target, #generated.imports))
