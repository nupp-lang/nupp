-- A template's plan, made and refused in this process: the template on disk
-- from a table of files, a destination of its own, and the refusal a plan
-- gives before anything is written. Nothing here starts a process, so a suite
-- about plans alone needs no process boundary; the scaffolding acceptance
-- helpers in helpers.templatefixture build on it.
local testAssert = require("assert")
local template = require("nupp.tools.template")

local function exists(path)
    local file = io.open(path, "rb")
    if not file then
        return false
    end
    file:close()

    return true
end

local function write(path, text)
    assert(require("nupp.compiler.fs").mkdir(path:match("^(.*)/[^/]+$")))
    local file = assert(io.open(path, "wb"))
    file:write(text)
    file:close()
end

local function tempDirectory()
    local dir = os.tmpname()
    os.remove(dir)
    return dir
end

local function remove(dir)
    require("helpers.scratchdir").remove(dir)
end

-- A template on disk, from a table of relative path to contents.
local function templateDirectory(files)
    local dir = tempDirectory()
    for path, text in pairs(files) do
        write(dir .. "/" .. path, text)
    end

    return dir
end

-- FILES, as a template, plans no project: the refusal names NEEDLE, and the
-- destination is left alone.
local function planRefuses(files, label, needle, name)
    local dir = templateDirectory(files)
    local into = tempDirectory()
    local plan, err = template.plan({kind = "directory", path = dir}, into, {name = name})
    testAssert.eq(plan, nil, label)
    assert(err:find(needle, 1, true), err)
    assert(not exists(into), "and the destination was left alone")
    remove(dir)
end

return {
    testAssert = testAssert,
    template = template,
    exists = exists,
    write = write,
    tempDirectory = tempDirectory,
    remove = remove,
    templateDirectory = templateDirectory,
    planRefuses = planRefuses,
}
