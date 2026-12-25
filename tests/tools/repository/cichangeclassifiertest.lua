-- The classifier decides which correctness obligations a change has, so a
-- mistake in it is a defect reaching `main` with a green tick beside it. These
-- cases name representative files and assert that each selects every job
-- capable of observing its effects.
--
-- They also hold the four files that describe CI to one account of it: the
-- classifier, `.github/ci-coverage.json`, the workflow, and `tests/groups.lua`.

local test = require("assert")

local M = {}

local function workflowText(path)
    local file = assert(io.open(path, "rb"))
    -- A Windows checkout translates the workflow to CRLF.
    local workflow = file:read("*a"):gsub("\r\n", "\n")
    file:close()

    return workflow
end

local function compilerWorkflow()
    return workflowText(".github/workflows/compiler.yml")
end

local function workflowShellAvailable()
    return package.config:sub(1, 1) ~= "\\"
        and os.execute("command -v bash >/dev/null && command -v jq >/dev/null") == 0
end

function M.aLateDraftCannotCancelReadyChecks()
    for _, name in ipairs({"compiler", "c-libraries", "measurements"}) do
        local workflow = workflowText(".github/workflows/" .. name .. ".yml")
        local group = assert(workflow:match("\nconcurrency:\n  group: ([^\n]+)"))
        test(group:find("github.ref", 1, true), name .. " groups runs by ref")
        test(group:find("github.event.pull_request.draft && 'draft-' || ''", 1, true), name .. " separates drafts")
    end
end

-- A pull request and the merge queue wait for the short checks alone, and a
-- nightly run started on a pull request's head cannot answer for them.
function M.onlyTheShortChecksHoldUpAPullRequestOrTheQueue()
    local checks = workflowText(".github/workflows/checks.yml")
    test(checks:find("\n  pull_request:\n", 1, true) and checks:find("\n  merge_group:\n", 1, true))
    test(checks:find("\n    name: required-ci\n", 1, true))
    for _, build in ipairs({"actions/prepare", "bin/nupp", "core-cli", "needs:"}) do
        test(not checks:find(build, 1, true), "the short checks use " .. build)
    end
    local triggers = compilerWorkflow():match("\non:\n(.-)\npermissions:")
    test(triggers:find("schedule:", 1, true) and triggers:find("workflow_dispatch:", 1, true))
    for _, event in ipairs({"pull_request:", "merge_group:", "push:"}) do
        test(not triggers:find(event, 1, true), "the nightly run starts on " .. event)
    end
    test(not compilerWorkflow():find("name: required-ci\n", 1, true))
    test(not compilerWorkflow():find("|| 'required-ci'", 1, true))
end

function M.onlyContendedPullRequestsAndFullBackgroundRunsLimitLinuxShards()
    local workflow = compilerWorkflow()
    local linux = assert(workflow:match("\n  integration%-linux:\n(.-)\n  %S"))
    local limit = assert(linux:match("\n      max%-parallel: ([^\n]+)"))
    test.eq(
        limit,
        "${{ (github.event_name == 'schedule' || github.event_name == 'workflow_dispatch') && 8 || "
        .. "(github.event_name == 'pull_request' && needs.classify.outputs.busy == 'true') && 12 || 256 }}"
    )
    test(workflow:find("busy: ${{ steps.capacity.outputs.busy }}", 1, true))
end

function M.aFullMacRunLeavesRoomForTheQueue()
    local file = assert(io.open(".github/workflows/compiler.yml", "rb"))
    local workflow = file:read("*a"):gsub("\r\n", "\n")
    file:close()
    local mac = assert(workflow:match("\n  integration%-macos:\n(.-)\n  %S"))
    local limit = assert(mac:match("\n      max%-parallel: ([^\n]+)"))
    test.eq(limit, "${{ (github.event_name == 'schedule' || github.event_name == 'workflow_dispatch') && 4 || 256 }}")
end

function M.queueSweeperCancelsOnlyVerifiedObsoleteCandidates()
    if workflowShellAvailable() then
        test.eq(os.execute("bash .github/scripts/test-prune-merge-queue-runs.sh"), 0)
    end
end

function M.requiredRunReceiptPreservesQueueTimingAndFailedSteps()
    if workflowShellAvailable() then
        test.eq(os.execute("bash .github/scripts/test-record-required-run.sh"), 0)
    end
end

function M.requiredCiFailsForUnreportedOrUnsuccessfulSelectedJobs()
    if workflowShellAvailable() then
        test.eq(os.execute("bash .github/scripts/test-required-ci.sh"), 0)
    end
end

function M.catalogKernelKeyIncludesTheCheckedPreludeAndProviderModules()
    local inputs = assert(compilerWorkflow():match("env: &catalog%-key%-inputs(.-)run: &catalog%-key%-script"))
    for _, path in ipairs({"vm/prelude/**", "src/nupp/runtime/vm/**", "tests/core/units/nupp.lua"}) do
        test(inputs:find("'" .. path .. "'", 1, true), "catalog kernel cache misses " .. path)
    end
end

function M.compilerCacheKeysUseOnlyTheNearestAncestorMarkers()
    if workflowShellAvailable() then
        test.eq(os.execute("bash .github/scripts/test-trunk-compiler-keys.sh"), 0)
    end
end

function M.queueRestoreRequiresTheCurrentCompilerOrIdenticalProofInputs()
    if workflowShellAvailable() then
        test.eq(os.execute("bash .github/scripts/test-restore-queue-artifact.sh"), 0)
    end
end

function M.suiteTimingDeltasPreserveBothWindowsPlatformHistories()
    if workflowShellAvailable() then
        test.eq(os.execute("bash .github/scripts/test-merge-suite-timings.sh"), 0)
    end
end

function M.buildTraceSummariesPreserveTimingsAndOmitRunnerDetails()
    if workflowShellAvailable() then
        test.eq(os.execute("bash .github/scripts/test-summarize-build-trace.sh"), 0)
    end
end

local function classifier()
    return dofile(".github/scripts/classify-changes.lua")
end

--- The selected jobs for one changed path, as a set.
local function jobsFor(...)
    return classifier().classify({...}).jobs
end

local function selects(path, expected)
    local jobs = jobsFor(path)
    for _, name in ipairs(expected) do
        test(jobs[name], ("%s should select %s"):format(path, name))
    end
end

local function doesNotSelect(path, unexpected)
    local jobs = jobsFor(path)
    for _, name in ipairs(unexpected) do
        test(not jobs[name], ("%s should not select %s"):format(path, name))
    end
end

--- Jobs selected even without a specific matching source path.
local function broadJobs()
    local jobs = {}
    for _, name in ipairs(classifier().jobs) do
        if name ~= "proofs" and name ~= "macos-smoke" then
            jobs[#jobs + 1] = name
        end
    end

    return jobs
end

function M.mergeCandidatesRunOnlyTheApplicableMacosSmoke()
    local ci = classifier()
    for _, path in ipairs({
        "src/nupp/compiler/check/callexpr.nupp",
        "src/nupp/runtime/core/coretables.nupp",
        ".github/workflows/compiler.yml",
        "docs/README.md",
        "tests/editors/lsptest.lua",
    }) do
        local jobs = ci.withMacosSmoke(ci.classify({path}), false).jobs
        test(not jobs["macos-smoke"], path .. " should leave Mac execution to nightly")
        test(not jobs["macos-integration"], path .. " should leave the full Mac run to nightly")
    end
    for _, path in ipairs({
        "src/nupp/core/guestbuild.nupp",
        "native/corebridge/tlsbio.c",
        "src/nupp/compiler/vm/nativeos.nupp",
        "src/nupp/runtime/core/foreignabi.nupp",
        "src/nupp/runtime/provider/nativestorage.nupp",
        "src/nupp/tools/build/package.nupp",
        "scripts/toolchain.pins",
        "uncataloged-input",
    }) do
        local jobs = ci.withMacosSmoke(ci.classify({path}), false).jobs
        test(jobs["macos-smoke"], path .. " should run the Mac smoke test")
        test(not jobs["macos-integration"], path .. " should leave the full Mac run to nightly")
    end
    local smoke = ci.withMacosSmoke(ci.classify({}), true)
    test(smoke.jobs["macos-smoke"], "a missing merge diff keeps a Mac smoke check")
    ci.linuxOnly(smoke)
    test(not smoke.jobs["macos-smoke"], "Linux-only mode drops the Mac smoke check")
    local nightly = ci.classify({}).jobs
    test(nightly["macos-integration"] and not nightly["macos-smoke"])
end

function M.compilerChangeSelectsEveryPlatformAndFixpoint()
    selects("src/nupp/compiler/check/callexpr.nupp", {
        "fast-checks",
        "linux-integration",
        "macos-integration",
        "windows-integration",
        "fixpoint",
        "gpu-linux",
        "gpu-windows",
    })
end

-- The partial evaluator builds the compiler's own functions (the real build
-- routes them through it), so its sources and suites select what any other
-- compiler source or suite does: the compiler's checks and its fixpoint.
function M.partialEvaluatorChangesSelectTheCompilersChecks()
    local source = classifier().classify({"src/nupp/compiler/pe/coreform.nupp"})
    local compiler = classifier().classify({"src/nupp/compiler/check/callexpr.nupp"})
    test(source.surfaces.compiler, "the evaluator is a compiler change")
    test(source.surfaces.library, "the evaluator is library source like the rest of the compiler")
    test.eq(source.peOnly, nil)
    for name in pairs(compiler.jobs) do
        test(source.jobs[name], "an evaluator change should select " .. name)
    end
    test(source.jobs.fixpoint, "an evaluator change runs the fixpoint")
    local suite = classifier().classify({"tests/compiler/pe/pecoreformtest.lua"})
    local other = classifier().classify({"tests/programgraphtest.lua"})
    test(suite.surfaces.tests, "an evaluator suite is a test change")
    for name in pairs(other.jobs) do
        test(suite.jobs[name], "an evaluator suite change should select " .. name)
    end

    -- The group stays, for running the evaluator's suites alone.
    local groups, policy = dofile("tests/groups.lua")
    test.eq(table.concat(groups["partial-evaluation"], ","), "pe*test,!perfbudgettest")
    test.eq(policy.scopeGlobs["pe*test"], "component")
    test.eq(policy.scopes.pecoreformtest, nil, "a PE suite takes its scope from the glob")
    test(
        dofile("scripts/test-selection.lua").select({
            "src/nupp/compiler/pe/coreform.nupp"
        }).all,
        "an evaluator change runs the whole suite locally"
    )
end

