-- What a change is to the author checks: its files, the lines it added and
-- removed in each, and ways to read a file at the head or the base.
--
-- `parse` reads `git diff --unified=0` output and is pure, so the checks are
-- tested on fixture text in process. `fromGit` runs git once for the diff;
-- each check reads only the files it needs.
--
-- Plain Lua 5.1 with no dependencies, so it runs under LuaJIT before any
-- compiler is built, as the CI classifier does.

local regex = require("regex")
local UNQUOTEPATTERN = regex.compile([[(?s)^"(.*)"$]])
local LINEPATTERN = regex.compile([[(?s)(.*?)\r?\n]])
local APATTERN = regex.compile([[(?s)^diff --git a/(.*?) b/(.*)$]])
local OPATTERN = regex.compile([[^@@ -([0-9]+)[0-9,]* \+([0-9]+)]])
local BODYPATTERN = regex.compile([[(?s)^(.*)\n([0-9]+)$]])
local MERGEBASEPATTERN = regex.compile([[[A-Fa-f0-9]+]])
local LINEPATTERN2 = regex.compile([[[^\n]+]])
local OPENPATTERN = regex.compile([=[^([[:space:]]*- )\[[Xx]\]]=])
local RESTPATTERN = regex.compile([=[(?s)^export[[:space:]]+(.*)$]=])
local WORDPATTERN = regex.compile([[[A-Za-z_][A-Za-z0-9_]*]])

local M = {}

local function unquote(path)
    -- git quotes a path with unusual bytes; this repository has none, so a
    -- quoted path is kept as git wrote it, less the quotes.
    return (UNQUOTEPATTERN:replace(path, "${1}"))
end

