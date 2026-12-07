-- The module chunks a test run keeps for its processes (nupp.runtime.chunkfiles,
-- moduleEntry): an entry answers only the module text, checkout, source digest
-- and settings it was kept for, so an edit is a miss rather than a stale chunk.
local test = require("assert")
local chunkfiles = require("nupp.runtime.chunkfiles")

local M = {}

local VARIABLES = {chunkfiles.MODULE_VARIABLE, chunkfiles.MODULE_ROOT_VARIABLE, chunkfiles.MODULE_SALT_VARIABLE}

-- Runs `body` with the three variables set as a run sets them, over an empty
-- directory, then puts back what the process had.
local function withCache(body)
    local calls = rawget(_G, "__NUPP_TEST_HOST_CALLS")
    if type(calls) ~= "table" or calls.setenv == nil then
        test.suite.skip("needs the runner's environment host calls")
    end
    local saved = {}
    for _, name in ipairs(VARIABLES) do
        saved[name] = os.getenv(name) or false
    end
    local directory = os.tmpname()
    os.remove(directory)
    assert(os.execute("mkdir -p '" .. directory .. "'") == 0)
    calls.setenv(chunkfiles.MODULE_VARIABLE, directory, 1)
    calls.setenv(chunkfiles.MODULE_ROOT_VARIABLE, "/checkout", 1)
    calls.setenv(chunkfiles.MODULE_SALT_VARIABLE, "salt-one", 1)
    local ok, problem = pcall(body, directory, calls)
    for name, value in pairs(saved) do
        if value then
            calls.setenv(name, value, 1)
        else
            calls.unsetenv(name)
        end
    end
    os.execute("rm -rf '" .. directory .. "'")
    assert(ok, problem)
end

local TEXT = "module nupp.example\nexport function one(): integer return 1 end\n"

local function entry(text, relative)
    return chunkfiles.moduleEntry(
        "/checkout",
        relative or "src/nupp/example.nupp",
        "@src/nupp/example.nupp",
        "nupp.example",
        text
    )
end

function M.aKeptModuleAnswersOnlyTheTextItWasKeptFor()
    withCache(function()
        local kept = assert(entry(TEXT), "a checkout's own module may be kept")
        test.eq(chunkfiles.keptModule(kept), nil, "nothing is kept before it is")
        chunkfiles.keepModule(kept, "chunk bytes")
        test.eq(chunkfiles.keptModule(kept), "chunk bytes", "the kept chunk is answered for the same entry")

        local edited = assert(entry((TEXT:gsub("return 1", "return 2"))))
        test.eq(chunkfiles.keptModule(edited), nil, "an edit of the module's text misses")
    end)
end

function M.aSourceEditElsewhereMissesThroughTheSalt()
    withCache(function(_, calls)
        local kept = assert(entry(TEXT))
        chunkfiles.keepModule(kept, "chunk bytes")
        -- The runner's digest of src/ changes when any file under it does,
        -- which an import of this module would be.
        calls.setenv(chunkfiles.MODULE_SALT_VARIABLE, "salt-two", 1)
        local after = assert(entry(TEXT))
        test.eq(chunkfiles.keptModule(after), nil, "a changed source digest misses")
    end)
end

function M.onlyTheCheckoutsOwnSourceUnderItsRootIsKept()
    withCache(function(_, calls)
        test.eq(entry(TEXT, "tests/fixtures/example.nupp"), nil, "a module outside src/ is not kept")
        test.eq(
            chunkfiles.moduleEntry("/elsewhere", "src/nupp/example.nupp", "@x", "nupp.example", TEXT),
            nil,
            "another checkout's module is not kept"
        )
        calls.unsetenv(chunkfiles.MODULE_SALT_VARIABLE)
        test.eq(entry(TEXT), nil, "a run that vouches for nothing keeps nothing")
    end)
end

function M.aChunkWrittenShortOfItsLengthAnswersNothing()
    withCache(function(directory)
        local kept = assert(entry(TEXT))
        chunkfiles.keepModule(kept, "chunk bytes")
        local name = assert(io.popen("ls '" .. directory .. "'")):read("*l")
        local path = directory .. "/" .. name
        local file = assert(io.open(path, "rb"))
        local held = file:read("*a")
        file:close()
        file = assert(io.open(path, "wb"))
        file:write(held:sub(1, -3))
        file:close()
        test.eq(chunkfiles.keptModule(kept), nil, "a truncated chunk is a miss")
    end)
end

return M