-- A pull request or a push to a task branch runs the Linux checks only. The
-- merge queue, trunk pushes, the nightly run and a dispatch keep the rest.
function M.branchRunsLeaveTheFullMatrixToTheQueue()
    local paths = {"src/nupp/compiler/check/callexpr.nupp", "native/corebridge/tcp.c", "docs/index.md"}
    local branch = classifier().forPullRequest(classifier().classify(paths))
    local full = classifier().classify(paths)
    local kept = {}
    for _, name in ipairs(classifier().pullRequestJobs) do
        kept[name] = true
        test(branch.jobs[name], name .. " should stay")
    end
    for _, name in ipairs(classifier().jobs) do
        if not kept[name] then
            test(not branch.jobs[name], name .. " should be left to the merge queue")
            if full.jobs[name] then
                test.eq(branch.reasons[name], "a pull request runs the Linux checks; the merge queue runs this")
            end
        end
    end
    for _, name in ipairs({"fixpoint", "windows-integration", "gpu-windows", "macos-integration"}) do
        test(full.jobs[name], "a full run keeps " .. name)
        test(not classifier().encode(branch):find('"' .. name .. '":true', 1, true), "required-ci reads " .. name)
    end
    for _, name in ipairs(classifier().nonLinuxJobs) do
        test(not kept[name], name .. " needs a macOS or Windows runner")
    end
    -- `[ci macos]` or a `ci:macos` label asks for the macOS suite anyway.
    local asked = classifier().forPullRequest(classifier().classify(paths), true)
    test(asked.jobs["macos-integration"], "a requested macOS suite stays")
    test(not asked.jobs["windows-integration"], "Windows is still left to the queue")

    local workflow = compilerWorkflow()
    local expression = workflow:match("\n  NUPP_CI_PR_PROFILE: >%-\n(.-)\n  %S")
    test(expression, "the workflow sets NUPP_CI_PR_PROFILE")
    test(expression:find("github.event_name == 'pull_request'", 1, true), "pull requests use it")
    for _, trunkName in ipairs({"'main'", "'core-dev'", "github.event.repository.default_branch"}) do
        test(
            expression:find("github.ref_name != " .. trunkName, 1, true),
            "a trunk push keeps the matrix: " .. trunkName
        )
    end
    for _, event in ipairs({"merge_group", "schedule", "workflow_dispatch"}) do
        test(not expression:find(event, 1, true), event .. " keeps the matrix")
    end
end

function M.theSeedPieceCacheCannotReplaceFixpointVerification()
    local job = assert(compilerWorkflow():match("\n  fixpoint:\n(.-)\n  [^ ]"))
    local restore = assert(job:match("id: seed%-pieces\n(.-)\n      %- name:"))
    local key = assert(restore:match("\n          key: (.-)\n          restore%-keys:"))
    test(key:find("steps.seed.outputs.digest", 1, true))
    test(key:find("steps.fixpoint-inputs.outputs.key || github.sha", 1, true))
    local stage = assert(job:match("id: seed%-stage\n(.-)\n        continue%-on%-error:"))
    test(stage:find("steps.seed-pieces-mode.outputs.mode == 'keep'", 1, true))
    test(stage:find("steps.seed-pieces.outputs.cache-hit != 'true'", 1, true))
    local verify = assert(job:match("Verify the self%-hosting fixpoint\n        if: ([^\n]+)"))
    test.eq(verify, "steps.check-fixpoint-receipt.outputs.hit != 'true'")
end

function M.fastChecksKeyTheCacheByTheSelectedCompiler()
    local job = assert(compilerWorkflow():match("\n  fast%-checks:\n(.-)\n  [^ ]"))
    local restore = assert(job:match("Restore the content%-validated compiler cache(.-)\n      %- name:"))
    local key = assert(restore:match("\n          key: (.-)\n          restore%-keys:"))
    test(key:find("'.nupp/core-cli/current'", 1, true), "a new compiler can refresh stale entries on trunk")
    for _, input in ipairs({"src/**", "tests/tools/test/runner/**", "evals/lib/**", "nupp.lua"}) do
        test(key:find("'" .. input .. "'", 1, true), "fast checks cover " .. input)
    end
    local id = assert(restore:match("id: ([%w%-]+)"))
    local save = assert(job:match("Save the content%-validated compiler cache(.*)"))
    local outputs = "steps." .. id .. ".outputs."
    test.eq(
        save:match("\n        if: ([^\n]+)"),
        outputs .. "cache-hit != 'true' && " .. outputs .. "cache-primary-key != ''",
        "only a successful run can fill an unused cache key"
    )
    test(save:find("key: ${{ " .. outputs .. "cache-primary-key }}", 1, true))
end

function M.windowsChecksReachTrunkAfterAQueueRun()
    local workflow = compilerWorkflow()
    local build = assert(workflow:match("\n  build%-windows%-arm64:\n(.-)\n  [^ ]"))
    local collect = assert(build:match("id: collect%-windows%-check(.-)\n      %- name:"))
    test(collect:find("if: needs.classify.outputs.queue-run != ''", 1, true))
    test(collect:find("QUEUE_RUN: ${{ needs.classify.outputs.queue-run }}", 1, true))
    test(collect:find('gh run download "$QUEUE_RUN"', 1, true))
    test(collect:find('--name "$CHECK_KEY"', 1, true))
    local key = assert(collect:match("CHECK_KEY: &windows%-check%-key (.-)\n        run:"))
    for _, input in ipairs({
        ".nupp/core-cli/current",
        "nupp.lua",
        "src/**",
        "tests/tools/test/runner/**",
        "evals/lib/**"
    }) do
        test(key:find("'" .. input .. "'", 1, true), "Windows checks cover " .. input)
    end
    test(build:find("if: steps.collect-windows-check.outputs.ready == 'true'", 1, true))
    test(build:find("key: *windows-check-key", 1, true))
    local gate = assert(workflow:match("id: windows%-check\n(.-)\n      %- name: Run the native platform"))
    test(gate:find("key: *windows-check-key", 1, true))
    test(gate:find("path: *windows-check-files", 1, true))
    local send = assert(gate:match("run: ./bin/nupp check\n(.-)uses: actions/upload%-artifact@v4"))
    test(send:find("github.event_name == 'merge_group' && steps.windows-check.outcome == 'success'", 1, true))
    test(send:find("steps.windows-check.outputs.cache-hit != 'true'", 1, true))
    test(not send:find("always()", 1, true))
    test(gate:find("name: *windows-check-key", 1, true))
end

function M.linuxQueueCanCheckTheProducerBeforeUnpackingThePrCompiler()
    local action = workflowText(".github/actions/prepare/action.yml")
    local cache = assert(action:find("id: corecli", 1, true))
    local start = assert(action:find("Recover the PR compiler", 1, true))
    local unpack = assert(action:find("Unpack the compiler handoff", 1, true))
    test(cache < start and start < unpack)
    local restore = action:sub(start, assert(action:find("\n    - ", start, true)))
    test(restore:find("github.event_name == 'merge_group'", 1, true))
    test(restore:find("steps.corecli.outputs.cache-hit != 'true'", 1, true))
    test(not restore:find("NUPP_CORE_SECOND_STAGE != '0'", 1, true))
    local ancestor = assert(restore:match("NUPP_QUEUE_ANCESTOR: ([^\n]+)"))
    test(ancestor:find("steps.keys.outputs.mode == 'ancestor'", 1, true))
    test(ancestor:find("steps.corecli.outputs.cache-matched-key != '' && '.nupp/core-cli'", 1, true))
    test(restore:find('"$COMPILER_CACHE_KEY-stage-0"', 1, true))
end

function M.temporaryRefsPassCompilerPiecesToTrunkWithoutSavingPrivateCopies()
    local action = workflowText(".github/actions/prepare/action.yml")
    local store = assert(action:match("\n    %- name: Save reusable compiler pieces\n(.-)\n    %- "))
    test(store:find("steps.keys.outputs.mode == 'full'", 1, true))
    test(store:find("key: pieces-v2-", 1, true))
    local publish = assert(action:match("id: archive%-pieces\n(.-)\n    %- name: Upload the failed"))
    test(publish:find("github.event_name == 'merge_group'", 1, true))
    test(publish:find("uses: actions/upload-artifact@", 1, true))
    test(publish:find("name: ${{ steps.keys.outputs.pieces-artifact }}", 1, true))
end

function M.projectArchivesKeepOnlyTheShardChanges()
    local workflow = compilerWorkflow()
    local restore = assert(workflow:match("id: project%-pieces\n(.-)%- name: Run the compiler suite"))
    local save = assert(workflow:match("id: stage%-project\n(.-)%- name: Stage this leg"))
    local scope = "project-delta-v2-${{ runner.os }}-${{ runner.arch }}-${{ hashFiles('.nupp/core-cli/current') }}-${{ matrix.id }}-"
    test(restore:find("key: " .. scope .. "${{ github.sha }}", 1, true))
    test(restore:find("restore-keys: " .. scope, 1, true))
    test(restore:find("stage-leg-caches.sh --restore-project", 1, true))
    test(save:find("stage-leg-caches.sh --project-only", 1, true))
    test(save:find("github.event.repository.default_branch", 1, true))
    test(save:find("steps.stage-project.outputs.staged == 'true'", 1, true))
    test(save:find("key: ${{ steps.project-pieces.outputs.cache-primary-key }}", 1, true))
    for _, step in ipairs({restore, save}) do
        test(step:find("path: .nupp-cache/project-delta", 1, true))
        test(not step:find("path: ~/.cache/nupp/project-pieces", 1, true))
    end
end

function M.windowsBuildsRestoreNativeLibrariesBeforeCompiling()
    local restore = "uses: ./.github/actions/restore-c-libraries"
    local seed = assert(compilerWorkflow():match("\n  build%-windows%-arm64%-seed:\n(.-)\n  %S"))
    local before = assert(seed:find(restore, 1, true))
    test(before < assert(seed:find("build-windows-arm64-compiler.sh pin", 1, true)))
    test(seed:find("if: *build-windows-seed\n        " .. restore, 1, true))

    local prepare = workflowText(".github/actions/prepare/action.yml")
    local at = assert(prepare:find(restore, 1, true))
    test(at < assert(prepare:find("scripts/core-cli build-from", 1, true)))
    local pattern = "(c%-libraries%-aarch64%-pc%-windows%-gnullvm%-%$%{%{.-%}%})"

    local function key(path)
        local value = assert(workflowText(path):match(pattern))
        return (value:gsub("%s+", ""))
    end

    local expected = key(".github/workflows/c-libraries.yml")
    test(expected:find(".github/actions/windows-arm64-tools/action.yml", 1, true))
    test.eq(key(".github/actions/restore-c-libraries/action.yml"), expected)
end

