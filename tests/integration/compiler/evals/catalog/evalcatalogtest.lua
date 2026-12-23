local M = {}
function M.keepsRunnableDiagnosticsInTheConcurrentCorpusScan()
    local root = require("helpers.paths").root
    local project = require("helpers.contractproject").open(root)
    local output = project.run("tests/fixtures/evals/catalog.nupp", true)
    assert(output:has("evaluation harness self-test passed"), output)
end

return M
