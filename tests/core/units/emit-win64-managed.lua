-- Emit the fixed Win64 services from the reviewed startup snapshot.
-- Run from the checkout root with NUPP_COMPILER_ROOT naming the staged sources.
local nativegraph = require("nupp.compiler.s0.nativegraph")
local json = require("serde.json")
local out = assert(arg[1], "output directory required")
local generated = nativegraph.emitWin64Startup()
local count = 0
for _ in pairs(generated.entries) do
    count = count + 1
end
assert(count == 12, "Win64 startup entry count changed")
assert(#generated.imports == 25, "Win64 startup import count changed")
local required = {nupp_http_scope_detach = false, nuppnetdetach = false, calloc = false, getenv = false, write = false}
for _, import in ipairs(generated.imports) do
    local name = import.name:match("[^%z]+$")
    if required[name] ~= nil then
        required[name] = true
    end
end
for name, present in pairs(required) do
    assert(present, "Win64 startup import missing: " .. name)
end

local function write(file, text)
    local output = assert(io.open(out .. "/" .. file, "wb"))
    assert(output:write(text))
    assert(output:close())
end

write("services.s", generated.assembly)
write("links.json", json.encodevalue({entries = generated.entries, imports = generated.imports}))
print(("emitted %d Win64 startup entries and %d external imports"):format(count, #generated.imports))
