-- `nupp run` must derive an entry file's module identity from the project,
-- independently of how the command line spells its path.
local incli = require("helpers.incli")

local regex = require("regex")
local SUBPATTERN = regex.compile([[(?s)^(.*)/[^/]+$]])

local function tempProject(files)
    local dir = os.tmpname()
    os.remove(dir)
    assert(os.execute("mkdir -p " .. string.format("%q", dir)) == 0)
    for name, source in pairs(files) do
        local sub = SUBPATTERN:find(name)?.:get(1)
        if sub then
            assert(os.execute("mkdir -p " .. string.format("%q", dir .. "/" .. sub)) == 0)
        end
        local file = assert(io.open(dir .. "/" .. name, "wb"))
        file:write(source)
        file:close()
    end

    return dir
end

-- `nupp ARGV...` from `dir`, in this process: what the program wrote on both
-- streams, which goes through the runtime rather than Lua's output functions.
local function capture(dir, argv)
    local _, _, _, output = incli.run(argv, {cwd = dir, descriptors = true, merge = true})

    return output
end

local M = {}

function M.runKeepsEntryModuleIdentityForAnAbsolutePath()
    local dir = tempProject({
        ["nupp.lua"] = 'return {include = {"src"}}\n',
        ["src/example/main.nupp"] = [[
local value = require("example.internal.value")
print(value)
]],
        ["src/example/internal/value.nupp"] = 'return "inside"\n',
    })
    local relative = capture(dir, {"run", "src/example/main.nupp"})
    assert(relative == "inside\n", "the package may import its internal module: " .. relative)
    local absolute = capture(dir, {"run", dir .. "/src/example/main.nupp"})
    assert(absolute == "inside\n", "an absolute entry path keeps the same package identity: " .. absolute)
    os.execute("rm -rf " .. string.format("%q", dir))
end

function M.runPassesEveryArgumentToTheEntry()
    local dir = tempProject({
        ["nupp.lua"] = 'return {include = {"src"}}\n',
        ["src/main.nupp"] = [[
print(select("#", ...), ...)
print(io.cli.args[0], io.cli.args[1])
]],
    })
    local actual = capture(dir, {"run", "src/main.nupp", "one", "two words", ""})
    os.execute("rm -rf " .. string.format("%q", dir))
    assert(actual == "3\tone\ttwo words\t\nsrc/main.nupp\tone\n", actual)
end

return M
