-- The legs of each platform the classifier selected, as one matrix apiece.
--
-- A platform's suites used to be one job: provision, build, then every lane
-- one after another, which is two hours on Linux and past four on macOS. They
-- are legs here instead. Each is a job of its own on a runner of its own, so a
-- platform's wall clock is its slowest leg rather than the sum of them, and a
-- failure names the lane it is in. What a leg costs to start is restoring the
-- compiler and the test runner its platform built once.
--
-- A matrix that is computed makes the selection reviewable as data: this table
-- is the whole account of what runs where. There is one per platform because a
-- job waits on everything it names, and one job holding every platform's legs
-- kept the Linux legs waiting on the Windows compiler.
--
-- Writes `<platform>-legs=<json>` and `build-<platform>=true|false` for each
-- platform to `$GITHUB_OUTPUT`, and the same to standard output so a run's log
-- says what it decided.

local composer = {}

-- What a platform's lanes leave to the legs that run a group by name.
local GROUPED = "external-corpus,measurement,tier-up,native-runtime,awaits-core"
-- The fast checks already require canonical formatting for the whole tree.
if os.getenv("SELECTED_FAST_CHECKS") == "true" then
    GROUPED = GROUPED .. ",tree-format"
end

-- The surfaces whose suites have legs of their own. A run composes those legs
-- only when the classifier selected the surface.
local SURFACES = {["measurement"] = "SELECTED_MEASUREMENT", ["tier-up"] = "SELECTED_TIER_UP"}

-- These suites own each fixture within its case. Dealing their cases
-- together prevents the largest suites from setting the runtime of a shard.
-- pesafepointtest, the heaviest shell suite, is dealt by case for the same
-- reason as guestartifactcallstest below: in a Linux shell leg its compiles ran
-- four at once until the Linux arm64 runner shut down.
local SHELL_CASES = "benchprojectstest,referencetest,buildtest,bundlethreadtest,builtinyamltest,sqliteclosuretest,lsptest,"
    .. "pesafepointtest"
local WINDOWS_SHELL_CASES = SHELL_CASES .. ",parallelchecktest,hotreloadtest,builtinpackagetest"
-- guestartifactcallstest is the heaviest shared suite, so the deal always
-- gives it to the first shard, where four workers ran its guest builds
-- at once: on Linux arm64 that shard's runner shut down six minutes into
-- the set holding it, in about half the runs of 8 December.
local SHARED_CASES = "serdedocumentcontracttest,serdebindingcontracttest,serdeprotocolcontracttest,builtinclosuretest,"
    .. "guestartifactcallstest"

-- These suites check the same typed import. One worker pays for serde.xml
-- once. The external conformance corpus stays in its own group.
local XML_SUITES = "xmlcodecdecodetest xmlcodecencodetest xmldifferentialtest xmlencodingtest xmlfeedstest"
    .. " xmlnamespacestest xmlreadertest xmlstreamingtest xmltreetest xmlwritertest"
local SHARED_EXCLUSIONS = SHARED_CASES .. "," .. XML_SUITES:gsub(" ", ",")

local function xmlLeg()
    return {kind = "lane", title = "xml", select = XML_SUITES, jobs = 1}
end

local function caseLeg(title, suites, shards)
    return {kind = "lane", title = title, select = "--case-shards=" .. suites, shards = shards, jobs = 1}
end

--- Marks a leg the pull request's Windows subset runs. A pull request that
--- changes the runtime, the C bridge, processes or bundles runs these and
--- leaves the rest to the merge queue (`classifier.forPullRequest`). The
--- subset is the native gates (which run the bridge contracts), the
--- preflight, runner and worker-channel legs, the process suites and the
--- bundle cases, so it ends no later than the queue's slowest of those legs.
local function pr(leg)
    leg.pr = true

    return leg
end

--- A leg that runs only when the change reaches `surface`, a key of `SURFACES`.
local function when(surface, leg)
    assert(SURFACES[surface], surface)
    leg.surface = surface

    return leg
end

--- A leg with its own deadline in minutes. Each deadline is twice the leg's
--- healthy p99, and at least five minutes past its longest healthy run,
--- rounded up to five (docs/evidence/ci-job-deadlines/README.md).
local function deadline(minutes, leg)
    leg.timeout = minutes

    return leg
end

