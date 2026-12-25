-- The worked examples in the diagnostic catalogue, compiled.
--
-- An example that no longer reports the code it is filed under is worse than no
-- example, because it is read as authoritative. So every `wrong` is compiled and
-- has to report its code, and every `right` is compiled and has to not.
local explain = require("nupp.tools.explain")
local json = require("testjson")
local fs = require("nupp.compiler.fs")

local HERE = require("helpers.paths").absoluteTests
local incli = require("helpers.incli")

local M = {}

-- One build per project, not one per example.
--
-- The examples are three lines each and there are two hundred and fifty of
-- them, so what the catalogue cost was never compiling them: it was starting a
-- compiler two hundred and fifty times. A build of one three-line file takes
-- about a sixth of a second and nearly all of that is the process. Written into
-- one project and built together they cost ten seconds instead of ninety, and
-- say the same thing -- a diagnostic names the file it came from, so an example
-- is still read as exactly what the compiler reported about it and nothing else.
--
-- Both `wrong` and `right` live in the same one: they are separate modules, and
-- a module says nothing about its neighbours.
--
-- A second holds what AOT lowering refuses. Only a target whose `aot` policy
-- compiles `@aot` functions lowers them, so that project declares one, pinned to
-- aarch64 so a feature tier has the same lanes wherever the suite runs. It is
-- asked through `check`, which is the promise being kept: what a build of that
-- target would refuse, a check of it reports.
--
-- A third is an edition 2 package, for the rules only that edition has: an
-- edition 1 package checks their `wrong` clean.
--
-- The projects outlive the suite. Removing them would take an `afterAll`, and a
-- suite carrying lifecycle hooks is never sliced across shards -- which this
-- one, among the heaviest in the run, needs to be.
local reported = {}

local function fileFor(index, which)
    return ("%s_%03d.nupp"):format(which, index)
end