function M.windowsOnlyReusesPiecesForThePinnedSeedBuild()
    local job = assert(compilerWorkflow():match("\n  build%-windows%-arm64%-seed:\n(.-)\n  %S"))
    local probe = assert(job:match("id: seed%-inventory\n(.-)\n      %- name:"))
    test(probe:find("github.event_name == 'schedule'", 1, true))
    test(probe:find("lookup-only: true", 1, true))
    test(probe:find("hashFiles('scripts/toolchain.pins')", 1, true))
    local stage = assert(job:match("id: stage%-one\n(.-)\n      %- name:"))
    test(stage:find("steps.current.outputs.generation == ''", 1, true))
    test(stage:find("steps.seed-inventory.outputs.cache-hit == 'true'", 1, true))
    local restore = assert(job:match("id: seed%-modules\n(.-)\n      %- name:"))
    test(restore:find("if: *build-windows-seed", 1, true))
    test(restore:find("key: *windows-seed-key", 1, true))
    local build = assert(job:match("id: build%-seed\n(.-)\n      %- name:"))
    test(build:find("if: *build-windows-seed", 1, true))
    test(build:find("NUPP_CACHE_HOME:", 1, true))
    test(build:find("build-windows-arm64-compiler.sh pin", 1, true))
    local save = assert(job:match("id: save%-seed%-modules\n(.-)\n      %- name:"))
    test(save:find("steps.build-seed.outcome == 'success'", 1, true))
    test(save:find("github.ref_name == github.event.repository.default_branch", 1, true))
    test(save:find("steps.seed-modules.outputs.cache-hit != 'true'", 1, true))
    test(save:find("key: *windows-seed-key", 1, true))
end

function M.windowsQueueSeedsTheNextBuildOnTrunk()
    local job = assert(compilerWorkflow():match("\n  build%-windows%-arm64%-seed:\n(.-)\n  %S"))
    local send = assert(job:match("id: send%-seed%-modules\n(.-)\n      %- name:"))
    test(send:find("github.event_name == 'merge_group'", 1, true))
    test(send:find("steps.build-seed.outcome == 'success'", 1, true))
    test(send:find("steps.seed-modules.outputs.cache-hit != 'true'", 1, true))
    test(send:find("name: *windows-seed-key", 1, true))
    test(send:find("path: *windows-seed-path", 1, true))
    local collect = assert(job:match("id: collect%-seed%-modules\n(.-)\n      %- name:"))
    test(collect:find("steps.stage-one-queue.outputs.restored == 'true'", 1, true))
    test(collect:find("github.ref_name == github.event.repository.default_branch", 1, true))
    test(collect:find("QUEUE_RUN: ${{ needs.classify.outputs.queue-run }}", 1, true))
    test(collect:find("SEED_KEY: *windows-seed-key", 1, true))
    test(collect:find("PIECES: *windows-seed-path", 1, true))
    test(collect:find('gh run download "$QUEUE_RUN"', 1, true))
    test(collect:find('--name "$SEED_KEY" --dir "$PIECES"', 1, true))
    local save = assert(job:match("id: save%-seed%-modules\n(.-)\n      %- name:"))
    test(save:find("steps.collect-seed-modules.outputs.ready == 'true'", 1, true))
    test(save:find("hashFiles('.nupp-cache/windows-seed/pieces/*.record') != ''", 1, true))
    test(save:find("path: *windows-seed-path", 1, true))
end

function M.aCoveredPushChecksForACurrentWindowsCompilerBeforeBuildingFromTheSeed()
    local workflow = compilerWorkflow()
    local ancestors = assert(workflow:match("id: trunk%-commits\n(.-)\n        env:"))
    test(ancestors:find("steps.queue-run.outputs.id != ''", 1, true), "a covered push must name its ancestors")
    local seed = assert(workflow:match("\n  build%-windows%-arm64%-seed:\n(.-)\n  %S"))
    local probe = assert(seed:match("id: current\n(.-)\n        shell:"))
    test(probe:find("(github.event_name == 'merge_group' || needs.classify.outputs.queue-run != '')", 1, true))
    test(probe:find("&& needs.classify.outputs.trunk-commits != ''", 1, true))
    test(seed:find("if: &need-windows-seed steps.current.outputs.generation == ''", 1, true))
end

-- A trunk push of a commit the merge queue passed keeps the fast checks and
-- the builds that save the trunk's caches, and nothing the queue already ran.
function M.aQueueCoveredPushKeepsOnlyWhatSavesTheTrunksCaches()
    local paths = {"src/nupp/compiler/check/callexpr.nupp", "native/corebridge/tcp.c", "docs/index.md"}
    local full = classifier().classify(paths)
    local covered = classifier().forQueueCovered(classifier().classify(paths))
    test(covered.jobs["fast-checks"], "the fast checks save the trunk's check cache")
    test(covered.jobs.fixpoint, "the fixpoint saves the queue's receipt for the trunk")
    for _, name in ipairs(classifier().jobs) do
        if not classifier().queueCoveredJobs[name] then
            test(not covered.jobs[name], name .. " was answered by the queue")
            if full.jobs[name] then
                test.eq(covered.reasons[name], "the merge queue's run of this commit passed it")
            end
        end
    end
    test.eq(table.concat(covered.builds, " "), "linux windows")
    local docs = classifier().forQueueCovered(classifier().classify({"docs/index.md"}))
    test.eq(table.concat(docs.builds, " "), "linux")

    local workflow = compilerWorkflow()
    test(
        workflow:find("NUPP_CI_QUEUE_COVERED: ${{ steps.queue-run.outputs.url != '' }}", 1, true),
        "the classifier hears when the queue covered the push"
    )
    test(
        workflow:find("-f event=merge_group -f head_sha=\"$HEAD_SHA\" -f status=success", 1, true),
        "only a successful queue run of the same commit covers it"
    )
    test(workflow:find('bash .github/scripts/queue-specs.sh "$GREEN_BASE" "$PUSH_BEFORE" "$HEAD_SHA"', 1, true))
end

function M.queueCoverageRequiresEverySquashThroughTheSpecTip()
    local file = assert(io.open(".github/workflows/compiler.yml", "rb"))
    local lookup = assert(file:read("*a"):gsub("\r\n", "\n"):match("id: queue%-run\n(.-)\n        env:"))
    file:close()
    test(lookup:find("&& env.NUPP_CI_MACOS_MODE != 'full'", 1, true), "queue smoke cannot stand in for full macOS")
    if workflowShellAvailable() then
        test.eq(os.execute("bash .github/scripts/test-queue-specs.sh"), 0)
    end
end

function M.linuxOnlyDropsEveryNonLinuxJob()
    local selection = classifier().linuxOnly(classifier().classify({"src/nupp/compiler/check/callexpr.nupp"}))
    for _, name in ipairs({"macos-integration", "windows-integration", "gpu-windows"}) do
        test(not selection.jobs[name], name .. " should be dropped")
    end
    for _, name in ipairs({"fast-checks", "linux-integration", "fixpoint", "gpu-linux"}) do
        test(selection.jobs[name], name .. " should stay")
    end
end

-- Graph work must retain the shared-lane and compiler-rebuild obligations.
-- base-passes: the paths that stay keep their jobs.
function M.graphChangesKeepToolchainChecks()
    for _, path in ipairs({
        "src/nupp/compiler/vm/graph.nupp",
        "src/nupp/compiler/vm/graphimage.nupp",
        "src/nupp/compiler/vm/taggedprofile.nupp"
    }) do
        selects(path, {"fast-checks", "fixpoint"})
    end
end

-- The tools moved out of `nupp.compiler` still ship in the compiler's binary and
-- are verified by its suite, so a change to one has to select what a compiler
-- change does, and nothing less.
function M.toolChangeSelectsWhatACompilerChangeDoes()
    local compiler = jobsFor("src/nupp/compiler/check/callexpr.nupp")
    for _, path in ipairs({
        "src/nupp/tools/lsp/init.nupp",
        "src/nupp/tools/doc/theme.css",
        "src/nupp/tools/main.nupp"
    }) do
        local jobs = jobsFor(path)
        for name in pairs(compiler) do
            test(jobs[name], ("%s should select %s"):format(path, name))
        end
    end
end

function M.utilityRootsRetainTheirExistingLibrarySurfaces()
    for _, path in ipairs({
        "src/debug/log.nupp",
        "src/utf8.nupp",
        "src/serde/valuebuilder.nupp",
        "src/nupp/serde/internal/valuebuilder.nupp",
        "src/warn.nupp",
        "src/io/internal/path.nupp",
        "src/io/internal/contracts.nupp"
    }) do
        local surfaces = classifier().surfacesOf(path)
        test(surfaces.library, path .. " is a library")
        test(not surfaces.unclassified, path .. " has an explicit classification")
        if path:match("^src/io/") then
            test(surfaces.native, path .. " retains native provider coverage")
        end
    end
end

function M.finalApiRootsPreserveTheirExistingCorrectnessObligations()
    for _, path in ipairs({
        "src/assert.nupp",
        "src/io/cli.nupp",
        "src/types/init.nupp",
        "src/own.nupp",
        "src/os/host.nupp"
    }) do
        local selection = classifier().classify({path})
        test(selection.surfaces.library, path .. " is a library")
        test(not selection.surfaces.unclassified, path .. " has an explicit classification")
        if path == "src/os/host.nupp" then
            test(
                selection.surfaces.browser and selection.surfaces.native,
                "the folded host module retains both provider obligations"
            )
        end
        if path:match("^src/types/") or path == "src/own.nupp" then
            test(selection.surfaces.compiler, path .. " retains its declaration coverage")
            test(selection.jobs.fixpoint, path .. " requires a compiler fixpoint")
        end
    end
end

function M.aotChangeSelectsAotAndFixpoint()
    selects("src/nupp/compiler/aot/reducers.nupp", {"fast-checks", "linux-integration", "fixpoint"})
end

function M.nativeStorageInputsRemainAnExplicitSimdSurface()
    for _, path in ipairs({
        "src/simd.nupp",
        "src/simd/horizontal.nupp",
        "src/nupp/array.nupp",
        "src/nupp/mem/span.nupp",
        "src/nupp/soa.nupp",
        "src/nupp/runtime/storage.nupp",
        "src/bytes/_representation.nupp",
        "src/nupp/runtime/provider/nativestorage.nupp",
    }) do
        test(classifier().surfacesOf(path).simd, path .. " should be on the SIMD surface")
    end
end

function M.simdSurfaceHasNoChangeTriggeredGitHubJob()
    for _, name in ipairs(classifier().jobs) do
        test(name ~= "simd-conformance", "the SIMD fleet must stay out of change-triggered CI")
    end
end

function M.unrelatedSourcesStayOutsideTheSimdSurface()
    for _, path in ipairs({
        "src/nupp/derive.nupp",
        "src/nupp/text.nupp",
        "src/nupp/runtime/tasks.nupp",
        "src/nupp/compiler/check/callexpr.nupp",
        "native/sqlite/CMakeLists.txt",
        "tests/compiler/syntax/parsertest.lua",
        "bench/utf8simd/results/run.json",
        "bench/base64simd/compare.lua",
        "bench/simd-json/benchmark.lua",
        "bench/fused-json/README.md"
    }) do
        test(not classifier().surfacesOf(path).simd, path .. " should not be on the SIMD surface")
    end
end

function M.runtimeChangeSelectsBrowserAndNativeCoverage()
    selects("src/nupp/runtime/tasks.nupp", {"fast-checks", "linux-integration", "fixpoint"})
