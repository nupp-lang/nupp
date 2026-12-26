-- Writes the `nupp.lua` beside each package's `package.nupp`, for the pinned
-- stage-zero compiler, which reads only `nupp.lua`:
--
--   luajit scripts/manifests.lua            write every nupp.lua
--   luajit scripts/manifests.lua --check    name each one that is out of date
--
-- `package.nupp` is the file to edit. A manifest is data written in syntax the
-- two files share, so the text is copied but for the `Manifest` call, `const`
-- and the `edition` key, which the pinned compiler does not know. The check
-- runs in CI before any compiler is built, so this is plain Lua. Both go away
-- once a pinned compiler reads `package.nupp`
-- (specs/todo/language/editions-and-migration.md).

local HEADER = "-- Generated from package.nupp by scripts/manifests.lua. Edit that file instead.\n"

-- What stands where the edition was. Without a comment there, the formatter
-- would put a table that now fits on one line.
local LEFT_OUT = "-- No edition: the pinned compiler does not know the key.\n"

-- Projects scaffolded from a template have no pinned compiler to feed.
local TEMPLATES = "^templates/"

local function read(path)
    local file = io.open(path, "rb")
    if not file then
        return nil
    end
    local text = file:read("*a")
    file:close()

    return (text:gsub("\r\n", "\n"))
end

-- The tracked files named `name`.
local function tracked(name)
    local listing = assert(io.popen("git ls-files -- " .. name .. " \"*/" .. name .. "\""))
    local paths = {}
    for path in listing:lines() do
        if not path:match(TEMPLATES) then
            paths[#paths + 1] = path
        end
    end
    listing:close()

    return paths
end

-- The `nupp.lua` that says what the `package.nupp` text `source` does.
local function generated(source, path)
    local head, body, tail = ("\n" .. source):match("^(.-\n)return Manifest%((.*)%)(%s*)$")
    assert(head, path .. ": a manifest ends in `return Manifest(...)`")
    local editions
    body, editions = body:gsub("^\n( +)edition = %d+,\n", "\n%1" .. LEFT_OUT, 1)
    if editions == 0 then
        body, editions = body:gsub("^edition = %d+, ", "", 1)
    end
    assert(editions == 1, path .. ": `edition` is written first")

    return HEADER
        .. head:sub(2):gsub("\nconst ", "\nlocal "):gsub("^const ", "local ")
        .. "return {"
        .. body
        .. "}"
        .. tail
end

local checking = arg[1] == "--check"
local failed = false

local function report(message)
    io.stderr:write(message, "\n")
    failed = true
end

local packages = {}
for _, path in ipairs(tracked("package.nupp")) do
    local source = assert(read(path))
    -- A module may be named `package` too.
    if source:find("%f[%w_]return Manifest%(") then
        local target = path:gsub("package%.nupp$", "nupp.lua")
        packages[target] = true
        local text = generated(source, path)
        if checking and read(target) ~= text then
            report(target .. ": not what " .. path .. " generates; run `luajit scripts/manifests.lua`")
        elseif not checking then
            local file = assert(io.open(target, "wb"))
            file:write(text)
            file:close()
        end
    end
end
for _, path in ipairs(tracked("nupp.lua")) do
    if not packages[path] then
        report(path .. ": has no package.nupp to be generated from")
    end
end
os.exit(failed and 1 or 0)
