local project = require(
    "helpers.contractproject"
).open(require("helpers.paths").absoluteTests .. "/fixtures/partition-workloads")

local M = {}

function M.serialAndCopiedWorkerJobsProduceTheSameRows()
    project.run("src/main.nupp")
end

return M
