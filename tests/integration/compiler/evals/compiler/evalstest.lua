local HERE = require("helpers.paths").absoluteTests
local incli = require("helpers.incli")

local M = {}

function M.theEvaluationHarnessIsImplementedAndTestedInNupp()
    local status, _, _, text = incli.run({"run", "tests/fixtures/evals/compiler.nupp"}, {
        cwd = HERE .. "/..",
        descriptors = true,
        merge = true
    })
    assert(status == 0, "the Nupp evaluation self-test failed: " .. text)
    assert(text:find("evaluation harness self-test passed", 1, true), text)
end

return M
