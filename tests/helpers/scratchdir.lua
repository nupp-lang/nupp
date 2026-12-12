-- A directory of a test's own, made and removed in this process: a shell
-- `mkdir` or `rm -rf` is a process start, and a suite makes one per case.
local fs = require("nupp.compiler.fs")

local M = {}

-- A fresh, empty directory.
function M.make()
    local dir = os.tmpname()
    os.remove(dir)
    assert(fs.mkdir(dir), "no scratch directory at " .. dir)

    return dir
end

-- A fresh directory holding `files`, a map from a name directly in it to the
-- file's text.
function M.holding(files)
    local dir = M.make()
    for name, text in pairs(files) do
        assert(fs.writeFile(dir .. "/" .. name, text))
    end

    return dir
end

-- Removes `dir` and everything in it, such as the cache a check leaves there.
function M.remove(dir)
    local entries = {}
    for name, kind in fs.children(dir) do
        entries[#entries + 1] = {name, kind}
    end
    for _, entry in ipairs(entries) do
        local path = dir .. "/" .. entry[1]
        if entry[2] == "directory" then
            M.remove(path)
        else
            os.remove(path)
        end
    end
    os.remove(dir)
end

return M
