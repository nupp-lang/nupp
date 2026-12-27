-- Each package's `nupp.lua` is generated from the `package.nupp` beside it,
-- for the pinned stage-zero compiler, which reads only `nupp.lua`. This says
-- what one generates and checks each pair a change touches;
-- `scripts/manifests.lua` writes them all.

local M = {}

local HEADER = "-- Generated from package.nupp by scripts/manifests.lua. Edit that file instead.\n"

-- What stands where the edition was. Without a comment there, the formatter
-- would put a table that now fits on one line.
local LEFT_OUT = "-- No edition: the pinned compiler does not know the key.\n"

-- Projects scaffolded from a template have no pinned compiler to feed.
local TEMPLATES = "^templates/"

--- Whether the text of a `package.nupp` is a manifest. A module may be named
--- `package` too.
function M.isManifest(source)
    return source:find("%f[%w_]return Manifest%(") ~= nil
end

--- Whether the file at `path` is one of a generated pair, by its name.
function M.isPaired(path)
    local name = path:match("[^/]+$")

    return (name == "package.nupp" or name == "nupp.lua") and not path:match(TEMPLATES)
end

--- The `nupp.lua` that says what the `package.nupp` text `source` does.
function M.generated(source, path)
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

--- What is wrong with the pair in `directory`, which is empty or ends in a
--- slash, given the text of each file or nil. Nil when they agree.
function M.problem(directory, source, lua)
    if source and M.isManifest(source) then
        local ok, text = pcall(M.generated, source, directory .. "package.nupp")
        if not ok then
            return tostring(text)
        elseif lua ~= text then
            return directory .. "nupp.lua is not what package.nupp generates; run `luajit scripts/manifests.lua`"
        end
    elseif lua then
        return directory .. "nupp.lua has no package.nupp to be generated from"
    end

    return nil
end

function M.check(c)
    local problems, seen = {}, {}
    for _, file in ipairs(c.files) do
        for _, path in ipairs({file.path or file.old, file.old}) do
            local directory = path:match("^(.*/)") or ""
            if M.isPaired(path) and not seen[directory] then
                seen[directory] = true
                problems[
                    #problems + 1
                ] = M.problem(directory, c.head(directory .. "package.nupp"), c.head(directory .. "nupp.lua"))
            end
        end
    end

    return {problems = problems}
end

return M