--- The files of a unified diff, in diff order. Each has `path` (its path at
--- the head, nil when deleted), `old` (its path at the base, nil when added),
--- `status` ("A", "M", "D" or "R"), `added` and `removed`, each a list of
--- `{line = N, text = T}` with head and base line numbers, and `binary`. A
--- removed line also has `at`, the head line the hunk names for it: the
--- line before a removal that adds nothing, as git numbers it.
function M.parse(text)
    local files = {}
    local file
    -- Between a file's `diff --git` line and its first hunk, where `---` and
    -- `+++` name paths. After it, they are a removed `--` or added `++` line.
    local header = false
    local oldLine, newLine = 0, 0
    for linematch in LINEPATTERN:each(text .. "\n") do
        local line = linematch:get(1)
        local amatch = APATTERN:find(line)
        local a, b = amatch?.:get(1), amatch?.:get(2)
        if a then
            file = {path = unquote(b), old = unquote(a), status = "M", added = {}, removed = {}}
            files[#files + 1] = file
            header = true
        elseif not file then
            -- Nothing before the first file.
        elseif header and (line:startswith("+++ ") or line:startswith("--- ")) then
            -- The paths came from the diff line.
        elseif header and line:startswith("new file mode") then
            file.status, file.old = "A", nil
        elseif header and line:startswith("deleted file mode") then
            file.status, file.path = "D", nil
        elseif header and line:startswith("rename from ") then
            file.status = "R"
        elseif header and line:startswith("Binary files ") then
            file.binary = true
        elseif line:startswith("@@ ") then
            header = false
            local omatch = OPATTERN:find(line)
            local o, n = omatch?.:get(1), omatch?.:get(2)
            oldLine, newLine = tonumber(o), tonumber(n)
        elseif header then
            -- index, mode and similarity lines.
        elseif line:sub(1, 1) == "+" then
            file.added[#file.added + 1] = {line = newLine, text = line:sub(2)}
            newLine = newLine + 1
        elseif line:sub(1, 1) == "-" then
            file.removed[#file.removed + 1] = {line = oldLine, at = newLine, text = line:sub(2)}
            oldLine = oldLine + 1
        end
    end

    return files
end

--- A change from its parsed files and two readers, `head(path)` and
--- `base(path)`, each returning the file's text or nil.
function M.new(files, head, base)
    local change = {files = files, byPath = {}, byOld = {}, head = head, base = base}
    for _, file in ipairs(files) do
        if file.path then
            change.byPath[file.path] = file
        end
        if file.old then
            change.byOld[file.old] = file
        end
    end

    return change
end

--- The set of head line numbers `file` added.
function M.addedSet(file)
    local set = {}
    for _, entry in ipairs(file.added) do
        set[entry.line] = true
    end

    return set
end

--- Paths the change deletes or moves away from, as a set.
function M.gone(change)
    local set = {}
    for _, file in ipairs(change.files) do
        if file.status == "D" or file.status == "R" then
            set[file.old] = true
        end
    end

    return set
end

local function lines(text)
    local out = {}
    for linematch2 in LINEPATTERN:each(text .. "\n") do
        local line = linematch2:get(1)
        out[#out + 1] = line
    end
    if out[#out] == "" then
        out[#out] = nil
    end

    return out
end

M.lines = lines

--- The output of shell command `cmd` and whether it exited 0. LuaJIT's
--- `close` on a pipe says nothing of the exit status, so the command prints
--- it last.
local function command(cmd)
    local pipe = assert(io.popen("{ " .. cmd .. "\n}; printf '\\n%d' $?", "r"))
    local out = pipe:read("*a")
    pipe:close()
    local bodymatch = BODYPATTERN:find(out)
    local body, status = bodymatch?.:get(1), bodymatch?.:get(2)

    return body or out, status == "0", tonumber(status)
end

local function quote(text)
    return "'" .. text:replace("'", "'\\''") .. "'"
end

M.quote = quote
M.command = command

local function readFile(path)
    local handle = io.open(path, "rb")
    if not handle then
        return nil
    end
    local text = handle:read("*a")
    handle:close()

    return text
end

M.readFile = readFile

-- During the native transition, either protected trunk can be the base of
-- a checkout. Pick the comparison that includes the fewest new commits.
function M.closestTrunk(head)
    local quotedHead = quote(head or "HEAD")
    local base, distance = "origin/main", math.huge
    for _, branch in ipairs({"origin/main", "origin/core-dev"}) do
        local mergeBase = MERGEBASEPATTERN:find(
            (command("git merge-base " .. quote(branch) .. " " .. quotedHead .. " 2>/dev/null"))
        )?.text
        if mergeBase then
            local commits = command("git rev-list --count " .. mergeBase .. ".." .. quotedHead .. " 2>/dev/null")
            local count = tonumber(commits)
            if count and count < distance then
                base, distance = mergeBase, count
            end
        end
    end

    return base
end

local function atCommit(commit)
    return function(path)
        local text, ok = command("git show " .. quote(commit .. ":" .. path) .. " 2>/dev/null")
        return ok and text or nil
    end
end

--- The change from the merge base of `base` and `head` in the checkout at
--- the current directory. With `head` a commit, as the pre-push hook gives
--- the one it pushes, the change is that commit's and files are read from
--- it. Without one, it runs to the working tree: tracked edits, staged or
--- not, and untracked files git does not ignore. Nil and a message when git
--- refuses.
function M.fromGit(base, head)
    local mergeBase = MERGEBASEPATTERN:find(
        (command("git merge-base " .. quote(base) .. " " .. quote(head or "HEAD") .. " 2>/dev/null"))
    )?.text
    if not mergeBase then
        return nil, "no merge base with " .. base
    end
    local diff = command(
        "git diff --no-color --no-ext-diff -M --unified=0 " .. mergeBase .. (head and " " .. quote(head) or "") .. " --"
    )
    local files = M.parse(diff)
    if not head then
        local untracked = command("git ls-files --others --exclude-standard")
        for pathmatch in LINEPATTERN2:each(untracked) do
            local path = pathmatch.text
            local text = readFile(path) or ""
            local file = {path = path, status = "A", added = {}, removed = {}}
            for n, line in ipairs(lines(text)) do
                file.added[n] = {line = n, text = line}
            end
            files[#files + 1] = file
        end
    end
    local change = M.new(files, head and atCommit(head) or readFile, atCommit(mergeBase))
    change.mergeBase = mergeBase
    change.commit = head
    change.specs = function()
        local listing = command(
            head and "git ls-tree -r --name-only " .. quote(head) .. " -- specs/"
            or "git ls-files --cached --others --exclude-standard -- specs/"
        )
        local paths = {}
        for pathmatch2 in LINEPATTERN2:each(listing) do
            local path = pathmatch2.text
            -- The index still lists a file the working tree deleted.
            if head or readFile(path) then
                paths[#paths + 1] = path
            end
        end

        return paths
    end
    if head then
        change.exists = function(path)
            local _, ok = command("git cat-file -e " .. quote(head .. ":" .. path) .. " 2>/dev/null")
            return ok
        end
    end

    return change
end

--- The lines `file` added that are its own: not a removed line again, as a
--- move or a ticked box leaves it, with ticks read as open. A problem on
--- such a line was on the base.
function M.own(file)
    local function open(text)
        return (OPENPATTERN:replace(text, "${1}[ ]"))
    end

    local removed = {}
    for _, entry in ipairs(file.removed) do
        local key = open(entry.text)
        removed[key] = (removed[key] or 0) + 1
    end
    local out = {}
    for _, entry in ipairs(file.added) do
        local key = open(entry.text)
        if (removed[key] or 0) > 0 then
            removed[key] = removed[key] - 1
        else
            out[#out + 1] = entry
        end
    end

    return out
end

local MODIFIERS = {sealed = true}

--- The name an `export` declaration line declares, or nil: the word after
--- its kind (`function`, `const`, `record`...), past modifiers such as
--- `sealed`.
function M.exportName(line)
    local rest = RESTPATTERN:find(line)?.:get(1)
    if not rest then
        return nil
    end
    local kind = false
    for wordmatch in WORDPATTERN:each(rest) do
        local word = wordmatch.text
        if MODIFIERS[word] and not kind then
            -- A modifier before the kind.
        elseif not kind then
            kind = true
        else
            return word
        end
    end

    return nil
end

--- The module a `.nupp` or `.d.nupp` file under `src/` is: `src/os/path.nupp`
--- is `os.path`, and an `init` file is its folder's.
function M.moduleName(path)
    local name = (((path:cutprefix("src/")):cutsuffix(".d.nupp")):cutsuffix(".nupp")):cutsuffix("/init")

    return (name:replace("/", "."))
end

--- The output of `git grep FLAGS -- PATHSPEC` over the change's head: its
--- commit, or the working tree. Each line is `PATH:LINE:TEXT` either way.
function M.grep(c, run, flags, pathspec)
    local out, ok, stopped = run(
        "git grep " .. flags .. (c.commit and " " .. quote(c.commit) or "") .. " -- " .. pathspec
    )
    if c.commit then
        local prefix = c.commit .. ":"
        local kept = {}
        for linematch3 in LINEPATTERN2:each(out) do
            local line = linematch3.text
            kept[#kept + 1] = line:sub(1, #prefix) == prefix and line:sub(#prefix + 1) or line
        end
        out = table.concat(kept, "\n")
    end

    return out, ok, stopped
end

return M
