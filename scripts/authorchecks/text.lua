-- The spec and doc lint: what a reader should not have to find in a change's
-- Markdown. Each check fails only on the change's own problems: a line it
-- added, or a link or path its deletions and renames broke.

local change = dofile("scripts/authorchecks/change.lua")
local markdown = dofile("scripts/authorchecks/markdown.lua")
local archive = dofile("scripts/authorchecks/archive.lua")
local avoozl = dofile("scripts/authorchecks/avoozl.lua")
local M = {avoozl = avoozl}

local function isMarkdown(path)
    return path ~= nil and path:match("%.md$") ~= nil
end

local function isTodoSpec(path)
    return path ~= nil and path:match("^specs/todo/.+%.md$") ~= nil and not path:match("/README%.md$")
end

local function directory(path)
    return path:match("^(.*)/[^/]*$") or ""
end

--- `target` read from a file at `from`, as a repository path: `..` and `.`
--- folded, or nil when it climbs out of the repository.
function M.resolve(from, target)
    local parts = {}
    for part in (directory(from) .. "/" .. target):gmatch("[^/]+") do
        if part == ".." then
            if #parts == 0 then
                return nil
            end
            parts[#parts] = nil
        elseif part ~= "." then
            parts[#parts + 1] = part
        end
    end

    return table.concat(parts, "/")
end

local cache = {}

local function headLines(c, path)
    if cache[c] == nil then
        cache[c] = {}
    end
    local hit = cache[c][path]
    if hit == nil then
        local text = c.head(path)
        hit = text and change.lines(text) or false
        cache[c][path] = hit
    end

    return hit or nil
end

local function exists(c, path)
    if path == "" or path == nil then
        return false
    end
    if c.exists then
        return c.exists(path)
    end
    if headLines(c, path) then
        return true
    end
    local handle = io.open(path .. "/.", "rb")
    if handle then
        handle:close()
        return true
    end
    local _, ok = change.command("test -d " .. change.quote(path))

    return ok
end

-- A local link target, split into its path and anchor; nil for a URL.
local function split(target)
    if target:match("^%a[%w+.-]*:") or target:match("^/") then
        return nil
    end
    local path, anchor = target:match("^([^#]*)#?(.*)$")

    return path, anchor ~= "" and anchor or nil
end

--- The lines of ticked tasks of spec `lines`, as a set: they record what
--- landed, may name files later work deleted, and no change may edit them.
local function tickedLines(lines)
    local set = {}
    for _, task in ipairs(markdown.tasks(lines)) do
        if task.ticked then
            for n = task.line, task.last do
                set[n] = true
            end
        end
    end

    return set
end

--- Links on the lines a change added, and links anywhere to a path it
--- deleted or a heading it removed.
function M.links(c, ctx)
    local problems = {}

    local function check(path, n, target)
        local file, anchor = split(target)
        if not file then
            return
        end
        local resolved = file == "" and path or M.resolve(path, file)
        if not resolved or not exists(c, resolved) then
            problems[#problems + 1] = ("%s:%d: links %s, which does not exist"):format(path, n, target)
        elseif anchor and isMarkdown(resolved) then
            local lines = headLines(c, resolved)
            if lines and not markdown.anchors(lines)[anchor] then
                problems[#problems + 1] = ("%s:%d: links %s, which has no heading #%s"):format(path, n, target, anchor)
            end
        end
    end

    for _, file in ipairs(c.files) do
        if ctx.over() then
            ctx.skip("added links after " .. tostring(file.path or file.old))
            break
        end
        if isMarkdown(file.path) then
            local lines = headLines(c, file.path) or {}
            local fenced = markdown.fenced(lines)
            for _, entry in ipairs(change.own(file)) do
                if not fenced[entry.line] then
                    for _, target in ipairs(markdown.links(entry.text)) do
                        check(file.path, entry.line, target)
                    end
                end
            end
        end
    end
    -- A link elsewhere that this change broke: its target deleted or moved,
    -- or a heading of a changed file removed.
    local gone = change.gone(c)
    -- Each changed Markdown file's anchors on the base: only one the base
    -- had and the head lacks is a heading this change removed.
    local headings = {}
    for _, file in ipairs(c.files) do
        if isMarkdown(file.path) and file.old and #file.removed > 0 then
            headings[file.path] = markdown.anchors(change.lines(c.base(file.old) or ""))
        end
    end
    if next(gone) or next(headings) then
        local listing, _, stopped = change.grep(c, ctx.run, "-n -I -e '](' ", "'*.md'")
        if stopped then
            ctx.skip("links to removed files and headings")
            listing = ""
        end
        local ownLines = {}
        for line in listing:gmatch("[^\n]+") do
            local path = line:match("^([^:]+):")
            if path and ownLines[path] == nil then
                ownLines[path] = {}
                for _, entry in ipairs(c.byPath[path] and change.own(c.byPath[path]) or {}) do
                    ownLines[path][entry.line] = true
                end
            end
        end
        for path, n, text in listing:gmatch("([^\n:]+):(%d+):([^\n]*)") do
            n = tonumber(n)
            if not ownLines[path][n] then
                for _, target in ipairs(markdown.links(text)) do
                    local file, anchor = split(target)
                    local resolved = file and (file == "" and path or M.resolve(path, file))
                    if resolved and gone[resolved] and not exists(c, resolved) then
                        problems[#problems + 1] = ("%s:%d: links %s, which this change removes"):format(path, n, target)
                    elseif resolved and anchor and headings[resolved] and headings[resolved][anchor] then
                        local lines = headLines(c, resolved)
                        if lines and not markdown.anchors(lines)[anchor] then
                            problems[
                                #problems + 1
                            ] = ("%s:%d: links %s, a heading this change removes"):format(path, n, target)
                        end
                    end
                end
            end
        end
    end

    return {problems = problems}
end

local TOP = {
    [".agents"] = true,
    [".github"] = true,
    [".githooks"] = true,
    bench = true,
    bin = true,
    docs = true,
    editors = true,
    evals = true,
    native = true,
    runtime = true,
    scripts = true,
    specs = true,
    src = true,
    templates = true,
    tests = true,
}

--- The repository path a code span names, or nil: a span with a slash under
--- one of the top folders, less a trailing `:LINE` or slash, and with no
--- glob, placeholder or space.
function M.pathOf(span)
    local path = span:gsub(":[%d%-,]+$", ""):gsub("/$", "")
    if not path:find("/", 1, true) or path:find("[%s%*%?{}<>%$|]") then
        return nil
    end
    if not TOP[path:match("^([^/]+)/") or ""] then
        return nil
    end
    -- An upper case word is a placeholder, as in `specs/todo/CATEGORY/NAME.md`.
    for part in path:gmatch("[^/%.]+") do
        if part:match("^%u[%u_]+$") then
            return nil
        end
    end

    return path
end

--- Backticked paths: one on an added line outside specs/todo and
--- specs/design names a file that exists, and one anywhere names no file
--- the change removed.
function M.paths(c, ctx)
    local problems = {}
    for _, file in ipairs(c.files) do
        if ctx.over() then
            ctx.skip("added paths after " .. tostring(file.path or file.old))
            break
        end
        local planned = file.path and (file.path:match("^specs/todo/") or file.path:match("^specs/design/"))
        if isMarkdown(file.path) and not planned then
            local fenced = markdown.fenced(headLines(c, file.path) or {})
            for _, entry in ipairs(change.own(file)) do
                if not fenced[entry.line] then
                    for _, span in ipairs(markdown.spans(entry.text)) do
                        local path = M.pathOf(span)
                        if path and not exists(c, path) then
                            problems[
                                #problems + 1
                            ] = ("%s:%d: names `%s`, which does not exist"):format(file.path, entry.line, path)
                        end
                    end
                end
            end
        end
    end
    local gone = change.gone(c)
    local patterns = {}
    for path in pairs(gone) do
        if not exists(c, path) then
            patterns[#patterns + 1] = path
        end
    end
    if #patterns > 0 then
        table.sort(patterns)
        local list = os.tmpname()
        local handle = assert(io.open(list, "wb"))
        handle:write(table.concat(patterns, "\n"), "\n")
        handle:close()
        local listing, _, stopped = change.grep(c, ctx.run, "-n -I -F -f " .. change.quote(list), "'*.md'")
        os.remove(list)
        if stopped then
            ctx.skip("names of removed files")
            listing = ""
        end
        local goneSet = {}
        for _, path in ipairs(patterns) do
            goneSet[path] = true
        end
        local ticked = {}
        for path, n, text in listing:gmatch("([^\n:]+):(%d+):([^\n]*)") do
            n = tonumber(n)
            if ticked[path] == nil then
                ticked[path] = path:match("^specs/") and tickedLines(headLines(c, path) or {}) or {}
            end
            if not ticked[path][n] then
                for _, span in ipairs(markdown.spans(text)) do
                    local path2 = M.pathOf(span)
                    if path2 and goneSet[path2] then
                        problems[
                            #problems + 1
                        ] = ("%s:%d: names `%s`, which this change removes"):format(path, n, path2)
                    end
                end
            end
        end
    end

    return {problems = problems}
end

--- The names a change removed from a `.nupp` module's exports, by module
--- file: those on a removed `export` line that no `export` line at the head
--- still declares or publishes, and those the module no longer publishes.
function M.removedExports(c)
    local out = {}
    for _, file in ipairs(c.files) do
        local path = file.old
        if path and path:match("%.nupp$") and #file.removed > 0 then
            local kept = change.publishedNames(file.path and c.head(file.path))
            for _, line in ipairs(file.path and headLines(c, file.path) or {}) do
                local name = change.exportName(line)
                if name then
                    kept[name] = true
                end
            end
            local gone = {}
            for name in pairs(change.publishedNames(c.base(path))) do
                gone[#gone + 1] = name
            end
            table.sort(gone)
            for _, entry in ipairs(file.removed) do
                gone[#gone + 1] = change.exportName(entry.text)
            end
            for _, name in ipairs(gone) do
                if not kept[name] then
                    kept[name] = true
                    out[#out + 1] = {file = path, module = change.moduleName(path):match("([^.]+)$"), name = name}
                end
            end
        end
    end

    return out
end

--- A removed export still named in the docs, as `module.name`.
function M.exportsInDocs(c, ctx)
    local problems = {}
    local removed = M.removedExports(c)
    for _, entry in ipairs(removed) do
        if ctx.over() then
            ctx.skip("removed exports after " .. entry.module .. "." .. entry.name)
            break
        end
        local qualified = entry.module .. "." .. entry.name
        local listing, _, stopped = change.grep(
            c,
            ctx.run,
            "-n -I -F -e " .. change.quote(qualified),
            "docs specs/design README.md AGENTS.md"
        )
        if stopped then
            ctx.skip(qualified)
            listing = ""
        end
        for path, n, text in listing:gmatch("([^\n:]+):(%d+):([^\n]*)") do
            for _, span in ipairs(markdown.spans(text)) do
                if span:find(qualified, 1, true) then
                    problems[
                        #problems + 1
                    ] = ("%s:%s: names `%s`, which %s no longer exports"):format(path, n, qualified, entry.file)
                    break
                end
            end
        end
    end

    return {problems = problems}
end

local HISTORY = {"superseded", "amended", "no longer"}

--- History notes on the spec lines a change added.
function M.history(c)
    local problems = {}
    for _, file in ipairs(c.files) do
        if isMarkdown(file.path) and file.path:match("^specs/") then
            for _, entry in ipairs(change.own(file)) do
                -- A word in quotes or a code span is a mention, not a note.
                local lower = entry.text:gsub("`[^`]*`", ""):gsub('"[^"]*"', ""):lower()
                for _, word in ipairs(HISTORY) do
                    if lower:find(word, 1, true) then
                        problems[
                            #problems + 1
                        ] = (
                            "%s:%d: a history note (%q); a spec says only what is true now"
                        ):format(file.path, entry.line, word)
                        break
                    end
                end
            end
        end
    end

    return {problems = problems}
end

-- The spec PR's phase marker in a PR body: its spec path and phase.
local function phaseMarker(body)
    return (body or ""):match("<!%-%- spec%-phase:(%S+) phase:(%S+) %-%->")
end

--- The text of spec `lines` with ticks undone and its task graph block left
--- out: what a phase PR may not change.
local function untickedText(lines)
    local out, inBlock = {}, false
    for _, line in ipairs(lines) do
        if line == "<!-- task-graph -->" then
            inBlock = true
        elseif line == "<!-- /task-graph -->" then
            inBlock = false
        elseif not inBlock then
            out[#out + 1] = (line:gsub("^(%s*%- )%[[xX]%]", "%1[ ]"))
        end
    end

    return table.concat(out, "\n")
end

-- Task `block` without its waits on specs whose names `names` lacks.
local function withoutDeadWaits(block, names)
    local out = {}
    for _, line in ipairs(change.lines(block)) do
        local name = line:match("^%s*%- Depends on spec: `([^`]+)`%s*$")
        if not name or names[name] then
            out[#out + 1] = line
        end
    end

    return table.concat(out, "\n")
end

local function archiveNormalizer(c, ctx)
    local moved = {}
    for _, file in ipairs(c.files) do
        if file.status == "R"
            and isTodoSpec(file.old)
            and file.path == file.old:gsub("^specs/todo/", "specs/done/")
        then
            moved[file.old] = file.path
            moved[file.path] = file.path
        end
    end
    local read = archive.reader(ctx)
    local result = {}

    return function(path, lines, before)
        if next(moved) == nil or not table.concat(lines, "\n"):find("](", 1, true) then
            return lines
        end
        local key = (before and "base:" or "head:") .. path
        if result[key] == nil then
            result[key] = read(lines, function(target)
                local address, anchor = split(target)
                if address == nil then
                    return nil
                end
                local file, query = address:match("^([^?]*)(.*)$")
                if file:find("[%%\\]") then
                    return nil
                end
                local resolved = file == "" and path or M.resolve(path, file)
                if resolved and (moved[path] or moved[resolved]) then
                    local canonical = before and (moved[resolved] or resolved) or resolved
                    return canonical .. query .. (anchor and "#" .. anchor or "")
                end
            end)
        end

        return result[key]
    end
end

--- Ticked tasks keep their box and lines, but for a wait on a spec the head
--- no longer has, which the graph would refuse; a phase PR changes its spec
--- only by ticks and relative links retargeted during a verified archive move.
--- Deleting a whole spec deletes its ticked tasks with it.
function M.ticked(c, ctx)
    local problems = {}
    local names
    local normalize = archiveNormalizer(c, ctx)

    -- Whether `now` is `before` but for waits on specs that are gone.
    local function kept(before, now)
        if now == before then
            return true
        end
        if not names then
            names = {}
            for _, path in ipairs(c.specs()) do
                names[path:match("([^/]+)%.md$") or ""] = true
            end
        end

        return now == withoutDeadWaits(before, names)
    end

    local heads = {}
    for _, file in ipairs(c.files) do
        if file.path and file.path:match("^specs/.+%.md$") then
            for _, task in ipairs(markdown.tasks(normalize(file.path, headLines(c, file.path) or {}, false))) do
                heads[task.slug] = heads[task.slug] or {path = file.path, task = task}
            end
        end
    end
    for _, file in ipairs(c.files) do
        if ctx.over() then
            ctx.skip("specs after " .. tostring(file.old))
            break
        end
        if file.old and file.old:match("^specs/.+%.md$") then
            local baseText = c.base(file.old)
            for _, task in ipairs(
                baseText and markdown.tasks(normalize(file.old, change.lines(baseText), true)) or {}
            ) do
                if task.ticked then
                    local now = heads[task.slug]
                    if not now and file.status == "D" then
                        -- The spec is deleted, and its landed tasks with it.
                    elseif not now then
                        problems[
                            #problems + 1
                        ] = ("%s:%d: removes ticked task `%s`"):format(file.old, task.line, task.slug)
                    elseif not kept(task.block, now.task.block) then
                        problems[
                            #problems + 1
                        ] = (
                            "%s:%d: changes ticked task `%s`; a landed task stays as it landed, and new work is a new task"
                        ):format(now.path, now.task.line, task.slug)
                    end
                end
            end
        end
    end
    local spec = phaseMarker(c.body)
    if spec then
        local done = spec:gsub("^specs/todo/", "specs/done/")
        local file = c.byOld[spec]
        if file and (file.path == spec or file.path == done) then
            local before = untickedText(normalize(spec, change.lines(c.base(spec) or ""), true))
            local after = untickedText(normalize(file.path, headLines(c, file.path) or {}, false))
            if before ~= after then
                problems[#problems + 1] = spec .. ": a phase PR changes its spec only by ticks and its task graph block"
            end
        end
    end

    return {problems = problems}
end

--- `graph` on each changed list form spec under specs/todo/. A refusal the
--- base already had is a note.
function M.graph(c, ctx)
    local specs = {}
    for _, file in ipairs(c.files) do
        if isTodoSpec(file.path) then
            specs[#specs + 1] = file
        end
    end
    if #specs == 0 then
        return {notes = {"no spec under specs/todo/ changed"}}
    end
    local scripts, why = M.avoozl.scripts(ctx)
    if not scripts then
        return {notRun = why}
    end
    local problems, notes = {}, {}
    for _, file in ipairs(specs) do
        if ctx.over() then
            ctx.skip(file.path)
            break
        end
        local graph = "sh " .. change.quote(scripts .. "/graph") .. " "
        local out, ok, stopped = ctx.run(
            graph .. change.quote(file.path) .. (c.commit and " " .. change.quote(c.commit) or "") .. " 2>&1"
        )
        if stopped then
            ctx.skip(file.path)
        elseif not ok then
            -- A refusal the base already had is a note. A base run the bound
            -- stopped says nothing, so the refusal stays the change's.
            local baseRefused = false
            if file.old and c.mergeBase then
                local _, baseOk, baseStopped = ctx.run(
                    graph .. change.quote(file.old) .. " " .. c.mergeBase .. " >/dev/null 2>&1"
                )
                baseRefused = not baseOk and not baseStopped
            end
            local sink = baseRefused and notes or problems
            for line in out:gmatch("[^\n]+") do
                sink[#sink + 1] = line
            end
        end
    end

    return {problems = problems, notes = notes}
end

-- The text between a body's `## Tasks` heading and the next heading.
local function taskSection(body)
    local lines, inside = {}, false
    for line in (body .. "\n"):gmatch("(.-)\r?\n") do
        if line:match("^## ") then
            if inside then
                break
            end
            inside = line == "## Tasks"
        elseif inside then
            lines[#lines + 1] = line
        end
    end

    return (table.concat(lines, "\n"):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function trimmed(text)
    return ((text or ""):gsub("\r", ""):gsub("[ \t]+\n", "\n"):gsub("%s+$", ""))
end

-- The task graph section of a spec PR body, from its opening marker line to
-- its closing one, or nil. `body --spec` moves the section to the end, so
-- only the section is compared.
local function graphSection(body)
    local text = trimmed(body) .. "\n"
    local start = text:find("<!-- task-graph -->\n", 1, true)
    local stop = start and select(2, text:find("<!-- /task-graph -->\n", start, true))

    return stop and text:sub(start, stop) or nil
end

--- A spec PR's body has its specs' task graph section as `body --spec`
--- draws it. A phase PR carries the generated checklists for every named phase.
function M.body(c, ctx)
    if not c.body then
        return {notRun = "no PR body; CI checks it"}
    end
    local spec, phase = phaseMarker(c.body)
    local specs = {}
    for _, file in ipairs(c.files) do
        if isTodoSpec(file.path) then
            specs[#specs + 1] = file.path
        end
    end
    if not spec and #specs == 0 then
        return {notes = {"neither a spec PR nor a phase PR"}}
    end
    local scripts, why = M.avoozl.scripts(ctx)
    if not scripts then
        return {notRun = why}
    end
    local problems = {}
    if spec then
        -- The pinned body script understands both a single phase and a
        -- comma-separated list. It also finds a spec moved to done. The
        -- repository and base only affect the link above the checklists.
        local want, ok, stopped = ctx.run(
            "sh " .. change.quote(
                scripts .. "/body"
            ) .. " nupp-lang/nupp main " .. change.quote(spec) .. " " .. change.quote(phase) .. " 2>&1"
        )
        if stopped then
            ctx.skip("the phase checklist")
        elseif not ok then
            problems[#problems + 1] = "body " .. spec .. " " .. phase .. ": " .. trimmed(want)
        elseif taskSection(want) == "" or trimmed(taskSection(want)) ~= trimmed(taskSection(c.body)) then
            problems[
                #problems + 1
            ] = "the body's ## Tasks differs from the checklist for " .. phase .. ". Regenerate it with body"
        end
    else
        local body = os.tmpname()
        local handle = assert(io.open(body, "wb"))
        handle:write(c.body)
        handle:close()
        local quoted = {}
        for i, path in ipairs(specs) do
            quoted[i] = change.quote(path)
        end
        local want, ok, stopped = ctx.run(
            "sh " .. change.quote(
                scripts .. "/body"
            ) .. " --spec " .. change.quote(body) .. " " .. table.concat(quoted, " ") .. " 2>&1"
        )
        if stopped then
            ctx.skip("the task graph section")
        elseif not ok then
            problems[#problems + 1] = "body --spec: " .. trimmed(want)
        elseif graphSection(want) ~= graphSection(c.body) then
            problems[#problems + 1] = "the body's task graph section is stale; write it again with body --spec"
        end
        os.remove(body)
    end

    return {problems = problems}
end

-- Where the rewrite contracts, the conformance suites and the landing order
-- live, as `tests/helpers/conformance.nupp` reads them.
local CONTRACT = "^specs/design/planning/rewrite%-core/([^/]+)%.md$"
local LANDING_ORDER = "specs/todo/planning/rewrite-core.md"
local NON_NORMATIVE = {["rejected-alternatives"] = true, sources = true, ["changes-to-existing-records"] = true}

-- The anchors of the headings below `lines`' `## Design`, in order.
local function normative(lines)
    local out, inDesign = {}, false
    local fenced = markdown.fenced(lines)
    for n, line in ipairs(lines) do
        local hashes, heading = line:match("^(#+)%s+(.-)%s*$")
        if hashes and not fenced[n] then
            if hashes == "##" then
                inDesign = heading == "Design"
            elseif #hashes > 2 and inDesign and not NON_NORMATIVE[markdown.slug(heading)] then
                out[#out + 1] = markdown.slug(heading)
            end
        end
    end

    return out
end

--- The conformance suites still cover the rewrite contracts a change edits.
--- `conformancecoveragetest` holds the whole suite to this, but it needs the
--- compiler, and a change to specs alone builds none: without this row it
--- passes, and the next change to source fails.
function M.conformance(c, ctx)
    local problems, contracts, order = {}, {}, false
    for _, file in ipairs(c.files) do
        contracts[#contracts + 1] = file.path and file.path:match(CONTRACT)
        order = order or file.path == LANDING_ORDER
    end
    if #contracts == 0 and not order then
        return {problems = problems}
    end
    local listing, _, stopped = change.grep(
        c,
        ctx.run,
        "-n -I -E -e " .. change.quote('"[a-z-]+#[a-z0-9-]+"|pending = "'),
        "tests/conformance"
    )
    if stopped then
        ctx.skip("the conformance cases")

        return {problems = problems}
    end
    for _, contract in ipairs(contracts) do
        for _, section in ipairs(
            normative(headLines(c, "specs/design/planning/rewrite-core/" .. contract .. ".md") or {})
        ) do
            local anchor = contract .. "#" .. section
            if not listing:find('"' .. anchor .. '"', 1, true) then
                problems[#problems + 1] = anchor .. " has no conformance case (tests/conformance/" .. contract .. ")"
            end
        end
    end
    if order then
        local row = (c.head(LANDING_ORDER) or ""):match("\n| 1 | rewrite%-core and its member specs: ([^|]+)|") or ""
        local members = {}
        for name in row:gsub(" as their phases.*", ""):gmatch("[a-z0-9%-]+") do
            members[name] = true
        end
        for path, n, name in listing:gmatch('([^\n:]+):(%d+):[^\n]-pending = "([^"\n]+)"') do
            if not members[name] then
                problems[#problems + 1] = ("%s:%s: %s is not a member spec in %s"):format(path, n, name, LANDING_ORDER)
            end
        end
    end

    return {problems = problems}
end

--- The rows, in order.
function M.checks()
    return {
        {name = "Spec graph", bound = 30, check = M.graph},
        {name = "PR body", bound = 10, check = M.body},
        {name = "Links", bound = 10, check = M.links},
        {name = "Paths", bound = 10, check = M.paths},
        {name = "Removed exports in docs", bound = 10, check = M.exportsInDocs},
        {name = "History notes", bound = 5, check = M.history},
        {name = "Ticked tasks", bound = 10, check = M.ticked},
        {name = "Conformance cases", bound = 10, check = M.conformance},
    }
end

return M