end

function M.thePageHostSelectsTheInProcessSuites()
    selects("runtime/wasm/app-runtime.mjs", {"fast-checks", "linux-integration"})
end

function M.pageDeploymentGuardSelectsTheSiteJob()
    selects("tests/tools/packaging/pages-current.test.mjs", {"docs-site"})
    doesNotSelect("tests/tools/packaging/pages-current.test.mjs", {"fast-checks", "linux-integration"})
end

function M.gpuChangeSelectsBothAdapters()
    selects("src/nupp/gpu/kernel.nupp", {"gpu-linux", "gpu-windows", "fast-checks", "linux-integration"})
    selects("src/io/gpu/kernel.nupp", {"gpu-linux", "gpu-windows", "fast-checks", "linux-integration"})
    selects("src/nupp/compiler/gpu/wgsl.nupp", {"gpu-linux", "gpu-windows", "fast-checks", "linux-integration"})
    selects("tests/stdlib/io/gpu/gpumapcases.lua", {"gpu-linux", "gpu-windows", "fast-checks", "linux-integration"})
    selects("src/nupp/runtime/provider/nativegpu.nupp", {
        "gpu-linux",
        "gpu-windows",
        "fast-checks",
        "linux-integration"
    })
    selects("bench/wgpu-spike/typed/counted.nupp", {"gpu-linux", "gpu-windows", "fast-checks", "linux-integration"})
end

function M.prebuiltGpuProviderSelectsBothAdapters()
    for _, path in ipairs({
        "scripts/wgpu-native",
        "scripts/wgpu-native.mjs",
        "scripts/wgpu-native.pins.json",
        "src/nupp/runtime/provider/wgpu.nupp",
        "src/nupp/runtime/provider/wgpumemory.nupp",
        "src/nupp/runtime/provider/wgpurender.nupp",
        "src/nupp/runtime/provider/gpudevice.nupp",
        "src/nupp/runtime/provider/gpucosts.nupp",
        "tests/stdlib/io/gpu/gpudevicetest.lua",
        "tests/tools/toolchain/wgpunativepintest.mjs",
        "tests/fixtures/wgpu/abi.c",
        "tests/fixtures/naga-panic.spv",
        ".github/scripts/wgpu-conformance.lua",
        ".github/scripts/test-gpu-conformance.sh",
        ".github/scripts/test-gpu-conformance-windows.sh",
        ".github/scripts/test-wgpu-conformance.mjs"
    }) do
        selects(path, {"gpu-linux", "gpu-windows", "fast-checks", "linux-integration"})
        doesNotSelect(path, {"docs-site", "macos-integration", "windows-integration"})
    end
end

function M.nativeChangeSelectsEveryPlatform()
    selects("native/yaml/CMakeLists.txt", {
        "fast-checks",
        "linux-integration",
        "macos-integration",
        "windows-integration",
        "gpu-linux",
        "gpu-windows",
        "fixpoint",
    })
end

function M.theNativeCoreSelectsWhatNativeCodeDoes()
    for _, path in ipairs({
        "src/nupp/runtime/core/frames.nupp",
        "src/nupp/core/guestbuild.nupp",
        "native/corebridge/main.c"
    }) do
        selects(path, {
            "fast-checks",
            "linux-integration",
            "macos-integration",
            "windows-integration",
            "gpu-linux",
            "gpu-windows",
            "fixpoint",
        })
    end
    selects("tests/core/guests/run.lua", {
        "fast-checks",
        "linux-integration",
        "macos-integration",
        "windows-integration"
    })
end

-- The core's guest and unit regression step (acceptance.nupp --ci) follows
-- what the core runs and how its programs are lowered, and nothing else.
function M.theCoreSurfaceNamesWhatTheCoreRegressionStepRuns()
    for _, path in ipairs({
        "src/nupp/runtime/core/frames.nupp",
        "src/nupp/core/guestbuild.nupp",
        "src/nupp/compiler/vm/programgraph.nupp",
        "src/nupp/compiler/s0/select.nupp",
        "tests/core/guests/inventory.json",
        "tests/core/units/run.lua"
    }) do
        local selection = classifier().classify({path})
        test(selection.surfaces.core, path .. " should reach the core surface")
        test(selection.jobs["macos-integration"], path .. " should select macos-integration")
    end
    for _, path in ipairs({
        "src/nupp/compiler/check/callexpr.nupp",
        "src/nupp/runtime/scheduler.nupp",
        "tests/tools/lsp/lsptest.lua"
    }) do
        test(not classifier().classify({path}).surfaces.core, path .. " should not reach the core surface")
    end
end

