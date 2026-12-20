-- Build fixtures in process. A project can contain many files in one
-- directory, so even a single shell command per file adds up on Windows.
local fs = require("nupp.compiler.fs")

local function write(path, text)
    assert(fs.mkdir(fs.dirname(path)))
    local file = assert(io.open(path, "wb"))
    assert(file:write(text))
    assert(file:close())
end

local function directory()
    local dir = os.tmpname()
    os.remove(dir)
    assert(fs.mkdir(dir))

    return dir
end

local function create(files)
    local dir = directory()
    for name, text in pairs(files) do
        write(dir .. "/" .. name, text)
    end

    return dir
end

return {create = create, directory = directory, write = write}
