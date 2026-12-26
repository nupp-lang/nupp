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
-- The cases are the GPU device suites, run by the test runner as any suite is:
-- fresh, so no passing result from an earlier run answers for this adapter,
-- with NUPP_REQUIRE_GPU making a missing adapter a failure rather than a skip.
-- Each suite's afterAll fails when a compute-only run loaded the render
-- bindings.
local SUITES = {"gpudevicetest", "gpusnapshottest", "gpuspirvtest"}
local command = "sh bin/nupp test --fresh --json --no-color --jobs=1 " .. table.concat(SUITES, " ")
local pipe = assert(io.popen(command, "r"))
local output = pipe:read("*a")
local exited, _, status = pipe:close()
local decoded, report = pcall(json.decode, output)
report = decoded and report or nil
assert(type(report) == "table" and type(report.tests) == "table", "the GPU suites wrote no report")
local ran, failures = {}, 0
for _, case in ipairs(report.tests) do
    local passed = case.status == "passed"
    ran[case.suite .. "/" .. case.name] = passed
    local failure = case.failure and case.failure.message or case.status
    print(
        (
            passed and "PASS " or "FAIL "
        ) .. case.suite .. "." .. case.name .. (passed and "" or ": " .. tostring(failure))
    )
    if not passed then
        failures = failures + 1
    end
end
assert(
    #report.tests > 0 and ran["gpudevicetest/adapterComputeRoundTripWhenAvailable"] ~= nil,
    "GPU conformance cases are missing"
)
for _, suite in ipairs(SUITES) do
    local found = false
    for name in pairs(ran) do
        found = found or name:sub(1, #suite + 1) == suite .. "/"
    end
    assert(found, "GPU conformance suite " .. suite .. " ran no case")
end
assert(failures == 0, tostring(failures) .. " GPU conformance failures")
assert(exited and status == 0, "the GPU suites exited with status " .. tostring(status))
print("GPU conformance: " .. #report.tests .. " passed")