--- A lane's legs. `shards` is how many jobs the lane is dealt across; `batch`
--- bounds how many suites one set of workers lives through (0: all of them),
--- which is what bounds memory in the shared lane (#115); `jobs` is the worker
--- count (0: the runner's own, one per core).
--- `fullOnly` keeps the lane out of a run that is not a full one.
local function lane(name, excluded, shards, batch, jobs, fullOnly, suites)
    return {
        kind = "lane",
        title = name,
        select = ("--lane=%s --exclude-group=%s%s"):format(name, excluded, suites and " --exclude=" .. suites or ""),
        shards = shards,
        batch = batch or 0,
        jobs = jobs or 0,
        fullOnly = fullOnly or false,
    }
end

-- `target` is the triple the core's guests run for on that platform's runner.
--
-- Linux runs on ARM64. The native core that replaces the Rust VM has an
-- ARM64 encoder and no x86 one, so the platform's legs moved to the ARM64
-- runners while the VM still ran there too: the flip is then a runtime
-- switch, not a change of runner and a change of runtime at once.
composer.platforms = {
    {
        key = "linux",
        variable = "SELECTED_LINUX",
        name = "Linux arm64",
        target = "aarch64-unknown-linux-gnu",
        -- The default deadline for the sliced legs of a suite-only change.
        timeout = 60,
        -- A leg's time is its suites' work over its workers: the runner slices a
        -- heavy suite's cases between them, so no one suite is the floor below
        -- the ten minutes of the longest single case. Sized from the timings of
        -- 16 November so that no leg runs much past a quarter of an hour.
        -- The native core ran one worker each when it ran only on macOS; two fit
        -- in this runner's memory, as four shared-lane workers do.
        legs = {
            deadline(40, {kind = "gates", title = "native gates"}),
            -- These two groups ran inside the native gates, one worker and one
            -- suite after another: 51 minutes, when the next leg took 22 (run
            -- 51836883374). The tier suite's longest case is 22 minutes of its
            -- 38, so a third shard would end no sooner. A shard lists the cases
            -- when it runs, so a new case is dealt with the rest.
            when(
                "tier-up",
                deadline(60, {
                    kind = "lane",
                    title = "checked guest tier",
                    select = "--case-shards=petieruptest",
                    shards = 2,
                    jobs = 1
                })
            ),
            when(
                "measurement",
                deadline(60, {
                    kind = "lane",
                    title = "benchmark runner",
                    select = "--group=measurement",
                    shards = 2,
                    jobs = 1
                })
            ),
            deadline(15, {
                kind = "native-core",
                title = "native core",
                select = "--group=native-runtime",
                shards = 4,
                jobs = 2
            }),
            -- No core guest legs yet: on this runner every guest the sanitized
            -- subset ran failed, and the full shards were stopped at forty
            -- minutes by the runner's shutdown signal (19 November). A `core`
            -- leg here, as on macOS below, is all it takes once the core runs.
            deadline(20, {
                kind = "lane",
                title = "worker channels",
                select = "--group=awaits-core",
                shards = 2,
                jobs = 1
            }),
            deadline(35, lane("shared", GROUPED, 4, 32, 0, false, SHARED_EXCLUSIONS)),
            deadline(25, caseLeg("shared cases", SHARED_CASES, 7)),
            -- The delivery suite builds native bundles inside each worker.
            -- A runner shut down when four builds from that suite ran together.
            -- A pull request's run is its slowest Linux leg. This lane was
            -- 7,453 suite-seconds over four legs of two workers, about sixteen
            -- minutes each; over eight it is about eight, near the other legs.
            -- Its longest suite takes about seven.
            {
                kind = "lane",
                title = "isolated",
                select = "--lane=isolated --exclude-group=" .. GROUPED .. " --exclude=bundletest",
                shards = 8,
                jobs = 2,
                timeout = 25
            },
            deadline(25, {
                kind = "lane",
                title = "bundle cases",
                select = "--case-shards=bundletest",
                shards = 6,
                jobs = 2
            }),
            -- A shell worker grows by about 400 MB a suite. Living through a
            -- whole leg, about seven suites, its four workers held 15.4 of the
            -- runner's 15.9 GB six minutes in (run 48448879459), the point at
            -- which `shell 1/3` runners were shut down on 9 December. A set of
            -- workers now lives through eight suites, two apiece; the lowest
            -- free memory was 6.4 GB with ten (run 48452433073). Batches cost
            -- time, each waiting on its slowest suite: three legs took up to
            -- 13.7 minutes, so the lane has four.
            deadline(30, lane("shell", GROUPED, 4, 8, 0, false, SHELL_CASES)),
            deadline(35, caseLeg("shell cases", SHELL_CASES, 6)),
            deadline(35, xmlLeg()),
        },
    },
    {
        key = "macos",
        variable = "SELECTED_MACOS",
        name = "macOS arm64",
        target = "aarch64-apple-darwin",
        -- Three cores and seven gigabytes: shared workers are recycled after
        -- fewer suites, and shell suites, which start children of their own,
        -- run two at a time. Five macOS jobs is what an account runs at once,
        -- so a sixth leg waits for a runner; the shell lane is still split in
        -- two, because as one leg it ran past the timeout (17 November), and
        -- its second half starts as soon as the short native gates leg ends.
        -- Fewer than ten healthy runs of any macOS leg are recorded, too few
        -- to show a tail, so a deadline only rises from its earlier value: the
        -- shell legs ran 148 minutes against 150 and one was stopped there.
        timeout = 300,
        -- The full macOS lanes run nightly or on request. The merge queue's
        -- smoke test runs on the compiler build runner, outside this matrix.
        legs = {
            deadline(150, {
                kind = "gates",
                title = "native gates"
            }),
            deadline(150, {
                kind = "native-core",
                title = "native core",
                select = "--group=native-runtime",
                jobs = 1
            }),
            -- The core's own guests and units on the core, held to their
            -- inventoried baseline (tests/core/guests/acceptance.nupp --ci),
            -- in slices: run only when the selection names the `core` surface
            -- (classify-changes.lua) or the run is a full one.
            {
                kind = "core",
                title = "core guests",
                select = "--group catalog",
                shards = 8,
                jobs = 2,
                timeout = 330,
                coreOnly = true
            },
            -- Give each compiler workload its own runner. Its two modes
            -- share the compiled program and run one after the other.
            {
                kind = "core",
                title = "core compiler",
                select = "--group compiler",
                shards = 4,
                jobs = 1,
                timeout = 330,
                coreOnly = true
            },
            -- The worker-channel suites run on the core in a leg of their
            -- own, as on the VM platforms, whenever the lanes run.
            deadline(150, {
                kind = "lane",
                title = "worker channels",
                select = "--group=awaits-core",
                jobs = 1,
                fullOnly = true
            }),
            deadline(150, lane("shared", GROUPED, 1, 15, nil, true)),
            deadline(275, lane("isolated", GROUPED, 1, nil, nil, true)),
            deadline(300, lane("shell", GROUPED, 2, 0, 2, true)),
        },
    },
    {
        key = "windows-arm64",
        variable = "SELECTED_WINDOWS_ARM64",
        name = "Windows ARM64",
        target = "aarch64-pc-windows-gnullvm",
        -- The default deadline for the legs a suite-only change deals.
        timeout = 65,
        legs = {
            -- A single Windows LSP suite can occupy a shell worker for 17 minutes.
            -- Deal its independent cases into the existing case jobs.
            deadline(30, lane("shell", GROUPED .. ",windows-preflight", 8, 0, 2, false, WINDOWS_SHELL_CASES)),
            deadline(65, caseLeg("shell cases", WINDOWS_SHELL_CASES, 7)),
            deadline(60, pr({kind = "gates", title = "native gates"})),
            -- The two Win64 tier cases under emulation can take about an hour
            -- on top of native preparation and the cold x64 bridge build.
            when(
                "tier-up",
                deadline(
                    100,
                    pr({
                        kind = "win64-tier",
                        title = "checked guest tier"
                    })
                )
            ),
            pr({
                kind = "lane",
                title = "native preflight",
                select = "--group=windows-preflight --exclude=runnertest",
                shards = 2,
                jobs = 2,
                timeout = 15
            }),
            deadline(
                15,
                pr({
                    kind = "lane",
                    title = "runner",
                    select = "--case-shards=runnertest",
                    shards = 2,
                    jobs = 2
                })
            ),
            deadline(
                45,
                pr({
                    kind = "lane",
                    title = "worker channels",
                    select = "--group=awaits-core",
                    shards = 2,
                    jobs = 1
                })
            ),
            -- Child processes are what Windows answers differently. The
            -- lanes run these suites too; this leg is only the pull request's
            -- early answer.
            deadline(
                20,
                pr({
                    kind = "lane",
                    title = "process",
                    select = "processtest processfiletest processnativetest processargumenttest projectprocesstest",
                    jobs = 2,
                    prOnly = true
                })
            ),
            -- Bundle cases finished last in six consecutive full queue
            -- runs through 50889122200. Start them ahead of the shorter
            -- shared shards so the final wave has less work to do.
            deadline(
                60,
                pr({
                    kind = "lane",
                    title = "bundle cases",
                    select = "--case-shards=bundletest",
                    shards = 8,
                    jobs = 2
                })
            ),
            deadline(35, caseLeg("shared cases", SHARED_CASES, 12)),
            {
                kind = "lane",
                title = "isolated",
                select = "--lane=isolated --exclude-group=" .. GROUPED .. ",windows-preflight --exclude=bundletest",
                shards = 10,
                timeout = 30
            },
            deadline(35, lane("shared", GROUPED .. ",windows-preflight", 17, 32, 0, false, SHARED_EXCLUSIONS)),
            deadline(35, xmlLeg()),
        },
    },
}

--- Every leg of one platform, one entry per job. A leg marked `fullOnly` is
--- left out unless `full` is true, and one marked `coreOnly` unless `full` or
--- `core` is. `surfaces` is the set of selected `SURFACES`; a leg of any other
--- surface is left out. `subset` keeps only the legs marked `pr` (a pull request's
--- Windows subset); otherwise a leg marked `prOnly` is left out.
function composer.compose(platform, full, core, subset, surfaces)
    local entries = {}
    for _, leg in ipairs(platform.legs) do
        if (subset and not leg.pr) or (leg.prOnly and not subset) then
            goto continue
        end
        if leg.fullOnly and not full then
            goto continue
        end
        if leg.coreOnly and not (full or core) then
            goto continue
        end
        if leg.surface and not (surfaces and surfaces[leg.surface]) then
            goto continue
        end
        local shards = leg.shards or 1
        for shard = 1, shards do
            local title = leg.title
            if shards > 1 then
                title = ("%s %d/%d"):format(title, shard, shards)
            end
            entries[#entries + 1] = {
                name = platform.name .. " / " .. title,
                -- Names this leg in cache keys and artifacts.
                id = ("%s-%s-%d"):format(platform.key, (leg.title:gsub(" ", "-")), shard),
                timeout = leg.timeout or platform.timeout,
                kind = leg.kind,
                select = leg.select or "",
                shard = shard,
                shards = shards,
                batch = leg.batch or 0,
                jobs = leg.jobs or 0,
                target = platform.target,
                surface = leg.surface,
            }
        end
        ::continue::
    end

    return entries
end

-- Whether suite `name` is one of the entries of a `tests/groups.lua` group:
-- a name, or a `*` glob over names.
local function inGroup(entries, name)
    for _, entry in ipairs(entries or {}) do
        local pattern = "^" .. entry:gsub("%*", ".*") .. "$"
        if name:match(pattern) then
            return true
        end
    end

    return false
end

-- The legs a suite-only change runs, dealt by measured time: at most this
-- many.
composer.SLICE_LEGS = 16

--- A platform's legs when a change touches only suite files, or nil when it must run
--- every lane. A reached suite in a group the lanes leave to their own legs (the
--- external corpus, measurements, tier-up, the native runtime, worker channels,
--- Windows' preflight) runs every lane. Otherwise the platform runs its native gates;
--- the legs of the selected `surfaces`; every shard of each lane that deals a reached
--- suite by case, since those suites are too long for one leg (Windows `bundletest` is
--- two hours of cases); and the other reached suites in up to `SLICE_LEGS` legs that
--- `run-suite-shard.sh` deals by recorded time, two workers each as the heavy lanes
--- run, so no leg holds more than the longest suite does in a full run.
function composer.changedSuites(platform, suites, groups, surfaces)
    for _, name in ipairs(suites) do
        for group in (GROUPED .. ",windows-preflight"):gmatch("[^,]+") do
            if inGroup(groups[group], name) then
                return nil
            end
        end
    end
    local reached = {}
    for _, name in ipairs(suites) do
        reached[name] = true
    end
    local legs, dealt = {}, {}
    for _, entry in ipairs(composer.compose(platform, false, false, false, surfaces)) do
        local cases = entry.select:match("^%-%-case%-shards=(.+)$")
        local deals = false
        for name in (cases or ""):gmatch("[^,]+") do
            deals = deals or reached[name] == true
        end
        if entry.kind == "gates" or entry.surface or deals then
            legs[#legs + 1] = entry
            for name in (cases or ""):gmatch("[^,]+") do
                dealt[name] = true
            end
        end
    end
    local rest = {}
    for _, name in ipairs(suites) do
        if not dealt[name] then
            rest[#rest + 1] = name
        end
    end
    local shards = math.min(#rest, composer.SLICE_LEGS)
    for shard = 1, shards do
        legs[
            #legs + 1
        ] = {
            name = ("%s / changed suites %d/%d"):format(platform.name, shard, shards),
            id = ("%s-changed-suites-%d"):format(platform.key, shard),
            timeout = platform.timeout,
            kind = "lane",
            select = table.concat(rest, " "),
            shard = shard,
            shards = shards,
            batch = 0,
            jobs = 2,
            target = platform.target,
        }
    end

    return legs
end

local FIELDS = {"name", "id", "timeout", "kind", "select", "shard", "shards", "batch", "jobs", "target"}

--- The matrix as JSON, hand-encoded for the reason the classifier's selection
--- is: this runs before any library exists. Every string here is written in
--- this file from letters, digits, spaces and `-/=,_`, so the escaping this
--- omits cannot arise.
function composer.encode(entries)
    local encoded = {}
    for index, entry in ipairs(entries) do
        local parts = {}
        for _, field in ipairs(FIELDS) do
            local value = entry[field]
            parts[#parts + 1] = type(value) == "number" and ('"%s":%d'):format(field, value)
                or ('"%s":"%s"'):format(field, value)
        end
        encoded[index] = "{" .. table.concat(parts, ",") .. "}"
    end

    return "[" .. table.concat(encoded, ",") .. "]"
end

local invokedDirectly = arg ~= nil
    and type(arg[0]) == "string"
    and arg[0]:match("compose%-integration%-matrix%.lua$") ~= nil
if invokedDirectly then
    local selected = {}
    for _, platform in ipairs(composer.platforms) do
        selected[platform.key] = os.getenv(platform.variable) == "true"
    end
    -- Linux also builds for the jobs that are not legs: the fast checks, the
    -- documentation and the fixpoint all run the compiler it saves.
    local builds = {
        linux = selected.linux or os.getenv("SELECTED_LINUX_COMPILER") == "true",
        macos = selected.macos or os.getenv("SELECTED_MACOS_SMOKE") == "true",
        ["windows-arm64"] = selected["windows-arm64"] or os.getenv("SELECTED_WINDOWS_ARM64_COMPILER") == "true",
    }

    local suites = {}
    for name in (os.getenv("SELECTED_SUITES") or ""):gmatch("[%w_]+") do
        suites[#suites + 1] = name
    end
    local groups = #suites > 0 and dofile("tests/groups.lua") or {}
    local surfaces = {}
    for surface, variable in pairs(SURFACES) do
        surfaces[surface] = os.getenv(variable) == "true"
    end

    local output = os.getenv("GITHUB_OUTPUT")
    local handle = output and assert(io.open(output, "a"))
    for _, platform in ipairs(composer.platforms) do
        local legs = {}
        if selected[platform.key] then
            local subset = platform.key == "windows-arm64" and os.getenv("NUPP_CI_WINDOWS_PR") == "true"
            legs = #suites > 0 and composer.changedSuites(platform, suites, groups, surfaces)
                or composer.compose(
                    platform,
                    os.getenv("MACOS_FULL") == "true",
                    os.getenv("SELECTED_CORE") == "true",
                    subset,
                    surfaces
                )
        end
        local lines = (
            "%s-legs=%s\nbuild-%s=%s\n"
        ):format(platform.key, composer.encode(legs), platform.key, builds[platform.key] and "true" or "false")
        io.stdout:write(lines)
        if handle then
            handle:write(lines)
        end
    end
    if handle then
        handle:close()
    end
end

return composer
