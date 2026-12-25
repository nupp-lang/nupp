-- The open-binding prerequisite is a separate project. None of its models can
-- reach the compiler's reflection/derive tables or the existing serde schema.
local json = require("testjson")
local fs = require("nupp.compiler.fs")

local HERE = require("helpers.paths").tests
local PROJECT = fs.absolute(HERE .. "/../bench/serde-spike/contracts")
local project = require("helpers.contractproject").open(PROJECT)

-- `nupp run FILE` and `nupp check --json FILE...` in this process, on one
-- project environment. A case whose answer needs a process of its own, such as
-- a cold runtime capability lookup, starts that process itself.
local function call(args)
    if args[1] == "run" then
        local ok, problem = pcall(project.run, args[2])
        return ok and 0 or 1, ok and "" or tostring(problem)
    elseif args[1] == "check" and args[2] == "--json" then
        local files = {}
        for i = 3, #args do
            files[#files + 1] = args[i]
        end
        local ok, diagnostics = project.check(files)
        return ok and 0 or 1, json.encode({ok = ok, diagnostics = diagnostics})
    end
    error("helpers.serdecontract runs only `run` and `check --json`: " .. table.concat(args, " "), 2)
end

return {call = call, PROJECT = PROJECT}
