-- Writes the `nupp.lua` beside each package's `package.nupp`, for the pinned
-- stage-zero compiler, which reads only `nupp.lua`:
--
--   luajit scripts/manifests.lua            write every nupp.lua
--   luajit scripts/manifests.lua --check    name each one that is out of date
--
-- `package.nupp` is the file to edit. A manifest is data written in syntax the
-- two files share, so the text is copied but for the `Manifest` call, `const`
-- and the `edition` key, which the pinned compiler does not know. The author
-- checks hold every pair a change touches to this
-- (scripts/authorchecks/manifests.lua) before any compiler is built, so this is
-- plain Lua. Both go away once a pinned compiler reads `package.nupp`
-- (specs/todo/language/editions-and-migration.md).

local manifests = dofile("scripts/authorchecks/manifests.lua")

local function read(path)
    local file = io.open(path, "rb")
    if not file then
        return nil
    end
    local text = file:read("*a")
    file:close()

    return (text:gsub("\r\n", "\n"))
end

local checking = arg[1] == "--check"
local failed = false
local seen = {}
local listing = assert(io.popen("git ls-files -- package.nupp nupp.lua \"*/package.nupp\" \"*/nupp.lua\""))
for path in listing:lines() do
    local directory = path:match("^(.*/)") or ""
    if manifests.isPaired(path) and not seen[directory] then
        seen[directory] = true
        local source, target = read(directory .. "package.nupp"), directory .. "nupp.lua"
        if not checking and source and manifests.isManifest(source) then
            local file = assert(io.open(target, "wb"))
            file:write(manifests.generated(source, directory .. "package.nupp"))
            file:close()
        end
        local problem = manifests.problem(directory, source, read(target))
        if problem then
            io.stderr:write(problem, "\n")
            failed = true
        end
    end
end
listing:close()
os.exit(failed and 1 or 0)