--- Every code the compiler reported for every example in one project, by the
--- file the example was written to.
---
--- Through `build` rather than `check`, because the generator reports too — the
--- NUPP3 family is what a program that checks cleanly cannot be lowered to, so
--- checking it would report nothing and the example would look wrong.
local function reportedFor(aot, edition)
    local key = (aot and "aot" or "plain") .. edition
    if reported[key] then
        return reported[key]
    end
    local dir = os.tmpname()
    os.remove(dir)
    assert(fs.mkdir(dir))
    local manifest = assert(io.open(dir .. "/nupp.lua", "wb"))
    if aot then
        manifest:write(
            'return {include = {"."}, build = {targets = {aot = {kind = "modules", '
            .. 'aot = "require", aotTarget = "aarch64-apple-darwin"}}}}\n'
        )
    elseif edition == 2 then
        manifest:write('return {include = {"."}, edition = 2}\n')
    else
        manifest:write('return {include = {"."}}\n')
    end
    manifest:close()
    -- A missing require is visible only when the project really contains the
    -- module the unresolved name would bind.
    local module = assert(io.open(dir .. "/mathutil.nupp", "wb"))
    module:write(
        "local mathutil = {}\n"
        .. "function mathutil.double(value: number): number return value * 2 end\n"
        .. "return mathutil\n"
    )
    module:close()
    -- An inline module path is one only when it names a declared module.
    local declared = assert(io.open(dir .. "/textutil.nupp", "wb"))
    declared:write(
        "module textutil\n\n" .. "export function shout(text: string): string\n    return text .. \"!\"\nend\n"
    )
    declared:close()

    local names = {}
    for index, entry in ipairs(explain.entries) do
        if entry.code ~= "NUPP2103" and (entry.aot and true or false) == aot and (entry.edition or 1) == edition then
            for _, which in ipairs({"wrong", "right"}) do
                if entry[which] then
                    local name = fileFor(index, which)
                    local file = assert(io.open(dir .. "/" .. name, "wb"))
                    file:write(entry[which])
                    file:close()
                    names[#names + 1] = name
                end
            end
        end
    end
    local codes = {}
    reported[key] = codes
    if #names == 0 then
        return codes
    end

    local argv = {"check", "--json"}
    for _, name in ipairs(names) do
        argv[#argv + 1] = name
    end
    local _, out = incli.run(argv, {cwd = dir})
    local ok, decoded = pcall(json.decode, out)
    assert(ok, "check --json did not produce JSON: " .. out)
    for _, diagnostic in ipairs(decoded.diagnostics or {}) do
        local file = tostring(diagnostic.file or ""):match("([^/\\]+)$")
        if file and diagnostic.code then
            codes[file] = codes[file] or {}
            codes[file][diagnostic.code] = true
        end
    end

    return codes
end

-- The two examples import the same module. The manifest determines
-- whether the client reaches it directly or only through schema.
local function workspaceCodes(entry, which)
    local directory = assert(os.mktempdir("nupp-explain-workspace-"))
    local root = directory:tostring()
    local model = [[model = {kind = "project", path = "../model"}]]
    local schema = [[schema = {kind = "project", path = "../schema"}]]

    local function writeProject(name, dependencies, path, source)
        local base = fs.join(root, name)
        local manifest = ('return {name = "%s", include = {"src"}, dependencies = {%s}}'):format(name, dependencies)
        assert(fs.writeFile(fs.join(base, "nupp.lua"), manifest))
        assert(fs.writeFile(fs.join(base, "src/" .. path), source))
    end

    writeProject("model", "", "model/shape.nupp", "module model.shape\nexport const value = 1\n")
    writeProject("schema", model, "schema.nupp", "module schema\nexport const value = 2\n")
    writeProject("client", which == "right" and schema .. ", " .. model or schema, "client.nupp", entry[which])
    local diagnostics = {}
    local result = require("nupp.tools.build.project").check(fs.join(root, "client"), {diagnostics = diagnostics})
    directory:close()
    local codes = {}
    for _, diagnostic in ipairs(diagnostics) do
        codes[diagnostic.code] = true
    end
    if which == "right" then
        assert(result == 0, diagnostics[1] and diagnostics[1].msg or "declared workspace import failed")
    end

    return codes
end

--- Every code the compiler reports for one example. An AOT refusal is asked of a
--- target that lowers, since otherwise its example would correctly report nothing.
local function codesFor(entry, index, which)
    if entry.code == "NUPP2103" then
        return workspaceCodes(entry, which)
    end
    return reportedFor(entry.aot and true or false, entry.edition or 1)[fileFor(index, which)] or {}
end

-- Both catalogues read the same two bulk compiler reports. Keep them in one
-- schedulable case so slicing cannot rebuild those projects in two processes.
function M.everyWorkedExampleMatchesItsDiagnosticEntry()
    local checked, problems = 0, {}
    for index, entry in ipairs(explain.entries) do
        if entry.wrong then
            checked = checked + 1
            local codes = codesFor(entry, index, "wrong")
            if not codes[entry.code] then
                problems[#problems + 1] = entry.code .. ": its `wrong` example no longer reports it"
            end
        end
        if entry.right then
            local codes = codesFor(entry, index, "right")
            if codes[entry.code] then
                problems[#problems + 1] = entry.code .. ": its `right` example still reports it"
            end
        end
    end
    assert(checked > 0, "the catalogue has worked examples to check")
    assert(#problems == 0, table.concat(problems, "\n"))
end

-- What the checker refuses in an `@aot` body under a target that compiles one is
-- reported by a check of that target, so each such code has a worked pair checked
-- above under one. NUPP2909 is one a check never reports, and the lowering
-- refusals the structured AOT lowering published are retired with it: no program
-- reports them, so none has an example.
function M.everyAotRefusalACheckReportsHasAWorkedExample()
    local entry = assert(explain.lookup("NUPP2910"))
    assert(entry.aot == true, "NUPP2910 is marked as needing a target that lowers")
    assert(entry.wrong and entry.right, "NUPP2910 has both examples")
    for _, code in ipairs({"NUPP2905", "NUPP2906", "NUPP2907", "NUPP2908", "NUPP2909"}) do
        local none = assert(explain.lookup(code), code)
        assert(none.wrong == nil and none.aot == false, code .. " has no program a check reports")
    end
    local decoded = json.decode((select(2, incli.run({"explain", "NUPP2910", "--json"}))))
    assert(decoded.aot == true, "the command says which targets report it")
end

function M.everyCodeResolvesThroughItsFamilyAtLeast()
    -- A code nobody wrote an entry for still has to explain itself, or `explain`
    -- is only useful for the codes that needed it least.
    for _, code in ipairs({"NUPP0001", "NUPP1005", "NUPP2617", "NUPP3004", "NUPP4001"}) do
        local entry = explain.lookup(code)
        assert(entry, code .. " does not resolve")
        assert(entry.rule ~= "" and entry.docs ~= "", code .. " resolves without a rule or a reference")
    end
    assert(not explain.lookup("WAT1234"), "a code from no family does not resolve")
    for _, code in ipairs({"NUPP2", "NUPP2oops", "NUPP20000", "OPT", "OPT-", "OPT-nope"}) do
        assert(not explain.lookup(code), code .. " is not a diagnostic code")
        assert(not explain.anchor(code), code .. " has no reference anchor")
    end
end

function M.catalogCodesAreUniqueSortedAndConnected()
    local previous
    for _, code in ipairs(explain.codes()) do
        assert(not previous or previous < code, code .. " is duplicated or out of order")
        previous = code
        local entry = assert(explain.lookup(code), code .. " does not resolve")
        assert(entry.code == code and entry.family == false, code .. " does not resolve to its own entry")
        assert(explain.anchor(code) == entry.docs, code .. " disagrees with its reference anchor")
        for _, related in ipairs(entry.related) do
            assert(explain.lookup(related), code .. " names unknown related code " .. related)
        end
    end
end

function M.everyCodeTheCompilerCanEmitHasAReference()
    -- Scraped from the source, so a new code added without a family shows up here
    -- rather than as a diagnostic that cannot be looked up.
    -- Binary files are skipped: a build writes caches under src/.nupp, which are
    -- not source.
    local fs = require("nupp.compiler.fs")
    local codes = {}
    for _, path in ipairs(
        fs.listFiles(HERE .. "/../src", function(name)
            return name == ".nupp"
        end)
    ) do
        local text = fs.readFile(path) or ""
        if not text:find("\0", 1, true) then
            for code in text:gmatch('"(NUPP%d%d%d%d)"') do
                codes[code] = true
            end
        end
    end
    local seen = 0
    for code in pairs(codes) do
        seen = seen + 1
        assert(explain.anchor(code), code .. " has no reference anchor")
    end
    assert(seen > 50, "the scrape found the codes: " .. seen)
end

-- Every diagnostic carries a `docs` pointer, and `nupp reference --section` takes
-- the pointer itself. So each one has to lead somewhere: a section of the
-- reference, a code's entry in the diagnostic index, or a heading that exists on
-- the page it names. A pointer at a page must name the page and the heading, not
-- merely reach the codes it is carried by.
function M.everyDocsPointerLeadsToASection()
    local reference = require("nupp.tools.reference")
    local root = HERE .. "/.."
    local pointers = {}
    for _, code in ipairs(explain.codes()) do
        pointers[#pointers + 1] = {code, explain.lookup(code).docs}
    end
    for _, code in ipairs({"NUPP0001", "NUPP1005", "NUPP2617", "NUPP3004"}) do
        pointers[#pointers + 1] = {code, explain.lookup(code).docs}
    end
    for _, lint in ipairs(require("nupp.compiler.lints").all) do
        pointers[#pointers + 1] = {lint.code, explain.lookup(lint.code).docs}
    end
    local unresolved = {}
    for _, pair in ipairs(pointers) do
        local code, pointer = pair[1], pair[2]
        -- One form: a documentation file and an anchor in it. Never a page alone, never
        -- a module name, and a code with no prose section points at its own index
        -- entry.
        assert(
            pointer:match("^docs/[%w%-_/]+%.md#[%w%-]+$"),
            code .. " points at " .. pointer .. ", which is not a file#anchor pointer"
        )
        local path = pointer:match("^([^#]*)")
        local ok = reference.findSection(pointer) ~= nil
        if not ok then
            local found = reference.pointerSections(pointer, root)
            local origin = found[1] and found[1].section.origin
            if path:find("/", 1, true) then
                ok = origin == path or origin == "the diagnostic index"
            else
                ok = #found > 0
            end
        end
        if not ok then
            unresolved[#unresolved + 1] = code .. " -> " .. pointer
        end
    end
    assert(#unresolved == 0, "pointers that lead nowhere:\n  " .. table.concat(unresolved, "\n  "))

    local out = select(
        4,
        incli.run({
            "reference",
            "--section",
            "docs/learn/runtime/ownership/borrowing.md#dynamic-boundaries-and-managed-cells"
        })
    )
    assert(out:find("# Dynamic boundaries and managed cells", 1, true), "the command follows a page pointer: " .. out)
    out = select(4, incli.run({"reference", "--section", "docs/reference/diagnostics.md#nupp2004"}))
    assert(out:find("From the diagnostic index.", 1, true), "and a code's index entry: " .. out)
end

-- A built-in annotation's hover links to where it is documented, and the link is
-- derived from the same repository pointer a diagnostic's `docs` carries. So each has
-- to be one `nupp reference --section` follows, and to name the page it reaches.
function M.everyAnnotationHoverLinkLeadsToASection()
    local reference = require("nupp.tools.reference")
    local annotations = require("nupp.compiler.annotations")
    local registry = annotations.new(true)
    annotations.hydrateBuiltins(registry, require("nupp.compiler.types"))
    local pointers = {}
    for name, definition in pairs(registry.byname) do
        if definition.docsPath then
            pointers[#pointers + 1] = {"@" .. name, definition.docsPath}
        end
        for memberName, member in pairs(definition.members or {}) do
            if member.docsPath then
                pointers[#pointers + 1] = {"@" .. name .. "." .. memberName, member.docsPath}
            end
        end
    end
    assert(#pointers >= 26, "every built-in annotation is reached: " .. #pointers)
    local root = HERE .. "/.."
    local unresolved = {}
    for _, pair in ipairs(pointers) do
        local name, pointer = pair[1], pair[2]
        local path = pointer:match("^([^#]*)")
        local ok = pointer:match("^docs/[%w%-_/]+%.md#[%w%-]+$") ~= nil
        if ok then
            local found = reference.pointerSections(pointer, root)
            ok = found[1] ~= nil and found[1].section.origin == path
        end
        if not ok then
            unresolved[#unresolved + 1] = name .. " -> " .. pointer
        end
    end
    table.sort(unresolved)
    assert(#unresolved == 0, "hover links that lead nowhere:\n  " .. table.concat(unresolved, "\n  "))
    local lsp = require("nupp.tools.lsp")
    assert(lsp.siteUrl("docs/api.md#annotation-aot") == "https://nupp.org/api#annotation-aot")
    assert(
        lsp.siteUrl(
            "docs/learn/performance/ahead-of-time/index.md#annotation-guarantees"
        ) == "https://nupp.org/learn/performance/ahead-of-time#annotation-guarantees"
    )
end

-- A lint is a code the compiler reports by name, and `explain --list` is where a
-- reader finds what one means. A lint without an entry of its own falls back to
-- the family's generic rule and is missing from the list.
function M.everyLintHasAnEntryOfItsOwn()
    local listed = {}
    for _, code in ipairs(explain.codes()) do
        listed[code] = true
    end
    for _, lint in ipairs(require("nupp.compiler.lints").all) do
        assert(listed[lint.code], lint.code .. " (" .. lint.name .. ") has no explain entry")
    end
end

function M.lookupIsCaseInsensitiveThroughTheCommand()
    local _, out = incli.run({"explain", "nupp2119", "--json"})
    local decoded = json.decode(out)
    assert(decoded.code == "NUPP2119", "a lower case code resolves: " .. out)
    assert(decoded.family == false, "and has an entry of its own")
    assert(decoded.wrong and decoded.right, "with both examples")
end

function M.listRefusesACodeItWouldIgnore()
    local code, _, _, both = incli.run({"explain", "--list", "NUPP2004"})
    local out = both .. "__exit__:" .. code
    assert(out:find("__exit__:2", 1, true), "a code beside --list is a usage error: " .. out)
    assert(out:find("does not take one", 1, true), "and says why: " .. out)
end

function M.malformedCodeIsAUsageErrorOnStderr()
    local status, out, err = incli.run({"explain", "NUPP2wat"})

    assert(status ~= 0, "a malformed code fails")
    assert(out == "", "a usage error writes no stdout: " .. out)
    assert(err:find("unknown diagnostic code NUPP2wat", 1, true), "stderr identifies the code: " .. err)
end

function M.jsonAndSchemaOutputAreByteStable()
    local function output(arguments)
        local _, out = incli.run(incli.words("explain " .. arguments))
        return out
    end

    for _, arguments in ipairs({"NUPP2149 --json", "--list --json", "--schema"}) do
        local first = output(arguments)
        local second = output(arguments)
        assert(first == second, arguments .. " changes bytes between processes")
    end
end

return M
