-- CLI smoke for open-binding contracts.
local contract = require("helpers.serdecontract")
local call = contract.call
local json = require("testjson")
local M = {}

function M.externalMembersEraseBehindACheckedBinding()
    local status, output = call({
        "check",
        "--json",
        "erasure.nupp",
        "src/contract/dispatch.nupp",
        "src/contract/render.nupp",
        "src/example/model.nupp",
        "src/example/other.nupp"
    })
    assert(status == 0, output)
    local checked = json.decode(output)
    assert(checked.ok and #checked.diagnostics == 0, output)
    -- The program deliberately removes the 64-bit carrier. Its answer depends
    -- on a cold runtime capability lookup, so it runs in a process of its own.
    local nupp = require("nupp.compiler.fs").absolute(require("helpers.paths").tests .. "/../bin/nupp")
    status, output = require("nupp.compiler.process").capture({nupp, "run", "erasure.nupp"}, {cwd = contract.PROJECT})
    assert(status == 0, output)
end

return M
