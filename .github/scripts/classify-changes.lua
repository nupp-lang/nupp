-- Which correctness obligations a change actually has.
--
-- Returns, for a list of changed paths, the jobs that can observe their effects.
-- An unclassified path selects the general jobs because its reach is unknown.
-- The C proofs require an explicit match to a covered C input.
--
-- Plain Lua 5.1 with no dependencies, because this runs in the cheap gate before any
-- toolchain is provisioned, and because
-- `tests/tools/repository/cichangeclassifiertest.nupp` has to be able to require it and
-- assert on representative files.

local classifier = {}

-- A JSON reader for the subset this repository's own data files use: objects,
-- arrays, strings, numbers, and the three literals. Deliberately strict, so a
-- malformed map is a parse error rather than a silently truncated document.
function classifier.decodeJson(text)
    local position = 1

    local function fail(what)
        error(("%s at byte %d"):format(what, position), 0)
    end

    local function skip()
        local _, stop = text:find("^[ \t\r\n]*", position)
        position = stop + 1
    end

    local value

    local function string_()
        position = position + 1
        local parts = {}
        while true do
            local character = text:sub(position, position)
            if character == "" then
                fail("unterminated string")
            elseif character == '"' then
                position = position + 1

                return table.concat(parts)
            elseif character == "\\" then
                local escape = text:sub(position + 1, position + 1)
                local simple = {
                    ['"'] = '"',
                    ["\\"] = "\\",
                    ["/"] = "/",
                    b = "\b",
                    f = "\f",
                    n = "\n",
                    r = "\r",
                    t = "\t",
                }
                if simple[escape] then
                    parts[#parts + 1] = simple[escape]
                    position = position + 2
                elseif escape == "u" then
                    -- No file here needs one, and accepting it without
                    -- implementing it would be the kind of quiet wrong answer
                    -- this whole check exists to prevent.
                    fail("\\u escapes are not supported")
                else
                    fail("unknown escape")
                end
            else
                parts[#parts + 1] = character
                position = position + 1
            end
        end
    end

    function value()
        skip()
        local character = text:sub(position, position)
        if character == "{" then
            position = position + 1
            local object = {}
            skip()
            if text:sub(position, position) == "}" then
                position = position + 1

                return object
            end
            while true do
                skip()
                if text:sub(position, position) ~= '"' then
                    fail("expected a key")
                end
                local key = string_()
                skip()
                if text:sub(position, position) ~= ":" then
                    fail("expected ':'")
                end
                position = position + 1
                object[key] = value()
                skip()
                local separator = text:sub(position, position)
                position = position + 1
                if separator == "}" then
                    return object
                elseif separator ~= "," then
                    fail("expected ',' or '}'")
                end
            end
        elseif character == "[" then
            position = position + 1
            local array = {}
            skip()
            if text:sub(position, position) == "]" then
                position = position + 1

                return array
            end
            while true do
                array[#array + 1] = value()
                skip()
                local separator = text:sub(position, position)
                position = position + 1
                if separator == "]" then
                    return array
                elseif separator ~= "," then
                    fail("expected ',' or ']'")
                end
            end
        elseif character == '"' then
            return string_()
        elseif text:find("^true", position) then
            position = position + 4

            return true
        elseif text:find("^false", position) then
            position = position + 5

            return false
        elseif text:find("^null", position) then
            position = position + 4

            return nil
        end

        local number = text:match("^%-?%d+%.?%d*[eE]?[%+%-]?%d*", position)
        if number and number ~= "" then
            position = position + #number

            return tonumber(number)
        end
        fail("unexpected character " .. ("%q"):format(character))
    end

    local decoded = value()
    skip()
    if position <= #text then
        fail("trailing content")
    end

    return decoded
end

-- Repository-relative C inputs keyed by the names accepted by nupp task proofs.
-- The shared proofintrinsics.h header applies to every harness.
local proofInputs = {
    [
        "bundle-header"
    ] = {
        "native/corebridge/main.c",
        "native/corebridge/netbridge.h",
        "native/corebridge/reactor.h",
        "native/corebridge/transport.h",
        "native/httpcurl/uriidna.h",
        "native/proofs/bundleheaderproof.c",
    },
    [
        "file-io-tickets"
    ] = {
        "native/corebridge/uv.c",
        "native/corebridge/filetickets.h",
        "native/corebridge/reactor.h",
        "native/corebridge/transport.h",
        "native/proofs/fileticketproof.c",
    },
    [
        "http-response-headers"
    ] = {
        "native/httpcurl/transport.c",
        "native/httpcurl/transport.h",
        "native/httpcurl/replyheaders.h",
        "native/proofs/replyheadersproof.c",
    },
    [
        "markdown-allocator"
    ] = {"native/markdown/markdown.c", "native/markdown/allocationbudget.h", "native/proofs/markdownallocatorproof.c",},
    [
        "ring-buffer"
    ] = {
        "native/httpcurl/transport.c",
        "native/httpcurl/transport.h",
        "native/httpcurl/ringbuffer.h",
        "native/proofs/ringbufferproof.c",
    },
    [
        "tcp-lifecycle"
    ] = {
        "native/corebridge/tcp.c",
        "native/corebridge/tcp.h",
        "native/corebridge/streamio.c",
        "native/corebridge/streamio.h",
        "native/proofs/tcplifecycleproof.c",
        "native/proofs/tcpmodel/uv.h",
    },
}

-- Ordered, but not first-match-wins: a path contributes every surface whose
-- pattern it matches. `src/nupp/compiler/aot/lower.nupp` is both the AOT surface
-- and the compiler surface, and dropping either would lose a real obligation.
-- A rule's third entry exempts exact paths from it, and `except` exempts
-- patterns.
local rules = {
    {"^docs/", {"docs"}},
    {"%.md$", {"docs"}, except = {"^specs/"}},
    -- Design specs are outside the documentation target's sources and pages.
    {"^specs/.*%.md$", {"specs"}},
    -- `builtinwithouttest` reads this page, and it runs outside the docs group.
    {"^docs/learn/projects/builtins%.md$", {"docs", "packaging"}},
    {"^scripts/build%-pages%.mjs$", {"docs"}},
    {"^scripts/docs%-serve%.mjs$", {"docs"}},

    {"^src/nupp/compiler/aot/", {"compiler", "aot", "browser"}},
    {"^src/nupp/tools/build/project%.nupp$", {"compiler"}},
    {"^src/nupp/compiler/check/aot%.nupp$", {"compiler", "aot"}},
    {"^src/nupp/compiler/constspecialize%.nupp$", {"compiler"}},
    {"^src/nupp/compiler/scalarintrinsics%.nupp$", {"compiler"}},
    {"^src/nupp/compiler/targetlayout%.nupp$", {"compiler"}},
    {"^src/nupp/compiler/targetprofile%.nupp$", {"compiler"}},
    {"^src/nupp/compiler/capabilities%.nupp$", {"compiler", "browser", "aot"}},
    {"^src/nupp/tools/benchrunner%.nupp$", {"compiler", "measurement"}},
    {"^src/nupp/tools/cli/bench%.nupp$", {"compiler", "cli", "measurement"}},
    {"^src/nupp/tools/cli/", {"compiler", "cli"}},
    -- The tools are built with the compiler, ship in its binary and are verified by
    -- its suite and its fixpoint, so they select what compiler source does.
    {"^src/nupp/tools/", {"compiler"}},
    {"^scripts/module%-exports%.lua$", {"compiler"}},
    {"^src/nupp/compiler/", {"compiler"}},
    {"^src/simd%.nupp$", {"library", "aot", "browser", "simd"}},
    {"^src/simd/", {"library", "aot", "browser", "simd"}},
    -- The generated conformance programs allocate and view their lanes through
    -- these modules on both native and Wasm routes.
    {"^src/nupp/array%.nupp$", {"library", "simd"}},
    {"^src/nupp/mem/span%.nupp$", {"library", "simd"}},
    {"^src/nupp/soa%.nupp$", {"library", "simd"}},
    {"^src/bytes/_representation%.nupp$", {"library", "browser", "native", "simd"}},
    {"^src/nupp/runtime/storage%.nupp$", {"library", "browser", "native", "simd"}},
    {"^src/nupp/runtime/provider/nativestorage%.nupp$", {"library", "browser", "native", "simd"}},
    -- The browser and native UUID providers both implement this interface.
    {"^src/nupp/util/spi%.nupp$", {"library", "browser", "native"}},
    {"^src/utf8%.nupp$", {"library"}},
    {"^src/serde/valuebuilder%.nupp$", {"library"}},
    {"^src/debug/log%.nupp$", {"library"}},
    {"^src/warn%.nupp$", {"library"}},
    {"^src/io/", {"library", "native", "macos-platform"}},
    {"^src/assert%.nupp$", {"library"}},
    {"^src/io/cli%.nupp$", {"library", "cli"}},
    {"^src/types/", {"compiler", "library"}},
    {"^src/own%.nupp$", {"compiler", "library"}},
    {"^scripts/wgpu%-native", {"gpu"}},
    {"^src/nupp/runtime/provider/wgpu", {"gpu"}},
    {"^src/nupp/runtime/provider/gpudevice%.nupp$", {"gpu"}},
    {"^src/nupp/runtime/provider/gpucosts%.nupp$", {"gpu"}},
    {"^src/nupp/runtime/provider/nativegpu%.nupp$", {"gpu"}},
    {"^tests/stdlib/io/gpu/", {"gpu"}},
    {"^tests/tools/toolchain/wgpunativepintest%.mjs$", {"gpu"}},
    {"^tests/fixtures/wgpu/", {"gpu"}},
    {"^tests/fixtures/naga%-panic%.spv$", {"gpu"}},
    {"^%.github/scripts/wgpu%-conformance%.lua$", {"gpu"}},
    {"^%.github/scripts/test%-gpu%-conformance%.sh$", {"gpu"}},
    {"^%.github/scripts/test%-gpu%-conformance%-windows%.sh$", {"gpu"}},
    {"^%.github/scripts/test%-wgpu%-conformance%.mjs$", {"gpu"}},
    {"^src/nupp/gpu/", {"library", "gpu"}},
    {"^src/nupp/compiler/gpu/", {"gpu"}},
    {"^bench/wgpu%-spike/typed/counted%.nupp$", {"gpu"}},
    {"^src/debug/bench%.nupp$", {"library", "measurement"}},
    {"^src/nupp/bench/internal/", {"library", "measurement"}},
    {"^src/io/gpu/", {"library", "gpu"}},
    {"^src/events%.nupp$", {"library"}},
    {
        "^src/nupp/runtime/",
        {"library", "browser", "native"},
        {
            ["src/nupp/runtime/provider/wgpu.nupp"] = true,
            ["src/nupp/runtime/provider/wgpumemory.nupp"] = true,
            ["src/nupp/runtime/provider/wgpurender.nupp"] = true,
            ["src/nupp/runtime/provider/gpudevice.nupp"] = true,
            ["src/nupp/runtime/provider/gpucosts.nupp"] = true
        }
    },
    -- The native core's build tooling: it builds the guest programs and
    -- runtime units the core runs, so it reaches what core runtime code does.
    {"^src/nupp/core/", {"native", "macos-platform"}},
    {"^src/nupp/io/", {"library", "native", "macos-platform"}},
    -- What the native core runs and how its programs are lowered and selected:
    -- the core's guests and units run against their inventoried baseline
    -- (tests/core/guests/acceptance.nupp) when any of it changes.
    {"^src/nupp/runtime/core/", {"core"}},
    {"^src/nupp/core/", {"core"}},
    {"^src/nupp/compiler/vm/", {"core"}},
    {"^src/nupp/compiler/backend/", {"core"}},
    {"^tests/core/", {"core"}},
    -- The C bridge the guests run through, which that leg also runs under
    -- the sanitizers.
    {"^native/corebridge/", {"core"}},
    -- The CBMC harnesses run in their own job, selected by proofInputs above.
    -- Like the core tests, they are linted with the bridge they prove.
    {"^native/proofs/", {"core", "tests"}},
    -- The host facility's browser and native providers both implement it.
    {"^src/os/host%.nupp$", {"library", "browser", "native"}},
    {"^src/math/random%.nupp$", {"library", "browser"}},
    {"^src/math/internal/random%.nupp$", {"library", "browser"}},
    {"^src/package/nupp/", {"compiler", "library", "browser", "native"}},
    {"^src/nupp/", {"library"}},

    -- The core's portable lowering has a Linux guest smoke test. C bridges,
    -- host providers and the runtime build can still change Mac execution.
    {"^src/nupp/runtime/", {"macos-platform"}, except = {"^src/nupp/runtime/core/"}},
    {"^src/nupp/runtime/core/foreignabi%.nupp$", {"macos-platform"}},
    {"^src/nupp/compiler/targetlayout%.nupp$", {"macos-platform"}},
    {"^src/nupp/compiler/targetprofile%.nupp$", {"macos-platform"}},
    {"^src/nupp/compiler/vm/nativeos%.nupp$", {"macos-platform"}},
    {"^src/nupp/compiler/vm/nativeframecontract%.nupp$", {"macos-platform"}},
    {"^src/nupp/compiler/vm/nativeservice%.nupp$", {"macos-platform"}},
    {"^native/", {"native", "macos-platform"}, except = {"^native/proofs/"}},
    -- The VM's declarations and modules, which the compiler carries.
    {"^vm/", {"native", "macos-platform"}},
    {"^runtime/wasm/", {"browser"}},
    {"^runtime/", {"native"}},
    {"^runtime/", {"macos-platform"}, except = {"^runtime/wasm/"}},
    {"^NOTICE%.md$", {"native"}},
    {"^notices/", {"native"}},

    -- The code a Windows runner can answer differently from a Linux one: the
    -- runtime, the C bridge, child processes and bundles. A pull request that
    -- touches these keeps a small Windows subset (`classifier.forPullRequest`)
    -- instead of finding the failure first in the merge queue.
    {"^native/corebridge/", {"windows-pr"}, except = {"%.md$"}},
    {"^scripts/core%-bridge", {"windows-pr"}},
    {"^tests/core/[^/]*%.c$", {"windows-pr"}},
    {"^tests/core/catalog%-process", {"windows-pr"}},
    {
        "^src/nupp/runtime/",
        {"windows-pr"},
        {
            ["src/nupp/runtime/provider/wgpu.nupp"] = true,
            ["src/nupp/runtime/provider/wgpumemory.nupp"] = true,
            ["src/nupp/runtime/provider/wgpurender.nupp"] = true,
            ["src/nupp/runtime/provider/gpudevice.nupp"] = true,
            ["src/nupp/runtime/provider/gpucosts.nupp"] = true
        }
    },
    {"^src/nupp/core/", {"windows-pr"}},
    {"^src/io/internal/process/", {"windows-pr"}},
    {"^src/nupp/compiler/process%.nupp$", {"windows-pr"}},
    {"^src/nupp/compiler/bundled", {"windows-pr"}},
    {"^tests/stdlib/io/process/", {"windows-pr"}},
    {"^tests/processargumenttest%.nupp$", {"windows-pr"}},
    {"^tests/compiler/project/contracts/process/", {"windows-pr"}},
    {"^tests/helpers/bundlefixture%.nupp$", {"windows-pr"}},
    {"^tests/tools/packaging/bundle/", {"windows-pr"}},

    {"^templates/", {"packaging"}},
    -- Only the manifest and its standalone check have no compiler inputs.
    {"^editors/vscode/package%.json$", {"vscode-manifest"}},
    {"^editors/vscode/scripts/check%-extension%.js$", {"vscode-manifest"}},
    {
        "^editors/",
        {"editors"},
        {["editors/vscode/package.json"] = true, ["editors/vscode/scripts/check-extension.js"] = true,}
    },

    -- The budget suite compiles these and holds what they compile to: an edit to
    -- one moves a budget, so it has to reach the suite holding it.
    {"^bench/[^/]+%.bench%.nupp$", {"tests", "measurement"}},
    {"^bench/", {"measurement"}},
    {"^evals/", {"evals"}},

    {"^tests/tools/bench/benchrunnertest%.lua$", {"tests", "measurement"}},
    {"^tests/tools/bench/process/", {"tests", "measurement"}},
    {"^tests/helpers/benchprocess%.nupp$", {"tests", "measurement"}},
    {"^tests/fixtures/bench_", {"tests", "measurement"}},
    -- The tier-up suite builds a guest that carries the compiler. These files
    -- can change its result through lowering, the bridge, the guest scope or
    -- the fixture itself. The other rules still contribute their own surfaces.
    {"^src/nupp/compiler/pe/tierup%.nupp$", {"tier-up"}},
    {"^src/nupp/compiler/pe/graphstage%.nupp$", {"tier-up"}},
    {"^src/nupp/compiler/backend/x64/", {"tier-up"}},
    {"^src/nupp/compiler/backend/allocate%.nupp$", {"tier-up"}},
    {"^src/nupp/compiler/backend/nativegraph%.nupp$", {"tier-up"}},
    {"^src/nupp/compiler/vm/nativeservice%.nupp$", {"tier-up"}},
    {"^native/corebridge/main%.c$", {"tier-up"}},
    {"^src/nupp/core/guestshim%.nupp$", {"tier-up"}},
    {"^src/nupp/core/x64runtime%.nupp$", {"tier-up"}},
    {"^src/nupp/runtime/core/guestscope%.nupp$", {"tier-up"}},
    {"^src/nupp/runtime/core/tiering%.nupp$", {"tier-up"}},
    {"^src/nupp/runtime/core/compiledcode%.nupp$", {"tier-up"}},
    {"^tests/compiler/pe/petieruptest%.lua$", {"tier-up"}},
    {"^tests/compiler/pe/x64guestharness%.lua$", {"tier-up"}},
    {"^tests/helpers/corebridge%.nupp$", {"tier-up"}},
    {"^tests/compiler/pe/tierup/", {"tier-up"}},
    {"^tests/compiler/pe/corpus/scalar%.nupp$", {"tier-up"}},
    {"^tests/compiler/pe/corpus/scalarsamples%.lua$", {"tier-up"}},
    {"^tests/stdlib/serde/json/jsonfuseddifferentialtest%.nupp$", {"tests", "aot"}},
    {"^tests/integration/simd/", {"tests", "aot"}},
    {"^tests/integration/acceptance/", {"tests"}},
    {"^tests/tools/packaging/pages%-current%.test%.mjs$", {"docs"}},
    {
        "^tests/",
        {"tests"},
        {
            ["tests/tools/packaging/pages-current.test.mjs"] = true,
            ["tests/stdlib/io/gpu/gpudevicetest.nupp"] = true,
            ["tests/stdlib/io/gpu/gpuspirvtest.nupp"] = true,
            ["tests/stdlib/io/gpu/gpusupport.nupp"] = true,
            ["tests/tools/toolchain/wgpunativepintest.mjs"] = true,
            ["tests/fixtures/wgpu/abi.c"] = true,
            ["tests/fixtures/naga-panic.spv"] = true
        }
    },

    -- What a clean machine's setup, build and packaging run through. The
    -- launcher stays `everything` as well, as it was while no rule claimed it.
    {"^bin/", {"bootstrap", "everything"}},
    {"^scripts/toolchain", {"bootstrap"}},
    {"^scripts/core%-cli$", {"bootstrap"}},
    {"^scripts/core%-overlay", {"bootstrap"}},
    {"^scripts/core%-self%-build$", {"bootstrap"}},
    {"^scripts/core%-bridge", {"bootstrap"}},
    {"^scripts/stage0%-runtime$", {"bootstrap"}},
    {"^scripts/host%-machine$", {"bootstrap"}},
    {"^scripts/native%-libraries$", {"bootstrap"}},
    {"^scripts/c%-libraries/", {"bootstrap"}},
    {"^src/nupp/tools/build/package%.nupp$", {"bootstrap"}},
    {"^src/nupp/core/guestbuild%.nupp$", {"bootstrap"}},

    -- Only the local coordinator and its contract tests are independent of
    -- the compiler. The bootstrap driver still selects the full matrix.
    {"^scripts/validate%-local$", {"local-validation"}},
    {"^%.github/scripts/test%-validate%-local%.mjs$", {"local-validation"}},

    -- Avoozl reads this for task coordination. The compiler matrix only
    -- consumes the source and CI files reached by the tasks it queues.
    {"^%.github/avoozl%-toolkit%.json$", {"automation"}},
    -- The work loop's status workflows read PR and status data and build
    -- nothing; the classify job checks the lens gate's triggers on every run.
    {"^%.github/workflows/minimal%.yml$", {"automation"}},
    {"^%.github/workflows/lens%-gate%.yml$", {"automation"}},
    {"^%.github/workflows/spec%-status%.yml$", {"automation"}},
    {"^%.github/scripts/test%-lens%-gate%.lua$", {"automation"}},

    -- A scheduled job of its own (compile cache verify mode), which no pull
    -- request runs and nothing in the compiler matrix reads.
    {"^%.github/workflows/compile%-cache%-verify%.yml$", {"scheduled"}},

    -- Everything below decides how the whole tree is built, tested or released,
    -- so it has no smaller blast radius than "all of it".
    {
        "^%.github/",
        {"everything"},
        {
            [".github/avoozl-toolkit.json"] = true,
            [".github/workflows/compile-cache-verify.yml"] = true,
            [".github/workflows/minimal.yml"] = true,
            [".github/workflows/lens-gate.yml"] = true,
            [".github/workflows/spec-status.yml"] = true,
            [".github/scripts/test-lens-gate.lua"] = true,
            [".github/scripts/test-validate-local.mjs"] = true,
            [".github/scripts/wgpu-conformance.lua"] = true,
            [".github/scripts/test-gpu-conformance.sh"] = true,
            [".github/scripts/test-gpu-conformance-windows.sh"] = true,
            [".github/scripts/test-wgpu-conformance.mjs"] = true,
        }
    },
    {"^%.githooks/", {"everything"}},
    {"^scripts/toolchain", {"everything"}},
    {
        "^scripts/",
        {"everything"},
        {
            ["scripts/validate-local"] = true,
            ["scripts/wgpu-native"] = true,
            ["scripts/wgpu-native.mjs"] = true,
            ["scripts/wgpu-native.pins.json"] = true
        }
    },
    {"^nupp%.lua$", {"everything"}},
}

-- Every job `required-ci` can wait on. Adding one here without adding it to the
-- workflow, or the other way round, is what
-- `tests/tools/repository/cichangeclassifiertest.nupp` and `.github/ci-coverage.json`
-- exist to catch.
classifier.jobs = {
    "docs-site",
    "fast-checks",
    "compiler-checks",
    "linux-integration",
    "linux-x64",
    "macos-integration",
    "macos-smoke",
    "windows-integration",
    "gpu-linux",
    "gpu-windows",
    "fixpoint",
    "proofs",
}

-- The files every compiler check runs through. A change to one selects every
-- check, as a change to a check's own file selects that check.
classifier.compilerCheckSupport = {"tests/compiler/checks/budget.nupp", ".github/scripts/run-compiler-check.lua",}

--- One check file, `tests/compiler/checks/NAME.json`, read and held to its
--- shape: what it checks, the command that runs it, the floor of cases it
--- must complete and the path prefixes whose change selects it.
function classifier.compilerCheck(name, text)
    local check = classifier.decodeJson(text)

    local function require_(condition, what)
        if not condition then
            error(("compiler check %s %s"):format(name, what), 0)
        end
    end

    require_(type(check) == "table", "is not an object")
    require_(type(check.about) == "string" and check.about ~= "", "does not say what it checks")
    require_(type(check.command) == "table" and #check.command > 0, "has no command")
    for _, word in ipairs(check.command) do
        require_(type(word) == "string", "has a command word that is not a string")
    end
    require_(type(check.floor) == "number" and check.floor >= 1 and check.floor % 1 == 0, "has no floor of cases")
    require_(type(check.paths) == "table" and #check.paths > 0, "names no path that selects it")
    for _, prefix in ipairs(check.paths) do
        require_(type(prefix) == "string" and prefix ~= "", "has an empty path")
    end
    check.name = name

    return check
end

local function readFile(path)
    local handle = assert(io.open(path, "rb"))
    local text = handle:read("*a")
    handle:close()

    return text
end

-- The check files in the checkout, listed once per process: the suites that
-- load this file load it many times over. Outside a Git checkout there are
-- none, which leaves the job unselected rather than failing the run.
local function checkFiles()
    local listed = rawget(_G, "__NUPP_COMPILER_CHECK_FILES")
    if listed then
        return listed
    end
    listed = {}
    local pipe = io.popen(
        'git ls-files --cached --others --exclude-standard -- "tests/compiler/checks/*.json" 2>' .. (
            package.config:sub(1, 1) == "\\" and "NUL" or "/dev/null"
        )
    )
    if pipe then
        for path in pipe:lines() do
            listed[#listed + 1] = (path:gsub("\r$", ""))
        end
        pipe:close()
    end
    rawset(_G, "__NUPP_COMPILER_CHECK_FILES", listed)

    return listed
end

--- Every check file under `tests/compiler/checks/`, sorted by name. `files`
--- and `read` stand in for the checkout's listing and contents.
function classifier.compilerChecks(files, read)
    read = read or readFile
    local checks = {}
    for _, path in ipairs(files or checkFiles()) do
        local name = path:match("^tests/compiler/checks/([%a][%w%-]*)%.json$")
        if name then
            checks[#checks + 1] = classifier.compilerCheck(name, read(path))
        end
    end
    table.sort(checks, function(left, right)
        return left.name < right.name
    end)

    return checks
end

local function underAny(path, prefixes)
    for _, prefix in ipairs(prefixes) do
        if path:sub(1, #prefix) == prefix then
            return true
        end
    end

    return false
end

--- The names of the checks a change selects: every check on a full run,
--- otherwise each whose paths, own file or shared support a path reaches.
function classifier.selectedChecks(checks, paths, full)
    local names = {}
    for _, check in ipairs(checks) do
        local wanted = full
        local own = {"tests/compiler/checks/" .. check.name .. ".json"}
        for _, path in ipairs(paths) do
            if wanted then
                break
            end
            wanted = underAny(path, check.paths)
                or underAny(path, own)
                or underAny(path, classifier.compilerCheckSupport)
        end
        if wanted then
            names[#names + 1] = check.name
        end
    end

    return names
end

--- Which surfaces a path belongs to, and `unclassified` when no rule claims it.
function classifier.surfacesOf(path)
    local found, any = {}, false
    for _, rule in ipairs(rules) do
        local excluded = rule[3]
        local skipped = excluded and excluded[path]
        for _, pattern in ipairs(rule.except or {}) do
            skipped = skipped or path:match(pattern)
        end
        if path:match(rule[1]) and not skipped then
            for _, surface in ipairs(rule[2]) do
                found[surface], any = true, true
            end
        end
    end
    if not any then
        found.unclassified = true
    end

    return found
end

local function onlySurfaces(paths, allowed)
    for _, path in ipairs(paths) do
        for surface in pairs(classifier.surfacesOf(path)) do
            if not allowed[surface] then
                return false
            end
        end
    end

    return #paths > 0
end

--- Whether every path is documentation or a design spec, and there is one.
function classifier.docsOnly(paths)
    return onlySurfaces(paths, {docs = true, specs = true})
end

--- The local validator has its own contract checks in the classifier job.
--- A mixed change still uses the whole queue diff.
function classifier.queueEntryOnly(paths)
    return classifier.docsOnly(paths) or onlySurfaces(paths, {["local-validation"] = true})
end

--- Both the merge group and the push must agree on the tip's coverage.
function classifier.queueEntryFile(name)
    local paths = {}
    for line in io.lines(name) do
        if line ~= "" then
            paths[#paths + 1] = line
        end
    end

    return classifier.queueEntryOnly(paths)
end

local function select(jobs, name, why, reasons)
    if not jobs[name] then
        jobs[name], reasons[name] = true, why
    end
end

-- The Linux x64 backend runs these suites independently of the ARM matrix.
-- Only a complete suite-only selection can prove that none of them changed.
local backendSuites = {
    pegraphemittest = true,
    pegraphstagetest = true,
    pesafepointtest = true,
    pepublishtest = true,
    petieruptest = true,
}

local function needsBackend(paths, suites)
    if not suites or suites == "" then
        return true
    end
    local reached = {}
    for name in suites:gmatch("%S+") do
        if backendSuites[name] then
            return true
        end
        reached[name] = true
    end
    for _, path in ipairs(paths) do
        local name = path:match("/([%w_]+test)%.lua$") or path:match("/([%w_]+test)%.nupp$")
        if not path:match("^tests/") or not reached[name] then
            return true
        end
    end

    return false
end

--- The selection for a whole change.
---
--- `jobs` is a set of job names, `surfaces` the union of the surfaces the paths
--- reached, and `reasons` says which surface selected each job, so a run can
--- print why it is doing what it is doing. `proofs` lists the selected CBMC
--- task arguments in a stable order, and `checks` the names of the compiler
--- checks the change selects, from `checks` when given and otherwise from the
--- check files in the checkout.
function classifier.classify(paths, suites, checks)
    local surfaces, jobs, reasons = {}, {}, {}
    local changedC = {}
    for _, path in ipairs(paths) do
        if path:match("%.[ch]$") then
            changedC[path] = true
        end
        for surface in pairs(classifier.surfacesOf(path)) do
            surfaces[surface] = true
        end
    end

    -- A change with no paths at all is a manual dispatch or a tag: it has no
    -- diff to narrow, so it gets the general jobs.
    if #paths == 0 then
        surfaces.everything = true
        surfaces.measurement = true
        surfaces["tier-up"] = true
    end

    local function everything(why)
        for _, name in ipairs(classifier.jobs) do
            -- Proofs require a matching C path even on an otherwise full run.
            if name ~= "proofs" and name ~= "macos-smoke" then
                select(jobs, name, why, reasons)
            end
        end
    end

    if surfaces.everything then
        everything("a build, toolchain or workflow input changed")
    end
    if surfaces.unclassified then
        everything("a path no rule classifies changed")
    end

    local proofs = {}
    local shared = changedC["native/proofs/proofintrinsics.h"]
    for name, inputs in pairs(proofInputs) do
        local matched = shared
        for _, path in ipairs(inputs) do
            matched = matched or changedC[path]
        end
        if matched then
            proofs[#proofs + 1] = name
        end
    end
    table.sort(proofs)
    if #proofs > 0 then
        select(jobs, "proofs", "C inputs to the proofs changed", reasons)
    end

    if surfaces.docs then
        select(jobs, "docs-site", "documentation or site sources changed", reasons)
    end

    -- Every source change gets the fast checker and the in-process suites. That
    -- is the floor, not a judgement about what the change can reach.
    local broadSource = surfaces.compiler
        or surfaces.library
        or surfaces.native
        or surfaces.browser
        or surfaces.aot
        or surfaces.gpu
        or surfaces.packaging
        or surfaces.tests
        or surfaces.cli
        or surfaces.editors
        or surfaces.measurement
        or surfaces["tier-up"]
        or surfaces.evals
    if broadSource then
        select(jobs, "fast-checks", "source changed", reasons)
        select(jobs, "linux-integration", "source changed", reasons)
        if needsBackend(paths, suites) then
            select(jobs, "linux-x64", "the Linux x64 backend can observe this change", reasons)
        end
    end

    -- Shared compiler and runtime code, platform code, packaging and test
    -- changes are the ones whose behaviour differs between operating systems.
    if surfaces.compiler or surfaces.native or surfaces.packaging or surfaces.tests or surfaces.cli then
        local why = "shared compiler, runtime, packaging or test code changed"
        select(jobs, "macos-integration", why, reasons)
        select(jobs, "windows-integration", why, reasons)
    end
    if surfaces["windows-pr"] then
        select(jobs, "windows-integration", "runtime, bridge, process or bundle code changed", reasons)
    end
    -- The core's regression step runs only on macOS ARM64, the one target the
    -- core runs on before the flip; the macOS leg composer adds it when the
    -- selection names the `core` surface.
    if surfaces.core then
        select(jobs, "macos-integration", "the native core or its lowering changed", reasons)
    end

    if surfaces.compiler or surfaces.aot or surfaces.library or surfaces.native then
        select(jobs, "fixpoint", "the compiler's own inputs changed", reasons)
    end
    if surfaces.gpu or surfaces.compiler or surfaces.native then
        local why = "GPU sources or a stage beneath them changed"
        select(jobs, "gpu-linux", why, reasons)
        select(jobs, "gpu-windows", why, reasons)
    end

    -- A compiler check names its own paths, so it runs exactly when one of them
    -- changed, and every check runs when the reach of a change is unknown. With
    -- none selected the job has no legs to run.
    local full = surfaces.everything or surfaces.unclassified
    local selectedChecks = classifier.selectedChecks(checks or classifier.compilerChecks(), paths, full)
    jobs["compiler-checks"], reasons["compiler-checks"] = nil, nil
    if #selectedChecks > 0 then
        select(jobs, "compiler-checks", "a compiler check's paths changed", reasons)
    end

    return {surfaces = surfaces, jobs = jobs, reasons = reasons, proofs = proofs, checks = selectedChecks}
end

-- The jobs that provision a macOS or Windows runner.
classifier.nonLinuxJobs = {"macos-integration", "macos-smoke", "windows-integration", "gpu-windows"}

--- Drop the macOS and Windows jobs from a selection, in place.
---
--- They are dropped here rather than skipped in the workflow so that the
--- selection `required-ci` reads agrees with what ran: a job that is not
--- selected may be skipped, and a selected one may not.
function classifier.linuxOnly(selection)
    selection.linuxOnly = true
    for _, name in ipairs(classifier.nonLinuxJobs) do
        if selection.jobs[name] then
            selection.jobs[name] = nil
            selection.reasons[name] = "NUPP_LINUX_ONLY leaves out macOS and Windows"
        end
    end

    return selection
end

--- Nightly and requested full runs keep the macOS suite.
--- A merge candidate can run a native smoke test on the compiler build runner.
function classifier.withoutMacos(selection)
    for _, name in ipairs({"macos-integration", "macos-smoke"}) do
        if selection.jobs[name] then
            selection.jobs[name] = nil
            selection.reasons[name] = "the full macOS suite runs nightly and on request"
        end
    end

    return selection
end

function classifier.withMacosSmoke(selection, undiffed)
    classifier.withoutMacos(selection)
    local surfaces = selection.surfaces
    if undiffed or surfaces.unclassified or surfaces["macos-platform"] or surfaces.bootstrap or surfaces.packaging then
        select(
            selection.jobs,
            "macos-smoke",
            "the native runtime, toolchain or packaging could change",
            selection.reasons
        )
    end

    return selection
end

-- The jobs a pull request or a push to a task branch keeps: the Linux checks
-- that catch most mistakes within the first hour. The merge queue runs the
-- whole selection on the commit it would land, so nothing dropped here goes
-- unrun before the trunk has it.
classifier.pullRequestJobs = {
    "docs-site",
    "fast-checks",
    "compiler-checks",
    "linux-integration",
    "linux-x64",
    "gpu-linux",
    "proofs",
}

--- Narrow a selection to the pull request profile, in place.
---
--- macOS, Windows and the fixpoint are left to the merge queue, the trunk and
--- the nightly run. The fixpoint is also held locally before a compiler change
--- is pushed (AGENTS.md). `macos` keeps the full macOS suite a `[ci macos]`
--- commit or a `ci:macos` label asked for. `windows` keeps the Windows subset
--- (`prLegs` in compose-integration-matrix.lua) for a change that reaches the
--- `windows-pr` surface or carries the `ci:windows` label (`label`); it is for
--- pull requests, not task-branch pushes. NUPP_LINUX_ONLY wins over the label.
function classifier.forPullRequest(selection, macos, windows, label)
    local kept = {}
    for _, name in ipairs(classifier.pullRequestJobs) do
        kept[name] = true
    end
    if macos then
        kept["macos-integration"] = true
    end
    if windows and label and not selection.linuxOnly then
        select(
            selection.jobs,
            "windows-integration",
            "the ci:windows label asked for the Windows subset",
            selection.reasons
        )
    end
    if windows and (label or selection.surfaces["windows-pr"]) then
        kept["windows-integration"] = true
    end
    for _, name in ipairs(classifier.jobs) do
        if selection.jobs[name] and not kept[name] then
            selection.jobs[name] = nil
            selection.reasons[name] = "a pull request runs the Linux checks; the merge queue runs this"
        end
    end

    return selection
end

-- The jobs that need each platform's compiler build, which a trunk push still
-- runs when the queue covered it: the build saves the trunk's caches.
classifier.buildsFor = {
    linux = {"docs-site", "fast-checks", "compiler-checks", "linux-integration", "gpu-linux", "proofs", "fixpoint"},
    windows = {"windows-integration", "gpu-windows"},
}

--- Narrow a trunk push to what the merge queue did not already answer, in place.
---
--- The queue lands the commit it tested, so a trunk push of a commit whose
--- queue run passed repeats every check on the same tree. It keeps what saves
--- a trunk cache: the fast checks save the format and check cache, and the
--- fixpoint restores the queue's receipt for this commit and saves it for the
--- trunk. `selection.builds` names the platforms whose compiler build saves
--- the trunk's compiler, its pieces and the legs' caches.
classifier.queueCoveredJobs = {["fast-checks"] = true, fixpoint = true}

function classifier.forQueueCovered(selection)
    selection.builds = {}
    for _, platform in ipairs({"linux", "windows"}) do
        for _, name in ipairs(classifier.buildsFor[platform]) do
            if selection.jobs[name] then
                selection.builds[#selection.builds + 1] = platform
                break
            end
        end
    end
    for _, name in ipairs(classifier.jobs) do
        if selection.jobs[name] and not classifier.queueCoveredJobs[name] then
            selection.jobs[name] = nil
            selection.reasons[name] = "the merge queue's run of this commit passed it"
        end
    end

    return selection
end

--- The selection as one JSON object, hand-encoded because this runs before any
--- rock tree exists. Only booleans and short identifier-shaped strings are
--- emitted, so the escaping this omits cannot arise.
function classifier.encode(selection)
    local parts = {}
    for _, name in ipairs(classifier.jobs) do
        parts[#parts + 1] = ('"%s":%s'):format(name, selection.jobs[name] and "true" or "false")
    end
    local surfaces = {}
    for surface in pairs(selection.surfaces) do
        surfaces[#surfaces + 1] = surface
    end
    table.sort(surfaces)
    local quoted = {}
    for index, surface in ipairs(surfaces) do
        quoted[index] = ('"%s"'):format(surface)
    end

    return ("{%s,\"surfaces\":[%s]}"):format(table.concat(parts, ","), table.concat(quoted, ","))
end

-- Run as a program: paths on the command line, or on standard input when none
-- are given. Writes the JSON document on standard output, and one
-- `name=true|false` line per job to `$GITHUB_OUTPUT` when that is set.
local invokedDirectly = arg ~= nil and type(arg[0]) == "string" and arg[0]:match("classify%-changes%.lua$") ~= nil
if invokedDirectly then
    local paths = {}
    for index = 1, #arg do
        paths[#paths + 1] = arg[index]
    end
    if #paths == 0 then
        for line in io.stdin:lines() do
            line = line:gsub("%s+$", "")
            if line ~= "" then
                paths[#paths + 1] = line
            end
        end
    end

    local selection = classifier.classify(paths, os.getenv("NUPP_CI_SUITES"))
    local macos = os.getenv("NUPP_CI_MACOS_MODE")
    if macos == "smoke" then
        classifier.withMacosSmoke(selection, #paths == 0)
    elseif macos == "off" then
        classifier.withoutMacos(selection)
    end
    if os.getenv("NUPP_CI_LINUX_ONLY") == "true" then
        classifier.linuxOnly(selection)
    end
    if os.getenv("NUPP_CI_PR_PROFILE") == "true" then
        classifier.forPullRequest(
            selection,
            macos == "full",
            os.getenv("NUPP_CI_WINDOWS_PR") == "true",
            os.getenv("NUPP_CI_WINDOWS_LABEL") == "true"
        )
    end
    if os.getenv("NUPP_CI_QUEUE_COVERED") == "true" then
        classifier.forQueueCovered(selection)
    end
    io.stdout:write(classifier.encode(selection), "\n")
    for _, name in ipairs(classifier.jobs) do
        local chosen = selection.jobs[name] and "true" or "false"
        io.stderr:write(("%-20s %-5s %s\n"):format(name, chosen, selection.reasons[name] or ""))
    end
    local output = os.getenv("GITHUB_OUTPUT")
    if output then
        local handle = assert(io.open(output, "a"))
        for _, name in ipairs(classifier.jobs) do
            handle:write(("%s=%s\n"):format(name, selection.jobs[name] and "true" or "false"))
        end
        handle:write("proof-names=", table.concat(selection.proofs, " "), "\n")
        local legs = {}
        for index, name in ipairs(selection.jobs["compiler-checks"] and selection.checks or {}) do
            legs[index] = ('"%s"'):format(name)
        end
        handle:write("compiler-check-legs=[", table.concat(legs, ","), "]\n")
        handle:write("queue-builds=", table.concat(selection.builds or {}, " "), "\n")
        handle:write("selection=", classifier.encode(selection), "\n")
        handle:close()
    end
end

return classifier
