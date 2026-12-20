-- Run the GPU provider cases directly on the verified compiler seed. Avoid
-- rebuilding the compiler project merely to run an isolated provider suite.
package.path = "tests/?.lua;tests/?/init.lua;" .. package.path
local memory = require("nupp.runtime.provider.wgpumemory")
local json = require("nupp.codec.json.provider")
local abiPath = assert(os.getenv("NUPP_WGPU_ABI"), "NUPP_WGPU_ABI is required")
local abiFile = assert(io.open(abiPath, "rb"))
local expected = assert(json.decode(abiFile:read("*a")))
abiFile:close()
local declared = memory.layoutinfo()
local layoutCount = 0
for name, wanted in pairs(expected) do
    local actual = assert(declared[name], "missing Nupp layout " .. name)
    assert(actual.size == wanted.size and actual.alignment == wanted.alignment, "GPU ABI size mismatch: " .. name)
    for field, offset in pairs(actual.fields) do
        assert(wanted.fields[field] == offset, "GPU ABI field mismatch: " .. name .. "." .. field)
    end
    for field in pairs(wanted.fields) do
        assert(actual.fields[field] ~= nil, "missing Nupp field " .. name .. "." .. field)
    end
    layoutCount = layoutCount + 1
end
for name in pairs(declared) do
    assert(expected[name] ~= nil, "missing header layout " .. name)
end
print("GPU ABI: all " .. layoutCount .. " layouts match pinned headers")
local suite = dofile("tests/stdlib/io/gpu/gpudevicetest.lua")
local names = {}
for name, body in pairs(suite) do
    if type(body) == "function" then
        names[#names + 1] = name
    end
end
assert(
    #names > 0 and type(suite.adapterComputeRoundTripWhenAvailable) == "function",
    "GPU conformance cases are missing"
)
table.sort(names)
local failures = 0
for _, name in ipairs(names) do
    local ok, message = pcall(suite[name])
    print((ok and "PASS " or "FAIL ") .. name .. (ok and "" or ": " .. tostring(message)))
    if not ok then
        failures = failures + 1
    end
end
assert(failures == 0, tostring(failures) .. " GPU conformance failures")
assert(
    package.loaded["nupp.runtime.provider.wgpurender"] == nil,
    "compute-only GPU conformance loaded the render bindings"
)
print("GPU conformance: " .. #names .. " passed")
