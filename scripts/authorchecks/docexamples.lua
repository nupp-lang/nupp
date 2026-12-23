-- Doc examples: each `lua` block of the docs, run on the core, against what
-- the page claims it prints (specs/done/testing/doc-examples.md). A claim
-- is a `-->` comment, one to a line of standard output, in order.
--
-- Finding blocks and comparing claims is pure, so the tests call it on
-- fixture text; `check` takes the runs from `ctx.runBlocks` when a test
-- gives one, and starts `./bin/nupp run` once a block otherwise.

local regex = require("regex")
local DOCSPATTERN = regex.compile([[(?s)^docs/.+\.md$]])
local OPTIONSPATTERN = regex.compile([=[(?s)^[[:space:]]*lua(.*)$]=])
local BLOCKSPATTERN = regex.compile([=[^[[:space:]:\[]]=])
local NORMALIZEPATTERN = regex.compile([[[\t ]+]])
local TEXTPATTERN = regex.compile([=[(?s)^(.*?)[[:space:]]+--[[:space:]]]=])
local TEXTPATTERN2 = regex.compile([=[(?s)^(.*?)[[:space:]]+--$]=])
local CODEPATTERN = regex.compile([[(?s)^(.*?)--]])
local PRINTPATTERN = regex.compile([=[print[[:space:]]*\(]=])
local PIECEPATTERN = regex.compile([[(?s)(.*?)\.\.\.]])
local PUNCTPATTERN = regex.compile([=[[[:punct:]]]=])
local FIRSTPATTERN = regex.compile([=[[^\n]*[^[:space:]][^\n]*]=])
local DIGITSPATTERN = regex.compile([[[0-9]+]])
local NAMEPATTERN = regex.compile([=[[^A-Za-z0-9]]=])
local LINEPATTERN = regex.compile([[[^\n]+]])

local change = dofile("scripts/authorchecks/change.lua")
local markdown = dofile("scripts/authorchecks/markdown.lua")
local M = {}

-- Fence markers that keep a block from running.
M.MARKERS = {"fragment", "refused", "norun"}
-- Seconds one block may run, and how many run at once.
M.RUN_BOUND = 15
M.JOBS = 4

--- Whether `path` is a page whose examples run.
function M.isPage(path)
    return path ~= nil and (DOCSPATTERN:test(path) or path == "README.md")
end

--- The `lua` blocks of page `lines`, each with `line`, `last`, `body`, and
--- `marker`, the first of `MARKERS` its fence names, or nil.
function M.blocks(lines)
    local out = {}
    for _, block in ipairs(markdown.blocks(lines)) do
        local options = OPTIONSPATTERN:find(block.info)?.:get(1)
        if options and (options == "" or BLOCKSPATTERN:test(options)) then
            for _, marker in ipairs(M.MARKERS) do
                if options:has(":" .. marker) then
                    block.marker = marker
                    break
                end
            end
            out[#out + 1] = block
        end
    end

    return out
end

local function normalize(text)
    return ((NORMALIZEPATTERN:replace(text, " "):cutprefix(" ")):cutsuffix(" "))
end

--- The claims of `block`, in order, each `{line = N, text = T}` with N the
--- page line, and the lines whose comment beside a `print` is no claim.
function M.claims(block)
    local claims, unclaimed = {}, {}
    for i, line in ipairs(block.body) do
        local at = line:index("-->")
        local page = block.line + i
        if at then
            local text = line:sub(at + 3)
            -- A note may follow the claim after ` -- `.
            text = TEXTPATTERN:find(text)?.:get(1) or TEXTPATTERN2:find(text)?.:get(1) or text
            claims[#claims + 1] = {line = page, text = normalize(text)}
        else
            local code = CODEPATTERN:find(line)?.:get(1)
            if code and PRINTPATTERN:test(code) then
                unclaimed[#unclaimed + 1] = page
            end
        end
    end

    return claims, unclaimed
end

--- Whether output line `text` is what `claim` says: spaces and tabs as one
--- space, ends trimmed, and `...` standing for any text.
function M.matches(claim, text)
    local pieces = {}
    for piecematch in PIECEPATTERN:each(claim .. "...") do
        local piece = piecematch:get(1)
        pieces[#pieces + 1] = PUNCTPATTERN:replace(piece, "%${0}")
    end

    return normalize(text):match("^" .. table.concat(pieces, ".-") .. "$") ~= nil
end

--- Nil when `output` is what `claims` say, else why not.
function M.compare(claims, output)
    local lines = change.lines((output or ""):replace("\r\n", "\n"))
    for i = 1, math.max(#claims, #lines) do
        local claim, got = claims[i], lines[i]
        if not claim then
            return ("printed `%s`, which no claim names"):format(got)
        elseif not got then
            return ("line %d claims `%s`, and nothing more was printed"):format(claim.line, claim.text)
        elseif not M.matches(claim.text, got) then
            return ("line %d claims `%s`, and the core printed `%s`"):format(claim.line, claim.text, normalize(got))
        end
    end

    return nil
end

--- The examples to run from change `c`: one entry per unmarked block of
--- each page, with `path`, `block`, `claims`, and `touched` when the change
--- added a line of it. `pages` lists every page when `--all-docs` asks.
function M.examples(c, pages)
    local out, unclaimed, markers = {}, {}, 0
    local list = pages
    if not list then
        list = {}
        for _, file in ipairs(c.files) do
            if file.status ~= "D" and M.isPage(file.path) then
                list[#list + 1] = file.path
            end
        end
    end
    table.sort(list)
    for _, path in ipairs(list) do
        local text = c.head(path)
        local file = c.byPath[path]
        local added = file and change.addedSet(file) or {}
        for _, block in ipairs(text and M.blocks(change.lines(text)) or {}) do
            if block.marker then
                markers = markers + 1
            else
                local touched = pages ~= nil
                for n = block.line, block.last do
                    touched = touched or added[n] == true
                end
                -- A line the change removed from the block changes it too.
                for _, entry in ipairs(file and file.removed or {}) do
                    touched = touched or (entry.at ~= nil and entry.at >= block.line and entry.at <= block.last)
                end
                local claims, loose = M.claims(block)
                for _, n in ipairs(loose) do
                    unclaimed[
                        #unclaimed + 1
                    ] = ("%s:%d: a comment beside a print that is no `-->` claim"):format(path, n)
                end
                out[#out + 1] = {path = path, block = block, claims = claims, touched = touched}
            end
        end
    end

    return out, unclaimed, markers
end

--- What each run of `examples` found, from `runs[i]`: `{status = N, out =
--- TEXT, err = TEXT}`, `{hung = true}` for a run its own bound stopped, or
--- nil for one the row's bound kept from starting. A hung block fails as a
--- wrong one does; under --all-docs a block not reached fails too.
function M.judge(examples, runs, ctx)
    local found = {problems = {}, warnings = {}, notes = {}}
    for i, example in ipairs(examples) do
        local run = runs[i]
        local where = example.path .. ":" .. example.block.line
        local why
        if run == nil and ctx.allDocs then
            why = "not reached"
        elseif run == nil then
            ctx.skip(where)
        elseif run.hung then
            why = ("ran past its %d s bound"):format(M.RUN_BOUND)
        elseif run.status ~= 0 then
            local first = FIRSTPATTERN:find(run.err or "")?.text or ""
            why = ("exited %d: %s"):format(run.status, first)
        else
            why = M.compare(example.claims, run.out)
        end
        if why then
            local list = example.touched and found.problems or found.warnings
            list[#list + 1] = where .. ": " .. why .. (example.touched and "" or " (a block the change did not touch)")
        end
    end

    return found
end

-- Runs each named file of build/doc-examples/, at most JOBS at a time, each
-- under its own bound, as one command: each writes NAME.out, NAME.err and
-- NAME.status. Each runs in that folder, so an example that writes a file
-- writes it there. The command runs under the row's bound, and under
-- --all-docs, which has none, under the job's alone.
local function runFiles(ctx, names, killer)
    local dir = "build/doc-examples/"
    local handle = assert(io.open(dir .. "run.sh", "wb"))
    handle:write(
        table.concat(
            {
                "root=$(pwd)",
                "cd " .. dir .. " || exit 1",
                "f=$1",
                "perl -e " .. change.quote(
                    killer
                ) .. " " .. M.RUN_BOUND .. ' "$root/bin/nupp" run "$root/' .. dir .. '$f" > "$f.out" 2> "$f.err"',
                'echo $? > "$f.status"',
                "",
            },
            "\n"
        )
    )
    handle:close()
    local quoted = {}
    for i, name in ipairs(names) do
        os.remove(dir .. name .. ".status")
        quoted[i] = change.quote(name)
    end
    local cmd = "printf '%s\\n' " .. table.concat(
        quoted,
        " "
    ) .. " | xargs -P " .. M.JOBS .. " -n 1 sh " .. dir .. "run.sh"
    if ctx.allDocs then
        change.command(cmd)
    else
        local _, _, stopped = ctx.run(cmd)
        -- Each run has a process group of its own, which the row's kill does
        -- not reach, so the runs still going are killed by their file's path.
        if stopped then
            change.command("pkill -KILL -f " .. change.quote(change.command("pwd -P"):trimend() .. "/" .. dir))
        end
    end
    local runs = {}
    for i, name in ipairs(names) do
        local file = dir .. name
        local status = tonumber(DIGITSPATTERN:find(change.readFile(file .. ".status") or "")?.text)
        -- 142 is 128 + SIGALRM: the block's own bound stopped it.
        if status == 142 then
            runs[i] = {hung = true}
        elseif status then
            runs[i] = {status = status, out = change.readFile(file .. ".out"), err = change.readFile(file .. ".err")}
        end
    end

    return runs
end

--- Writes each example to its own file under build/doc-examples/ and runs
--- them all, returning one run each, nil where a bound stopped it.
function M.runAll(ctx, examples)
    change.command("mkdir -p build/doc-examples")
    local names = {}
    for i, example in ipairs(examples) do
        local name = NAMEPATTERN:replace(example.path, "_") .. "_" .. example.block.line .. ".lua"
        local handle = assert(io.open("build/doc-examples/" .. name, "wb"))
        handle:write(table.concat(example.block.body, "\n"), "\n")
        handle:close()
        names[i] = name
    end

    return runFiles(ctx, names, dofile("scripts/authorchecks/runner.lua").KILLER)
end

function M.check(c, ctx)
    local pages
    if ctx.allDocs then
        pages = {}
        local listed = ctx.listPages and ctx.listPages()
            or c.commit and change.command("git ls-tree -r --name-only " .. change.quote(c.commit))
            or change.command("git ls-files")
        for pathmatch in LINEPATTERN:each(listed) do
            local path = pathmatch.text
            if M.isPage(path) then
                pages[#pages + 1] = path
            end
        end
    end
    local examples, unclaimed, markers = M.examples(c, pages)
    if #examples == 0 then
        return {notes = {"no Lua example to run"}, warnings = unclaimed}
    end
    local runs = (ctx.runBlocks or M.runAll)(ctx, examples)
    local found = M.judge(examples, runs, ctx)
    for _, line in ipairs(unclaimed) do
        found.warnings[#found.warnings + 1] = line
    end
    found.notes[#found.notes + 1] = ("%d blocks run, %d marked blocks skipped"):format(#examples, markers)

    return found
end

return M