-- The macOS legs carry the core regression step only when the core surface
-- is selected or the run is a full one, for the triple of the runner they are
-- on; no other platform carries it yet.
function M.theCoreLegsRunOnlyOnMacosWhenTheCoreIsSelected()
    local composer = dofile(".github/scripts/compose-integration-matrix.lua")

    local function coreLegs(platform, full, core)
        local legs = {}
        for _, entry in ipairs(composer.compose(platform, full, core)) do
            if entry.kind == "core" then
                legs[#legs + 1] = entry
            end
        end

        return legs
    end

    for _, platform in ipairs(composer.platforms) do
        if platform.key == "macos" then
            test.eq(#coreLegs(platform, false, false), 0)
            local legs = coreLegs(platform, false, true)
            test(#legs > 0, "a core change should add the core legs")
            test.eq(#coreLegs(platform, true, false), #legs)
            local groups = {["--group catalog"] = {}, ["--group compiler"] = {}}
            for _, leg in ipairs(legs) do
                local group = assert(groups[leg.select], "unexpected core group: " .. leg.select)
                group[#group + 1] = leg
                test.eq(leg.shard, #group)
                test.eq(leg.target, "aarch64-apple-darwin")
            end
            test.eq(#groups["--group catalog"], 8)
            test.eq(#groups["--group compiler"], 4)
            for select, group in pairs(groups) do
                for _, leg in ipairs(group) do
                    test.eq(leg.shards, #group)
                    if select == "--group compiler" then
                        test.eq(leg.jobs, 1)
                    end
                end
            end
        else
            test.eq(#coreLegs(platform, true, true), 0)
        end
    end
end

function M.workerChannelDeliveryRunsInDedicatedLegsOnEveryPlatform()
    local composer = dofile(".github/scripts/compose-integration-matrix.lua")
    for _, platform in ipairs(composer.platforms) do
        local expected = platform.key == "macos" and 1 or 2
        local count = 0
        for _, entry in ipairs(composer.compose(platform, true, true)) do
            if entry.select == "--group=awaits-core" then
                test.eq(entry.kind, "lane")
                test.eq(entry.jobs, 1)
                count = count + 1
                test.eq(entry.shard, count)
                test.eq(entry.shards, expected)
            end
        end
        test.eq(count, expected)
    end
end

function M.testStrengthWaitsForAnExplicitEmptyCaseList()
    local workflow = compilerWorkflow()
    local author = assert(workflow:match("\n  author%-checks:(.-)\n  test%-strength:"))
    local strength = assert(workflow:match("\n  test%-strength:(.-)\n  build%-linux:"))
    test(author:find('--list-cases "$RUNNER_TEMP/cases.txt"', 1, true))
    test(author:find('[[ -f "$RUNNER_TEMP/cases.txt" && ! -s "$RUNNER_TEMP/cases.txt" ]]', 1, true))
    test(author:find('echo "empty=true" >> "$GITHUB_OUTPUT"', 1, true))
    test(author:find('empty: ${{ steps.author.outputs.empty }}', 1, true))
    test(strength:find("needs: author-checks", 1, true))
    test(strength:find("needs.author-checks.outputs.empty != 'true'", 1, true))
    test(strength:find('sh "$RUNNER_TEMP/test-strength" "$RUNNER_TEMP/cases.txt"', 1, true))
end

function M.linuxX64KeepsTheBackendUnlessOnlyUnrelatedSuitesChanged()
    local ci = classifier()
    local path = "tests/tools/lsp/sharedstatetest.lua"
    local names = "cichangeclassifiertest sharedstatetest testcachetest"
    local selection = ci.classify({path}, names)
    test(selection.jobs["linux-integration"])
    test(not selection.jobs["linux-x64"])
    test(ci.classify({path}).jobs["linux-x64"])
    test(ci.classify({path}, "").jobs["linux-x64"])
    test(ci.classify({path, "src/nupp/core/guestbuild.nupp"}, names).jobs["linux-x64"])
    test(ci.classify({}).jobs["linux-x64"])

    -- A dependent suite reaches the backend even if it was not edited directly.
    local workflow = compilerWorkflow()
    local job = assert(workflow:match("\n  owned%-backend%-linux%-x64:(.-)\n  differential:"))

    local function keeps(name)
        local reached = ci.classify({path}, names .. " " .. name)
        test(ci.forPullRequest(reached).jobs["linux-x64"], name)
        test(not ci.forQueueCovered(reached).jobs["linux-x64"])
    end

    keeps(assert(job:match("./bin/nupp test (%w+test) ")))
    for name in job:gmatch("%-%-case=([%w_]+test)/") do
        keeps(name)
    end
    for _, id in ipairs({"build%-linux%-x64", "owned%-backend%-linux%-x64"}) do
        local body = assert(workflow:match("\n  " .. id .. ":(.-)\n  %S"))
        test(body:find("if: needs.classify.outputs.linux-x64 == 'true'", 1, true))
    end
    test(workflow:find("NUPP_CI_SUITES: ${{ steps.changed-suites.outputs.suites }}", 1, true))
end

function M.linuxX64HotLoopsStillExecuteWithRestoredGuestPieces()
    local workflow = compilerWorkflow()
    local job = assert(workflow:match("\n  owned%-backend%-linux%-x64:(.-)\n  differential:"))
    local build = assert(workflow:match("\n  build%-linux:(.-)\n  build%-macos:"))
    local check = assert(job:match("name: Run x86%-64 checked hot loops(.-)\n      %- name:"))
    test(check:find("if: matrix.check == 'hot-loops'\n", 1, true))
    test(check:find("--fresh --case=petieruptest/hotLoopsTierUpAndAgreeWithTheInterpreter", 1, true))
    test(job:find("hashFiles('.nupp/core-cli/current', 'tests/compiler/pe/tierup/**')", 1, true))
    test(job:find("steps.guest-pieces.outputs.cache-hit != 'true'", 1, true))
    test(build:find('gh run download "$QUEUE_RUN" --repo "$GITHUB_REPOSITORY" --name linux-x64-hot-pieces', 1, true))
    test(build:find("steps.hot-pieces.outputs.key", 1, true))
end

function M.linuxX64BackendCasesHaveSeparateRunners()
    local job = assert(compilerWorkflow():match("\n  owned%-backend%-linux%-x64:(.-)\n  differential:"))
    local matrix = assert(job:match("check: %[(.-)%]"))
    local expected = {
        guest = "pepublishtest/anX64GuestRunsACheckedProgram",
        recovery = "petieruptest/aCheckedFunctionCanResumeInTheInterpreter",
        publication = "pepublishtest/anX64TierUpRequestPublishesItsCode",
        ["hot-loops"] = "petieruptest/hotLoopsTierUpAndAgreeWithTheInterpreter"
    }
    for name, case in pairs(expected) do
        test((", " .. matrix .. ", "):find(", " .. name .. ", ", 1, true))
        local invocation = "if: matrix.check == '"
            .. name
            .. "'\n        run: ./bin/nupp test --jobs=1 --fresh --case="
            .. case
        test(job:find(invocation, 1, true), name)
        local _, count = job:gsub("%-%-case=" .. case, "")
        test.eq(count, 1)
    end
end

function M.xmlSuitesShareOneWorkerAcrossTheFullLinuxAndWindowsLanes()
    local composer = dofile(".github/scripts/compose-integration-matrix.lua")
    for _, platform in ipairs(composer.platforms) do
        if platform.key ~= "macos" then
            local shared, xml = {}, {}
            for _, leg in ipairs(composer.compose(platform, true, true)) do
                if leg.select:match("^%-%-lane=shared ") then
                    shared[#shared + 1] = assert(leg.select:match("%-%-exclude=(%S+)"))
                elseif leg.id == platform.key .. "-xml-1" then
                    test.eq(leg.jobs, 1)
                    test.eq(leg.shards, 1)
                    for name in leg.select:gmatch("%S+") do
                        test(name:match("^xml%w+test$") and not xml[name])
                        xml[name] = true
                    end
                end
            end
            test(xml.xmlreadertest and xml.xmlwritertest and not xml.xmlconformancetest)
            test(#shared > 0)
            for _, omitted in ipairs(shared) do
                for name in pairs(xml) do
                    test(("," .. omitted .. ","):find("," .. name .. ",", 1, true))
                end
            end
        end
    end
end

function M.balancedShellCasesExcludeTheSameSuitesFromTheShellLane()
    local composer = dofile(".github/scripts/compose-integration-matrix.lua")
    local expected = {
        linux = {shards = 6, cases = {"lsptest"}},
        windows = {shards = 7, cases = {"lsptest", "parallelchecktest", "hotreloadtest", "builtinpackagetest"}},
    }
    for _, platform in ipairs(composer.platforms) do
        local plan = expected[platform.key]
        if plan then
            local caseJobs = 0
            for _, entry in ipairs(composer.compose(platform, true, true)) do
                test(entry.kind ~= "check", "the Windows checker runs with the native gates")
                local cases = entry.select:match("^%-%-case%-shards=(.+)$")
                if cases then
                    local names = "," .. cases .. ","
                    if names:find(",lsptest,", 1, true) then
                        caseJobs = caseJobs + 1
                        test.eq(entry.jobs, 1)
                        for _, name in ipairs(plan.cases) do
                            test(names:find("," .. name .. ",", 1, true), platform.key .. " should shard " .. name)
                        end
                    end
                elseif entry.select:match("^%-%-lane=shell ") then
                    local excluded = "," .. (entry.select:match("%-%-exclude=([^ ]+)") or "") .. ","
                    for _, name in ipairs(plan.cases) do
                        test(excluded:find("," .. name .. ",", 1, true), platform.key .. " should exclude " .. name)
                    end
                end
            end
            test.eq(caseJobs, plan.shards)
        end
    end
end

function M.packagingChangeSelectsEveryPlatform()
    selects("templates/library/nupp.lua", {"linux-integration", "macos-integration", "windows-integration"})
end

function M.testHarnessChangeSelectsEveryPlatform()
    selects("tests/tools/lsp/lsptest.lua", {
        "fast-checks",
        "linux-integration",
        "macos-integration",
        "windows-integration"
    })
end

-- `scripts/toolchain` decides what every job is built with, and general CI
-- orchestration decides what every job is. The four self-contained SIMD
-- workflow inputs above are the deliberate exception.
function M.toolchainAndWorkflowChangesSelectEverything()
    for _, path in ipairs({
        "scripts/toolchain",
        "scripts/toolchain.pins",
        ".github/workflows/compiler.yml",
        "nupp.lua"
    }) do
        selects(path, broadJobs())
    end
end

-- The rule that makes conservatism the default rather than an aspiration: a
-- path nobody has classified is a path whose blast radius nobody knows.
function M.anUnclassifiedPathSelectsEverything()
    local selection = classifier().classify({"some/place/nobody/described.txt"})
    test(selection.surfaces.unclassified, "an unknown path should be reported as unclassified")
    selects("some/place/nobody/described.txt", broadJobs())
end

-- A tag, a schedule and a manual dispatch select the broad jobs.
function M.anEmptyChangeSelectsEverything()
    local jobs = classifier().classify({}).jobs
    for _, name in ipairs(broadJobs()) do
        test(jobs[name], ("an empty change should select %s"):format(name))
    end
    test(not jobs.proofs, "an empty change should skip C proofs")
end

-- A harness proves the C it includes; it does not rebuild the compiler or
-- reach the GPU adapters the way the rest of native/ does.
function M.proofHarnessesSelectWhatTheCoreTestsDo()
    for _, path in ipairs({"native/proofs/ringbufferproof.c", "native/proofs/proofs.nupp"}) do
        selects(path, {"fast-checks", "linux-integration", "macos-integration", "windows-integration"})
        doesNotSelect(path, {"fixpoint", "gpu-linux", "gpu-windows"})
    end
end

function M.proofsRequireCoveredCChanges()
    for _, path in ipairs({
        "native/corebridge/process.c",
        "native/markdown/CMakeLists.txt",
        "native/proofs/proofs.nupp",
        ".github/workflows/compiler.yml",
        "some/unclassified/file",
        "AGENTS.md"
    }) do
        doesNotSelect(path, {"proofs"})
    end
    test(jobsFor("AGENTS.md", "native/proofs/replyheadersproof.c").proofs)
end

function M.eachProofRunsForItsOwnCInputs()
    local classify = classifier().classify

    local function picked(...)
        return table.concat(classify({...}).proofs, " ")
    end

    local single = {
        ["native/corebridge/main.c"] = "bundle-header",
        ["native/proofs/bundleheaderproof.c"] = "bundle-header",
        ["native/corebridge/uv.c"] = "file-io-tickets",
        ["native/corebridge/filetickets.h"] = "file-io-tickets",
        ["native/proofs/fileticketproof.c"] = "file-io-tickets",
        ["native/httpcurl/replyheaders.h"] = "http-response-headers",
        ["native/proofs/replyheadersproof.c"] = "http-response-headers",
        ["native/markdown/markdown.c"] = "markdown-allocator",
        ["native/markdown/allocationbudget.h"] = "markdown-allocator",
        ["native/proofs/markdownallocatorproof.c"] = "markdown-allocator",
        ["native/httpcurl/ringbuffer.h"] = "ring-buffer",
        ["native/proofs/ringbufferproof.c"] = "ring-buffer",
        ["native/corebridge/tcp.c"] = "tcp-lifecycle",
        ["native/corebridge/tcp.h"] = "tcp-lifecycle",
        ["native/corebridge/streamio.c"] = "tcp-lifecycle",
        ["native/corebridge/streamio.h"] = "tcp-lifecycle",
        ["native/corebridge/netbridge.h"] = "bundle-header",
        ["native/proofs/tcplifecycleproof.c"] = "tcp-lifecycle",
        ["native/proofs/tcpmodel/uv.h"] = "tcp-lifecycle"
    }
    for path, proof in pairs(single) do
        test.eq(picked(path), proof)
        selects(path, {"proofs"})
    end

    test.eq(picked("native/httpcurl/transport.c"), "http-response-headers ring-buffer")
    test.eq(picked("native/corebridge/reactor.h"), "bundle-header file-io-tickets")
    test.eq(picked("native/corebridge/reactor.h", "native/corebridge/uv.c"), "bundle-header file-io-tickets")
    test.eq(picked("native/markdown/markdown.c", "native/corebridge/tcp.c"), "markdown-allocator tcp-lifecycle")
    test.eq(
        picked("native/proofs/proofintrinsics.h"),
        "bundle-header file-io-tickets http-response-headers markdown-allocator ring-buffer tcp-lifecycle"
    )
    test.eq(picked("native/corebridge/process.c", "native/proofs/proofs.nupp"), "")
end

function M.designSpecsAreOutsideThePublishedSite()
    local spec = "specs/todo/tooling/nupp-workspaces/design.md"
    local picked = classifier().classify({spec})
    test(picked.surfaces.specs)
    test(next(picked.jobs) == nil, "design prose needs only the classification gate")
    test(jobsFor(spec, "docs/learn/projects/build.md")["docs-site"])
    test(jobsFor(spec, "src/nupp/compiler/check/callexpr.nupp").fixpoint)
    test(classifier().surfacesOf("specs/tool.sh").unclassified)
end

function M.avoozlMetadataDoesNotBuildTheCompiler()
    local metadata = ".github/avoozl-toolkit.json"
    local selection = classifier().classify({metadata})
    test(selection.surfaces.automation)
    test(next(selection.jobs) == nil, "task coordination does not select compiler jobs")
    test(jobsFor(metadata, ".github/workflows/compiler.yml").fixpoint)
end

function M.extensionManifestUsesItsNodeCheckWithoutCompilerJobs()
    local ci = classifier()
    local policy = dofile("scripts/test-selection.lua")
    local manifest = "editors/vscode/package.json"
    local checker = "editors/vscode/scripts/check-extension.js"
    local step = assert(compilerWorkflow():match("name: Check the VS Code manifest\n(.-)\n      %- name:"))
    test(step:find('contains(steps.classify.outputs.selection, \'"vscode-manifest"\')', 1, true))
    test(step:find("run: node " .. checker, 1, true))
    for _, path in ipairs({manifest, checker}) do
        local selection = ci.classify({path})
        test(selection.surfaces["vscode-manifest"] and next(selection.jobs) == nil)
        local localCheck = policy.select({path})
        test(localCheck.extension and not localCheck.validator and not localCheck.all)
        for _, other in ipairs({
            "editors/vscode/extension.js",
            checker .. ".bak",
            "editors/vscode/package-lock.json"
        }) do
            local together = ci.classify({path, other})
            test(together.surfaces["vscode-manifest"] and together.surfaces.editors)
            test(together.jobs["linux-integration"] and together.jobs["linux-x64"])
        end
    end
    local mixed = policy.select({manifest, checker, "scripts/validate-local", "src/nupp/core/guestbuild.nupp"})
    test(mixed.extension and mixed.validator and mixed.all and mixed.fixpoint)
end

function M.localValidationChecksTheDriverWithoutBuildingTheCompiler()
    local policy = dofile("scripts/test-selection.lua")
    for _, path in ipairs({"scripts/validate-local", ".github/scripts/test-validate-local.mjs"}) do
        local selection = classifier().classify({path})
        test(selection.surfaces["local-validation"])
        test(next(selection.jobs) == nil)
        local focused = policy.select({path})
        test(focused.validator and not focused.all and not focused.fixpoint)
        for _, other in ipairs({
            "scripts/local-bootstrap-fixpoint",
            "scripts/validate-local-backup",
            ".github/scripts/test-validate-local.sh",
            ".github/workflows/compiler.yml",
            "src/nupp/compiler/check/callexpr.nupp",
        }) do
            local together = policy.select({path, other})
            test(together.validator and together.all and together.fixpoint, other)
            local jobs = jobsFor(path, other)
            test(jobs.fixpoint and jobs["linux-integration"] and jobs["windows-integration"], other)
        end
    end
end

function M.theScheduledCacheVerifierDoesNotBuildTheCompiler()
    local workflow = ".github/workflows/compile-cache-verify.yml"
    local selection = classifier().classify({workflow})
    test(selection.surfaces.scheduled)
    test(next(selection.jobs) == nil, "a scheduled job's own workflow selects no compiler job")
    test(jobsFor(workflow, ".github/workflows/compiler.yml").fixpoint)
end

function M.workLoopStatusWorkflowsDoNotBuildTheCompiler()
    for _, path in ipairs({
        ".github/workflows/minimal.yml",
        ".github/workflows/lens-gate.yml",
        ".github/workflows/spec-status.yml",
        ".github/scripts/test-lens-gate.lua",
    }) do
        local selection = classifier().classify({path})
        test(selection.surfaces.automation)
        test(next(selection.jobs) == nil, path .. " selects no compiler job")
    end
end

function M.theLensGateHasExactlyTheMergeGroupTrigger()
    local validator = dofile(".github/scripts/test-lens-gate.lua")
    local file = assert(io.open(".github/workflows/lens-gate.yml", "rb"))
    local text = file:read("*a")
    file:close()
    test(validator.mergeGroupOnly(text))
    test(not validator.mergeGroupOnly("name: x\non:\n  merge_group:\n  pull_request:\njobs:\n"))
    for _, key in ipairs({"on", '"on"', "'on'", "true"}) do
        test(not validator.mergeGroupOnly("on:\n  merge_group:\njobs:\n" .. key .. ": push\n"))
    end
end

function M.documentationOnlyChangesProvisionNoPlatform()
    for _, path in ipairs({"docs/reference/language.md", "README.md", "docs/learn/projects/build.md"}) do
        selects(path, {"docs-site"})
        doesNotSelect(path, {
            "fast-checks",
            "linux-integration",
            "macos-integration",
            "windows-integration",
            "gpu-linux",
            "gpu-windows",
            "fixpoint",
        })
    end
end

-- Several paths at once is the ordinary case, and the union is what makes the
-- selection conservative rather than the last rule to match.
function M.aMixedChangeTakesTheUnionOfItsPaths()
    local jobs = jobsFor("docs/reference/language.md", "src/nupp/gpu/kernel.nupp")
    test(jobs["docs-site"], "the documentation obligation should survive")
    test(jobs["gpu-linux"], "the GPU obligation should survive")
end

function M.eachBroadJobRecordsWhyItWasSelected()
    local selection = classifier().classify({})
    for _, name in ipairs(broadJobs()) do
        test(selection.reasons[name], ("%s should record why it was selected"):format(name))
    end
end

-- The check that keeps the classifier, the workflow, the coverage map and the
-- test groups describing one CI rather than four. Called in process rather than
-- run as a subprocess, so this suite stays in the lane the fast gate runs and a
-- classification mistake is reported before any platform is provisioned.
function M.theCoverageMapAgreesWithTheWorkflow()
    local validator = dofile(".github/scripts/validate-ci-coverage.lua")
    local problems, jobs = validator.problems()
    test.eq(table.concat(problems, "; "), "")
    test(jobs > 0, "the workflow should define at least one job")
end

function M.theLocalValidatorCanRunItsOwnChecksBehindAnotherQueueEntry()
    local ci = classifier()
    local driver = "scripts/validate-local"
    local fixture = ".github/scripts/test-validate-local.mjs"
    test(ci.queueEntryOnly({driver, fixture}))
    test(ci.queueEntryOnly({fixture}))
    test(ci.queueEntryOnly({"specs/todo/ci.md"}))
    test(not ci.queueEntryOnly({}))
    for _, other in ipairs({
        "scripts/validate-local-backup",
        "scripts/local-bootstrap-fixpoint",
        ".github/workflows/compiler.yml",
        "src/nupp/compiler/check.nupp",
        "docs/index.md",
    }) do
        test(not ci.queueEntryOnly({driver, other}), other)
    end
    local workflow = compilerWorkflow()
    local _, uses = workflow:gsub('%.queueEntryFile%("own%-paths%.txt"%)', "")
    test.eq(uses, 2, "merge group and push agree on entry coverage")
end

function M.onlyDocumentationAndSpecsAreDocsOnly()
    local classifier = dofile(".github/scripts/classify-changes.lua")
    test.eq(classifier.docsOnly({"specs/todo/testing/ci-reliability-and-speed.md", "docs/guide.md"}), true)
    test.eq(
        classifier.docsOnly({
            "specs/todo/testing/ci-reliability-and-speed.md",
            "src/nupp/compiler/check.nupp"
        }),
        false
    )
    test.eq(classifier.docsOnly({"README.md", "tests/tools/test/runnertest.lua"}), false)
    test.eq(classifier.docsOnly({}), false)
    -- A page a suite outside the docs group reads is not documentation alone.
    test.eq(classifier.docsOnly({"docs/learn/projects/builtins.md"}), false)
    local docs = classifier.classify({"specs/todo/testing/ci-reliability-and-speed.md"})
    test.eq(docs.jobs["linux-integration"], nil)
    test.eq(docs.jobs["windows-integration"], nil)
    test.eq(docs.jobs.fixpoint, nil)
end

-- Documentation and specs reach no compiler, native, GPU or delivery job, in
-- the full selection and in each profile that narrows it. A page the docs site
-- builds needs only the Linux compiler build, and a spec nothing at all.
function M.documentationAndSpecsProvisionNoCompilerNativeGpuOrDeliveryJob()
    local ci = classifier()
    local changes = {
        {"docs/learn/language/types.md"},
        {"README.md", "AGENTS.md"},
        {"specs/todo/testing/ci-reliability-and-speed.md"},
        {"docs/evidence/ci-five-times/README.md", "specs/todo/testing/ci-reliability-and-speed.md"},
    }
    for _, paths in ipairs(changes) do
        local name = table.concat(paths, " ")
        test(ci.docsOnly(paths), name .. " should be documentation alone")
        local profiles = {
            ["the full selection"] = ci.classify(paths),
            ["a pull request"] = ci.forPullRequest(ci.classify(paths), false),
            ["a queue-covered push"] = ci.forQueueCovered(ci.classify(paths)),
        }
        for profile, selection in pairs(profiles) do
            for job in pairs(selection.jobs) do
                test(job == "docs-site", ("%s selects %s under %s"):format(name, job, profile))
            end
        end
        local covered = profiles["a queue-covered push"]
        test.eq(table.concat(covered.builds, " "), ci.classify(paths).jobs["docs-site"] and "linux" or "")
    end
end

-- One representative of each kind of change the plan names, with the jobs it
-- has to select and the ones it has no way to reach.
function M.eachKindOfChangeSelectsExactlyWhatCanObserveIt()
    local suites = {"fast-checks", "linux-integration"}
    local kinds = {
        compiler = {"src/nupp/compiler/check/callexpr.nupp", {"fixpoint", "gpu-linux", "gpu-windows"}, {"docs-site"}},
        runtime = {"src/nupp/runtime/scheduler.nupp", {"fixpoint", "gpu-linux", "gpu-windows"}, {"docs-site"}},
        browser = {
            "runtime/wasm/loader.mjs",
            {"fixpoint", "windows-integration", "gpu-linux", "gpu-windows"},
            {"docs-site"}
        },
        gpu = {"src/nupp/gpu/kernel.nupp", {"gpu-linux", "gpu-windows"}, {"docs-site"}},
        packaging = {"templates/app/main.nupp", {}, {"fixpoint", "gpu-linux", "gpu-windows"}},
        toolchain = {
            "scripts/toolchain.pins",
            {"fixpoint", "windows-integration", "macos-integration", "gpu-linux", "gpu-windows"},
            {}
        },
        harness = {"tests/tools/test/runnertest.lua", {}, {"fixpoint", "gpu-linux", "gpu-windows", "docs-site"}},
        workflow = {
            ".github/workflows/compiler.yml",
            {"fixpoint", "macos-integration", "gpu-linux", "gpu-windows"},
            {}
        },
    }
    for kind, entry in pairs(kinds) do
        local path, also, never = entry[1], entry[2], entry[3]
        local jobs = jobsFor(path)
        for _, name in ipairs(suites) do
            test(jobs[name], ("%s change %s should select %s"):format(kind, path, name))
        end
        for _, name in ipairs(also) do
            test(jobs[name], ("%s change %s should select %s"):format(kind, path, name))
        end
        for _, name in ipairs(never) do
            test(not jobs[name], ("%s change %s should not select %s"):format(kind, path, name))
        end
    end
end

-- Each classifier boundary names the platform and fixpoint jobs it requires,
-- and the validator refuses a boundary that has none.
function M.theValidatorRefusesABoundaryWithoutTheJobsItNeeds()
    local validator = dofile(".github/scripts/validate-ci-coverage.lua")
    local ci = classifier()
    local claimed = {["windows-integration"] = "integration-windows-arm64", fixpoint = "fixpoint"}
    local path = "src/nupp/compiler/check/callexpr.nupp"
    test.eq(
        #validator.boundaryProblems(
            {compiler = {path = path, requires = {"windows-integration", "fixpoint"}}},
            ci,
            claimed
        ),
        0
    )
    local none = validator.boundaryProblems({compiler = {path = path, requires = {}}}, ci, claimed)
    test.eq(#none, 1)
    test(none[1]:find("requires no platform or fixpoint job", 1, true), none[1])
    local unselected = validator.boundaryProblems(
        {docs = {path = "docs/index.md", requires = {"fixpoint"}}},
        ci,
        claimed
    )
    test.eq(#unselected, 1)
    test(unselected[1]:find("does not select", 1, true), unselected[1])
    local unclaimed = validator.boundaryProblems({compiler = {path = path, requires = {"fixpoint"}}}, ci, {})
    test.eq(#unclaimed, 1)
    test(unclaimed[1]:find("no job in ci-coverage.json provides", 1, true), unclaimed[1])
    -- Every boundary the map names, and the five the plan lists, are present.
    local file = assert(io.open(".github/ci-coverage.json", "rb"))
    local text = file:read("*a")
    file:close()
    for _, name in ipairs({"compiler sources", "runtime", "native C", "toolchain", "release packaging"}) do
        test(text:find('"' .. name .. '": {', 1, true), name .. " should be a boundary in ci-coverage.json")
    end
end

-- A group naming a suite that has been renamed fails at the point the group is
-- finally used, on whichever platform reaches it first, which is as late as a
-- rename can be found. Ask here instead. Globs are left alone: they track new
-- suites by construction, and the runner refuses a glob matching nothing.
function M.everyNamedGroupMemberNamesASuiteThatExists()
    local groups = dofile("tests/groups.lua")
    local suites = {}
    for _, path in ipairs(require("nupp.compiler.fs").listFiles("tests")) do
        local name, extension = path:match("/([^/]+test)%.([^.]+)$")
        if name and (extension == "lua" or extension == "nupp") then
            suites[name] = true
        end
    end
    local names = {}
    for name in pairs(groups) do
        names[#names + 1] = name
    end
    table.sort(names)
    test(#names > 0, "tests/groups.lua defines no groups")
    for _, name in ipairs(names) do
        for _, member in ipairs(groups[name]) do
            if not member:find("*", 1, true) then
                member = member:gsub("^!", "")
                test(suites[member] == true, ("group %s names %s, which is not a suite"):format(name, member))
            end
        end
    end
end

-- Every group the coverage map says a step runs or excludes has to be a group
-- that exists, which is the other half of the same drift.
function M.everyGroupTheWorkflowNamesIsDefined()
    local validator = dofile(".github/scripts/validate-ci-coverage.lua")
    local problems = validator.problems()
    for _, problem in ipairs(problems) do
        test(not problem:find("group", 1, true), problem)
    end
end

-- Gating a suite narrows coverage, so the argument that it is safe has to be
-- checkable. `benchrunnertest` runs only when a change reaches the `measurement`
-- surface. Every input that affects the benchmark runner reaches this surface
-- and it selects only the benchmark process packages.
function M.everyBenchmarkRunnerInputReachesTheMeasurementSurface()
    local surfacesOf = classifier().surfacesOf
    for _, path in ipairs({
        "bench/presize.bench.nupp",
        "bench/compression/throughput.nupp",
        "bench/compression/providerdecode.lua",
        "bench/compression/README.md",
        "src/debug/bench.nupp",
        "src/nupp/bench/internal/statistics.nupp",
        "src/nupp/tools/benchrunner.nupp",
        "src/nupp/tools/cli/bench.nupp",
        "tests/tools/bench/benchrunnertest.lua",
        "tests/tools/bench/process/replication/benchrunnertest.lua",
        "tests/helpers/benchprocess.lua",
        "tests/fixtures/bench_fixed_records.nupp",
    }) do
        local surfaces = surfacesOf(path)
        test(
            surfaces.measurement,
            ("%s can change what the benchmark runner answers, so it must select measurement"):format(path)
        )
        test(not surfaces["tier-up"], ("%s only reaches the benchmark runner"):format(path))
    end
end

-- Every file the tier-up suite reads reaches its dedicated gate.
function M.everyTierUpInputReachesTheTierUpSurface()
    local surfacesOf = classifier().surfacesOf
    for _, path in ipairs({
        "src/nupp/compiler/pe/tierup.nupp",
        "src/nupp/runtime/core/tiering.nupp",
        "src/nupp/runtime/core/compiledcode.nupp",
        "tests/compiler/pe/petieruptest.lua",
        "tests/compiler/pe/x64guestharness.lua",
        "tests/helpers/corebridge.lua",
        "tests/compiler/pe/tierup/hot.nupp",
        "tests/compiler/pe/tierup/compiledfunction.nupp",
        "tests/compiler/pe/corpus/scalar.nupp",
        "tests/compiler/pe/corpus/scalarsamples.lua",
        "src/nupp/compiler/pe/graphstage.nupp",
        "src/nupp/compiler/s0/x64select.nupp",
        "src/nupp/compiler/s0/allocate.nupp",
        "src/nupp/compiler/s0/nativegraph.nupp",
        "src/nupp/compiler/vm/nativeservice.nupp",
        "native/corebridge/main.c",
        "src/nupp/core/guestshim.nupp",
        "src/nupp/core/x64runtime.nupp",
        "src/nupp/runtime/core/guestscope.nupp",
    }) do
        local surfaces = surfacesOf(path)
        test(surfaces["tier-up"], ("%s can change what petieruptest answers"):format(path))
        test(not surfaces.measurement, ("%s only reaches the tier-up suite"):format(path))
    end
end

function M.aRunWithNoPathsSelectsBothGatedGroups()
    local surfaces = classifier().classify({}).surfaces
    test(surfaces.measurement, "the nightly run and a dispatch run the benchmark runner")
    test(surfaces["tier-up"], "the nightly run and a dispatch run the checked guest tier")
end

-- The budget suite compiles benchmark sources and holds what those compile to, so a
-- benchmark edit is a change that suite can observe, not only a measurement one.
function M.benchmarkSourcesWithBudgetsReachTheSuitesHoldingThem()
    local surfacesOf = classifier().surfacesOf
    test(surfacesOf("bench/soa.bench.nupp").tests, "perfbudgettest holds the benchmark programs' bytecode")
    test(surfacesOf("bench/soa.bench.nupp").measurement, "a benchmark source is still a measurement input")
end

-- The other half. A compiler change that does not touch bench code leaves the
-- gated suite unrun, which is only acceptable because the cover for what such a
-- change can break -- the `keep` intrinsic's lowering, the allocation account,
-- the statistics, the fork merge rules -- stayed in `benchtest`, which is
-- ungrouped and therefore always runs.
function M.gatingTheRunnerSuiteDoesNotGateTheRestOfTheBenchSurface()
    local surfacesOf = classifier().surfacesOf
    test(
        not surfacesOf("src/nupp/compiler/vm/programgraph.nupp").measurement,
        "an ordinary compiler change should not pay for the runner suite"
    )

    local groups = dofile("tests/groups.lua")
    local gated = groups["measurement"]
    test(gated ~= nil, "the measurement group should exist")
    local expected = {
        benchrunnertest = true,
        benchgpuprocesstest = true,
        benchrecordsprocesstest = true,
        benchschemaprocesstest = true,
        benchprotocolprocesstest = true,
        benchsuiteprocesstest = true,
        benchhistoryprocesstest = true,
        benchpilotprocesstest = true,
        benchselectionprocesstest = true,
    }
    test.eq(#gated, 9, "all independent process packages retain their measurement gate")
    for _, name in ipairs(gated) do
        test(expected[name], name .. " should be a gated benchmark process package")
        expected[name] = nil
    end
    test(next(expected) == nil, "every process package is gated")
    test.eq(table.concat(groups["tier-up"], ","), "petieruptest")

    for name, members in pairs(groups) do
        if name ~= "measurement" then
            for _, member in ipairs(members) do
                test(member ~= "benchtest", ("benchtest must stay ungrouped, found in %s"):format(name))
            end
        end
    end

    local groupsSource = io.open("tests/groups.lua", "r")
    local groupsText = groupsSource:read("*a")
    groupsSource:close()
    test(
        not groupsText:find('"benchtest"', 1, true),
        "benchtest is named by no group, so every broad suite run includes it"
    )
end

-- A suite-only change runs its reached suites, dealt over legs by recorded
-- time, beside the native gates and every shard of a case-dealt lane it
-- reaches; a suite in a lane-owned group runs every lane.
function M.aSuiteOnlyChangeRunsItsSuitesBesideTheGates()
    local composer = dofile(".github/scripts/compose-integration-matrix.lua")
    local groups = dofile("tests/groups.lua")
    for _, platform in ipairs(composer.platforms) do
        local legs = composer.changedSuites(platform, {"cichangeclassifiertest", "filestest", "bundletest"}, groups)
        local gates, slices, bundle, shards = 0, 0, 0, 0
        for _, entry in ipairs(composer.compose(platform, false, false)) do
            if entry.select == "--case-shards=bundletest" then
                shards = shards + 1
            end
        end
        for _, leg in ipairs(legs) do
            if leg.kind == "gates" then
                gates = gates + 1
            elseif leg.select == "--case-shards=bundletest" then
                bundle = bundle + 1
            else
                slices = slices + 1
                test.eq(leg.jobs, 2)
                test.eq(leg.shards, shards > 0 and 2 or 3)
                test(not leg.select:find("bundletest", 1, true) or shards == 0, "a dealt suite leaves the slice")
            end
        end
        test.eq(gates, 1, platform.key .. " keeps its native gates")
        test.eq(bundle, shards, platform.key .. " keeps every bundletest shard")
        test.eq(slices, shards > 0 and 2 or 3)
        local many = {}
        for index = 1, 40 do
            many[index] = "suite" .. index .. "test"
        end
        test.eq(#composer.changedSuites(platform, many, groups) - gates, composer.SLICE_LEGS)
        test.eq(composer.changedSuites(platform, {"corpustest"}, groups), nil, "the external corpus runs every lane")
        test.eq(composer.changedSuites(platform, {"benchrunnertest"}, groups), nil, "measurements run every lane")
        test.eq(composer.changedSuites(platform, {"petieruptest"}, groups), nil, "tier-up uses its grouped gate")
    end
    -- A slice leg's selection is suite names, which every shard deals alike;
    -- the shard passes the runner only its share, never the names again.
    local shardFile = assert(io.open(".github/scripts/run-suite-shard.sh", "rb"))
    local shard = shardFile:read("*a")
    shardFile:close()
    local filter = shard:match("filters=%(%)\nfor argument in \"%$@\"; do\n(.-)\ndone")
    test(
        filter and filter:find("--*) filters+=", 1, true) and filter:find("*) ;;", 1, true),
        "run-suite-shard.sh keeps only options as filters"
    )
    local workflow = compilerWorkflow()
    test(
        workflow:find("SELECTED_SUITES: ${{ steps.changed-suites.outputs.suites }}", 1, true),
        "the matrix hears which suites a suite-only change reaches"
    )
    test(
        workflow:find("github.event_name != 'schedule' && github.event_name != 'workflow_dispatch'", 1, true),
        "the nightly run and a dispatch keep every lane"
    )
end

-- A pull request that changes the runtime, the C bridge, processes or bundles
-- keeps a Windows subset; any other pull request leaves Windows to the queue.
function M.aPullRequestKeepsAWindowsSubsetForRuntimeBridgeProcessAndBundleChanges()
    local ci = classifier()
    local reached = {
        "src/nupp/runtime/core/tiering.nupp",
        "native/corebridge/main.c",
        "tests/core/bridgecontracts.c",
        "src/io/internal/process/init.nupp",
        "src/nupp/core/transportbundle.nupp",
        "tests/tools/packaging/bundle/delivery/bundletest.lua",
    }
    for _, path in ipairs(reached) do
        local selection = ci.forPullRequest(ci.classify({path}), false, true)
        test(selection.jobs["windows-integration"], path .. " should keep the Windows subset")
        test(not selection.jobs["gpu-windows"], path .. " keeps no GPU leg")
        test(not selection.jobs["macos-integration"], path .. " leaves macOS to the queue")
        test(not selection.jobs["fixpoint"], path .. " leaves the fixpoint to the queue")
        test(
            ci.encode(selection):find('"windows-integration":true', 1, true),
            "required-ci waits on the Windows legs for " .. path
        )
        local task = ci.forPullRequest(ci.classify({path}), false, false)
        test(not task.jobs["windows-integration"], path .. " keeps no Windows leg on a task-branch push")
    end
    for _, path in ipairs({
        "src/nupp/compiler/check/callexpr.nupp",
        "native/corebridge/README.md",
        "src/nupp/runtime/provider/wgpu.nupp",
        "docs/index.md",
    }) do
        local selection = ci.forPullRequest(ci.classify({path}), false, true)
        test(not selection.jobs["windows-integration"], path .. " leaves Windows to the queue")
    end

    -- A `ci:windows` label asks for the subset on a pull request that reaches
    -- no `windows-pr` path, and on nothing but a pull request.
    for _, path in ipairs({
        "src/nupp/compiler/check/callexpr.nupp",
        "docs/index.md",
        "src/nupp/runtime/provider/wgpu.nupp",
    }) do
        local labeled = ci.forPullRequest(ci.classify({path}), false, true, true)
        test(labeled.jobs["windows-integration"], path .. " keeps the Windows subset under the label")
        test(
            ci.encode(labeled):find('"windows-integration":true', 1, true),
            "required-ci waits on the Windows legs for the label on " .. path
        )
        test(not labeled.jobs["gpu-windows"], path .. " keeps no GPU leg under the label")
        test(not labeled.jobs["macos-integration"], path .. " leaves macOS to the queue under the label")
        local unlabeled = ci.forPullRequest(ci.classify({path}), false, true, false)
        test(not unlabeled.jobs["windows-integration"], path .. " keeps no Windows leg without the label")
        local task = ci.forPullRequest(ci.classify({path}), false, false, true)
        test(not task.jobs["windows-integration"], path .. " keeps no Windows leg on a task-branch push")
    end
    -- NUPP_LINUX_ONLY leaves out Windows whatever the label asks.
    local linux = ci.forPullRequest(ci.linuxOnly(ci.classify({"docs/index.md"})), false, true, true)
    test(not linux.jobs["windows-integration"], "NUPP_LINUX_ONLY wins over the ci:windows label")
    local linuxPath = ci.forPullRequest(ci.linuxOnly(ci.classify({"native/corebridge/tcp.c"})), false, true, true)
    test(not linuxPath.jobs["windows-integration"], "NUPP_LINUX_ONLY wins for a windows-pr path too")
    local labeledEmpty = ci.forPullRequest(ci.classify({}), false, true, true)
    test(labeledEmpty.jobs["windows-integration"], "the label asks for the subset even with no changed path")

    local workflowFile = assert(io.open(".github/workflows/compiler.yml", "rb"))
    local workflowText = workflowFile:read("*a"):gsub("\r\n", "\n")
    workflowFile:close()
    test(
        workflowText:find(
            "NUPP_CI_WINDOWS_LABEL: ${{ github.event_name == 'pull_request' && contains(github.event.pull_request.labels.*.name, 'ci:windows') }}",
            1,
            true
        ),
        "the workflow reads the ci:windows label"
    )

    -- The subset is the legs marked for it, and the queue's run stays whole.
    local composer = dofile(".github/scripts/compose-integration-matrix.lua")
    local platforms = {}
    for _, platform in ipairs(composer.platforms) do
        platforms[platform.key] = platform
    end
    local windows = platforms["windows-arm64"]
    test(not platforms.windows, "the Windows matrix has no x64 entry")
    local full = composer.compose(windows, false, false)
    local subset = composer.compose(windows, false, false, true)
    local titles = {}
    test(#subset < #full + 1 and #subset > 0)
    for _, entry in ipairs(subset) do
        test.eq(entry.target, "aarch64-pc-windows-gnullvm")
        titles[entry.name:gsub("^Windows ARM64 / ", ""):gsub(" %d+/%d+$", "")] = true
    end
    for _, title in ipairs({
        "native gates",
        "native preflight",
        "runner",
        "worker channels",
        "process",
        "bundle cases"
    }) do
        test(titles[title], "the subset runs " .. title)
    end
    for _, entry in ipairs(full) do
        test.eq(entry.target, "aarch64-pc-windows-gnullvm")
        test(not entry.select:find("processtest", 1, true), "the queue's run has no pull-request-only leg")
    end
    for _, entry in ipairs(subset) do
        test(not entry.name:find("shared", 1, true) and not entry.name:find("isolated", 1, true), entry.name)
    end
end

-- The benchmark process suites and the checked guest tier have legs of their
-- own. Each runs when its surface is selected, also beside a suite-only
-- change, and in no other leg.
function M.selectedSurfacesRunInTheirOwnLegs()
    local composer = dofile(".github/scripts/compose-integration-matrix.lua")
    local groups = dofile("tests/groups.lua")
    local wanted = {
        linux = {
            ["tier-up"] = {select = "--case-shards=" .. table.concat(groups["tier-up"], ","), legs = 2},
            measurement = {select = "--group=measurement", legs = 2},
        },
        ["windows-arm64"] = {["tier-up"] = {kind = "win64-tier", select = "", legs = 1}},
        macos = {},
    }

    local function owned(legs, surface, plan)
        local shards = {}
        for _, leg in ipairs(legs) do
            if leg.surface == surface then
                test.eq(leg.kind, plan.kind or "lane")
                test.eq(leg.select, plan.select)
                test.eq(leg.shards, plan.legs)
                test(not shards[leg.shard], leg.id .. " runs once")
                shards[leg.shard] = true
            end
        end
        test.eq(#shards, plan.legs, surface .. " runs every shard")
    end

    for _, platform in ipairs(composer.platforms) do
        for _, leg in ipairs(composer.compose(platform, true, true)) do
            test(not leg.surface, leg.name .. " runs only when its surface is selected")
        end
        for surface, plan in pairs(wanted[platform.key]) do
            local selected = {[surface] = true}
            local full = composer.compose(platform, false, false, false, selected)
            owned(full, surface, plan)
            test.eq(#full, #composer.compose(platform, false, false) + plan.legs, "no other surface's leg runs")
            owned(composer.changedSuites(platform, {"filestest"}, groups, selected), surface, plan)
            if platform.key == "windows-arm64" then
                owned(composer.compose(platform, false, false, true, selected), surface, plan)
            end
        end
    end
end

function M.suiteDependenciesKeepLiteralImportsInEveryQuoteForm()
    local policy = dofile("scripts/test-selection.lua")
    local path = "tests/a/leaftest.nupp"
    for _, literal in ipairs({'"a.leaftest"', "'a.leaftest'", "[[a.leaftest]]", "[=[a.leaftest]=]", "'a/leaftest'",}) do
        local suites = {
            [path] = "return {}",
            ["tests/a/readertest.lua"] = "return require(" .. literal .. ")",
            ["tests/compiler/pe/pepublishtest.lua"] = "return require('a.readertest')",
        }
        local reached = policy.suitesReached({path}, suites)
        test.eq(table.concat(reached, " "), "leaftest pepublishtest readertest", literal)
    end
end

function M.localBatchSelectionUsesTheCiSurfaceUnion()
    local localPolicy = dofile("scripts/test-selection.lua")
    test(localPolicy.select({"src/nupp/compiler/check/callexpr.nupp"}).all)
    test(localPolicy.select({"some/new/place"}).all)
    test(localPolicy.select({"some/new/style.css"}).all)
    -- A suite-only change runs those suites and the suites that require or
    -- load them; anything else beside it keeps the broad run.
    local suites = {
        ["tests/stdlib/serde/serdetest.lua"] = "return {}",
        ["tests/integration/reload/hotreloadtest.lua"] = "return {}",
        ["tests/compiler/interop/cheadertest.lua"] = "return {}",
        [
            "tests/integration/reload/hotreloadguaranteetest.lua"
        ] = 'require("compiler.interop.cheadertest")\nrequire("integration.reload.hotreloadtest")',
        ["tests/tools/loadtest.lua"] = 'dofile(paths.tests .. "/integration/reload/hotreloadguaranteetest.lua")',
        ["tests/tools/repository/cichangeclassifiertest.lua"] = "return {}",
        ["tests/tools/test/testcachetest.lua"] = "return {}",
    }
    local one = localPolicy.select({"tests/stdlib/serde/serdetest.lua"}, suites)
    test(not one.all and #one.groups == 0)
    test.eq(table.concat(one.suites, ","), "cichangeclassifiertest,serdetest,testcachetest")
    local required = localPolicy.select({"tests/integration/reload/hotreloadtest.lua"}, suites)
    test.eq(
        table.concat(required.suites, ","),
        "cichangeclassifiertest,hotreloadguaranteetest,hotreloadtest,loadtest,testcachetest"
    )
    test(localPolicy.select({"tests/stdlib/serde/serdetest.lua", "tests/helpers/paths.lua"}, suites).all)
    test(localPolicy.select({"tests/stdlib/serde/gonetest.lua"}, suites).all)
    -- A `.nupp` suite is a suite file too, required by its module name.
    suites["tests/integration/runtime/handlerordertest.nupp"] = "return {}"
    local typed = localPolicy.select({"tests/integration/runtime/handlerordertest.nupp"}, suites)
    test.eq(table.concat(typed.suites, ","), "cichangeclassifiertest,handlerordertest,testcachetest")
    local batch = localPolicy.select({"docs/learn/language/types.md", "src/nupp/compiler/check/callexpr.nupp"})
    test(batch.all and batch.fixpoint)
    local prose = localPolicy.select({"docs/learn/language/types.md", "src/nupp/tools/doc/theme.css"})
    test(prose.inspect and not prose.all and #prose.groups == 0)
    local measurement = localPolicy.select({"bench/serde-spike/matrix.lua"})
    test.eq(measurement.groups[1], "measurement")
    test.eq(measurement.suites[1], "benchtest")
    local codec = localPolicy.select({"bench/compression/throughput.nupp", "src/nupp/compression/deflate/inflate.nupp"})
    test(codec.all)
    test.eq(table.concat(codec.excludeGroups, ","), "tier-up")
    local tierUp = localPolicy.select({"src/nupp/runtime/core/tiering.nupp"})
    test(tierUp.all)
    test.eq(table.concat(tierUp.excludeGroups, ","), "measurement")
    local both = localPolicy.select({"bench/compression/throughput.nupp", "src/nupp/runtime/core/tiering.nupp"})
    test(both.all and #both.excludeGroups == 0)
    test.eq(table.concat(batch.excludeGroups, ","), "measurement,tier-up")
    test.eq(#localPolicy.select({"some/new/place"}).excludeGroups, 0)
    test.eq(#localPolicy.select({}).groups, 0)
end

return M
