-- Run from the repository root:
-- ./bin/nupp run scripts/module-exports.lua [--write] [--record-namespace] FILE...
local refactor = require("nupp.tools.moduleexports")
local write = false
local recordNamespace = false
local paths = {}
for _, path in ipairs(arg) do
    if path == "--write" then
        write = true
    elseif path == "--record-namespace" then
        recordNamespace = true
    else
        paths[#paths + 1] = path
    end
end
for _, path in ipairs(paths) do
    local file = assert(io.open(path, "rb"))
    local source = file:read("*a")
    file:close()
    local result = refactor.plan(source, recordNamespace)
    if result.edits then
        if write then
            file = assert(io.open(path, "wb"))
            file:write(result.source)
            file:close()
        end
        io.write((write and "converted" or "ready") .. "\t" .. path .. "\n")
    else
        io.write("review\t" .. path .. "\t" .. result.reason .. "\n")
    end
end
