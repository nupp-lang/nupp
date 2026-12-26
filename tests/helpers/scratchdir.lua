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

-- Copies every file under `source` to the same place under `destination`, as
-- `cp -R source/. destination` does, making the directories it needs.
function M.copyTree(source, destination)
    assert(fs.mkdir(destination), "no directory at " .. destination)
    for _, path in ipairs(fs.listFiles(source)) do
        local target = destination .. path:sub(#fs.normalize(source) + 1)
        assert(fs.mkdir(fs.dirname(target)), "no directory at " .. fs.dirname(target))
        assert(fs.copyFile(path, target))
    end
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
