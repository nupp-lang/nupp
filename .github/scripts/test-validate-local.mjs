// Exercise the validator's Git and exit status contract without a VM.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { delimiter, dirname, join } from 'node:path';
import { test } from 'node:test';

const scripts = import.meta.dirname;
const validator = join(scripts, '../../scripts/validate-local');
const runner = join(scripts, 'run-suite-shard.sh');
const classifier = '.github/scripts/classify-changes.lua';
const composer = '.github/scripts/compose-integration-matrix.lua';

function fixture(t) {
    const cwd = mkdtempSync(join(tmpdir(), 'validate-local-'));
    t.after(() => rmSync(cwd, {force: true, recursive: true}));
    const env = {...process.env, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1'};
    for (const key of ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'NODE_TEST_CONTEXT', 'NUPP_LOCAL_LINUX_LANES', 'NUPP_LOCAL_WINDOWS_ARM64_LANES']) delete env[key];
    const file = name => join(cwd, name);
    const read = name => readFileSync(file(name), 'utf8');
    function write(name, body = '') {
        mkdirSync(dirname(file(name)), {recursive: true});
        writeFileSync(file(name), body);
    }
    function install(name, body) {
        write(name, '#!/bin/sh\nset -eu\n' + body + '\n');
        chmodSync(file(name), 0o755);
    }
    function run(bin, args, status = 0, variables = {}) {
        const result = spawnSync(bin, args, {cwd, env: {...env, ...variables}, encoding: 'utf8', timeout: 60000});
        if (result.error) throw result.error;
        assert.equal(result.status, status, result.stderr + result.stdout);
        return result;
    }
    return {file, read, write, install, run, env};
}

function project(t) {
    const f = fixture(t);
    const git = (...args) => f.run('git', args).stdout.trim();
    git('init', '-q');
    git('config', 'user.name', 'Test');
    git('config', 'user.email', 'test@example.invalid');
    for (const name of [classifier, composer]) {
        f.write(name, readFileSync(join(scripts, '../..', name)));
    }
    function commit(...paths) {
        for (const path of paths) f.write(path, 'fixture\n');
        git('add', '.');
        git('commit', '-qm', 'Set up validation input');
        return git('rev-parse', 'HEAD');
    }
    const base = commit('specs/todo/compiler/example.md');
    const plan = head => JSON.parse(f.run(validator, ['--plan', base, head]).stdout);
    return {...f, git, commit, base, plan};
}

test('changed tests honor the local worker budget without changing selection', t => {
    const {install, read, run, write, base, env} = project(t);
    const changed = 'scripts/test-changed';
    write(changed, readFileSync(join(scripts, '../..', changed)));
    write('scripts/test-selection.lua', 'print("suite=firsttest")\nprint("suite=secondtest")\nprint("fixpoint")\n');
    install('bin/nupp', `
if [ "$1" = run ]; then
    printf '%s\\n' suite=firsttest suite=secondtest fixpoint
else
    printf '%s\\n' "$@" >> .git/calls
fi`);
    delete env.NUPP_LOCAL_TEST_JOBS;
    function check(value, extra, expected) {
        write('.git/calls');
        const options = value === undefined ? {} : {NUPP_LOCAL_TEST_JOBS: value};
        const result = run('sh', [changed, base, ...extra], expected ? 0 : 2, options);
        assert.equal(read('.git/calls').trim(), expected);
        if (!expected) assert.match(result.stderr, /invalid NUPP_LOCAL_TEST_JOBS/);
    }
    const tests = 'test\n--internal-runner\nfirsttest\nsecondtest';
    check('5', ['--fresh'], tests + '\n--fresh\n--jobs=5\nfixpoint');
    check('3', ['--list-suites'], tests + '\n--list-suites\n--jobs=3');
    for (const value of [undefined, '0']) check(value, [], tests + '\nfixpoint');
    for (const value of ['', '00', '-1', '2 --fresh', '1a']) check(value, [], '');
});

test('grouping shards shares discovery and preserves every invocation', t => {
    const {file, write, read, run} = fixture(t);
    write('bin/nupp', `#!/bin/bash
set -eu
if [[ $1 == run ]]; then
    echo deal >> deals
    shift
    if [[ -n $INVALID_DEAL ]]; then
        cat >/dev/null
        echo "$INVALID_DEAL"
        exit 0
    fi
    # In turn: what each shard is given is the runner's own test's business.
    exec awk -v shard="$2" -v shards="$3" '
        $1 == "name" {
            into = n++ % shards + 1
            if (shard == "all") print into, $2
            else if (into == shard) print $2
        }'
fi
case "$*" in
    *--list-cases) echo discovery >> count; printf 'one/a\\none/b\\ntwo/c\\n' ;;
    *--list-suites) echo discovery >> count; printf 'one\\ntwo\\nthree\\n' ;;
    *) echo "$*" >> calls; test "$FAIL" != yes ;;
esac
`);
    chmodSync(file('bin/nupp'), 0o755);
    function check(shards, filter, fail = 'no', invalid = '') {
        for (const name of ['count', 'deals', 'calls']) write(name);
        for (const shard of shards) {
            run('bash', [runner, shard, '4', '1', '1', filter], fail === 'yes' || invalid ? 1 : 0, {
                GITHUB_ACTIONS: 'true', TIMINGS: 'absent', FAIL: fail, INVALID_DEAL: invalid,
            });
        }
        for (const name of ['count', 'deals']) assert.equal(read(name).trim().split('\n').length, shards.length);
        return read('calls');
    }
    for (const filter of ['--case-shards=one,two', '--group=native-runtime']) {
        const separate = check('1234', filter);
        assert.equal(separate.trim().split('\n').length, 3);
        assert.equal(check(['all'], filter), separate);
        check(['all'], filter, 'yes');
    }
    for (const bad of ['1 one\n2 two', '1 one\n2 two\n5 three', '1 one\n2 two\n2 two']) {
        assert.equal(check(['all'], '--group=native-runtime', 'no', bad), '');
    }
});

test('batch paths keep reverted work and merge edits without importing trunk history', t => {
    const {env, git, commit, write, install, read, run, file} = project(t);
    const driver = 'scripts/test-changed';
    write(driver, readFileSync(join(scripts, '../..', driver)));
    install('scripts/luajit', 'cat "$2" > .git/selected');
    env.PATH = file('scripts') + delimiter + env.PATH;
    const fork = commit('original.lua', 'working.lua');
    const base = commit('trunk only.nupp');
    git('checkout', '-qb', 'topic', fork);
    commit('topic.lua', 'temporary.lua');
    git('rm', '-q', 'temporary.lua');
    commit();
    git('merge', '--no-ff', '--no-commit', base);
    commit('merge edit.lua');
    // Revert only in a merge so the ordinary commits and tip diff miss it.
    git('checkout', '-qb', 'another', base);
    commit('other.lua');
    git('checkout', 'topic');
    git('merge', '--no-ff', '--no-commit', 'another');
    git('rm', '-q', 'merge edit.lua');
    commit();
    git('mv', 'original.lua', 'renamed.lua');
    write('working.lua', 'edited\n');
    write('untracked.lua');
    run('sh', [driver, base, '--list-suites']);
    const paths = read('.git/selected').split('\0').filter(Boolean);
    assert.deepEqual([...new Set(paths)].sort(), [
        'merge edit.lua', 'original.lua', 'other.lua', 'renamed.lua', 'temporary.lua', 'topic.lua', 'untracked.lua', 'working.lua',
    ]);
});

test('spec edits need no platform', t => {
    const {plan, commit} = project(t);
    const p = plan(commit('specs/todo/compiler/another spec.md'));
    assert.deepEqual(p.jobs.surfaces, ['specs']);
    assert.deepEqual(p.linux, []);
    assert.deepEqual(p.windows, []);
});

function suiteProject(t, backend = false) {
    const f = project(t);
    for (const path of ['scripts/test-selection.lua', 'tests/groups.nupp']) {
        f.write(path, readFileSync(join(scripts, '../..', path)));
    }
    f.write('tests/a/readertest.lua', 'require("a.leaftest")');
    if (backend) f.write('tests/compiler/pe/pepublishtest.lua', "require('a.leaftest')");
    f.write('tests/b/roottest.lua', 'dofile("a/readertest.lua")');
    const base = f.commit('tests/a/leaftest.nupp', 'tests/tools/repository/cichangeclassifiertest.nupp',
                          'tests/tools/test/testcachetest.nupp');
    return {...f, base, plan: head => JSON.parse(f.run(validator, ['--plan', base, head]).stdout)};
}

test('a suite change selects its candidate dependents and record checks on both platforms', t => {
    const {plan, git, commit, write} = suiteProject(t);
    write('tests/a/leaftest.nupp', 'error("suite files are data when planning")');
    const head = commit('tests/exampletest.lua');
    // A plan is for the two commits even from a different, dirty checkout.
    git('checkout', '-q', '--detach', 'HEAD^');
    write('tests/a/readertest.lua', '');
    write('scripts/test-selection.lua', 'error("use the base selector")');
    write('tests/groups.nupp', 'error("use the base groups")');
    const p = plan(head);
    assert.equal(p.jobs['linux-x64'], false);
    for (const legs of [p.linux, p.windows]) {
        const suites = ['leaftest', 'readertest', 'roottest', 'exampletest', 'testcachetest', 'cichangeclassifiertest'];
        assert.ok(legs.some(l => l.kind === 'gates'));
        const changed = legs.filter(l => l.kind !== 'gates');
        assert.equal(changed.length, suites.length);
        for (const leg of changed) assert.deepEqual(leg.select.split(' ').sort(), suites.sort());
    }
});

test('a backend suite that reads the edited suite keeps Linux x64', t => {
    const {plan, commit, write} = suiteProject(t, true);
    write('tests/a/leaftest.nupp', 'return {}');
    const p = plan(commit());
    assert.equal(p.jobs['linux-x64'], true);
});

test('Git-quoted suite paths keep the queue classification and full lanes', t => {
    const {plan, git, commit} = suiteProject(t);
    git('config', 'core.quotePath', 'false');
    const p = plan(commit('tests/café/foottest.lua'));
    assert.ok(p.jobs.surfaces.includes('unclassified'));
    assert.equal(p.jobs['linux-x64'], true);
    for (const legs of [p.linux, p.windows]) assert.ok(legs.some(l => l.select.includes('--lane=shared')));
});

test('deleted suites, mixed inputs and separately scheduled groups keep the full lanes', t => {
    const {plan, git, commit, write} = suiteProject(t);
    function full(head) {
        const p = plan(head);
        for (const legs of [p.linux, p.windows]) assert.ok(legs.some(l => l.select.includes('--lane=shared')));
    }
    full(commit('tests/compiler/pe/petieruptest.lua'));
    git('rm', '-q', 'tests/compiler/pe/petieruptest.lua', 'tests/a/leaftest.nupp');
    full(commit());
    write('tests/a/leaftest.nupp', 'local updated = true');
    full(commit('tests/a/helper.lua'));
});

test('tier changes reach both native gates', t => {
    const {plan, commit} = project(t);
    const p = plan(commit('tests/compiler/pe/petieruptest.lua'));
    assert.ok(['measurement', 'tier-up'].includes(p.tierGroup));
    assert.ok(p.jobs.surfaces.includes(p.tierGroup));
    for (const legs of [p.linux, p.windows]) assert.ok(legs.some(leg => leg.kind === 'gates'));
    assert.ok(['x86_64-pc-windows-msvc', 'aarch64-pc-windows-gnullvm'].includes(p.windowsTarget));
    assert.ok(p.windows.every(leg => leg.target.split('-')[0] === p.windowsTarget.split('-')[0]));
});

test('candidate cannot replace the selection rules', t => {
    const {plan, commit} = project(t);
    const p = plan(commit(classifier, composer, 'src/nupp/compiler/vm/nativeunit.nupp'));
    assert.ok(p.jobs.fixpoint);
    for (const legs of [p.linux, p.windows]) {
        assert.ok(legs.some(leg => leg.kind === 'gates'));
        assert.equal(new Set(legs.map(leg => leg.id)).size, legs.length);
        for (const first of legs.filter(leg => leg.shard === 1)) {
            const shards = legs.filter(leg => leg.select === first.select).map(leg => leg.shard);
            assert.deepEqual(shards, Array.from({length: first.shards}, (_, i) => i + 1));
        }
    }
});

test('wrong checkout, reversed range and empty range are unavailable', t => {
    const {commit, base, git, run} = project(t);
    const head = commit('src/nupp/compiler/vm/nativeunit.nupp');
    git('checkout', '-q', '--detach', base);
    for (const args of [[base, head], [head, base], [base, base]]) run(validator, args, 2);
});

test('local strength needs a result for every case', t => {
    const {run, write, install} = fixture(t);
    const script = join(scripts, '../../scripts/test-strength');
    write('cases', 'example/first\nexample/second\n');
    install('bin/nupp', 'exit "$RESULT"');
    assert.match(run('sh', [script, 'cases', '0']).stdout, /Not reached/);
    for (const [seconds, status, expected] of [[0,1,2], [30,142,2], [30,127,2], [30,0,1], [30,1,0]]) {
        const args = [script, 'cases', String(seconds), '--require-all'];
        const result = run('sh', args, expected, {RESULT: String(status)});
        if (!expected) assert.equal(result.stdout.match(/fails on the base: pass/g).length, 2);
    }
});

function host(t, restoreExtension = 'mjs') {
    const p = project(t);
    for (const name of ['required-ci.sh', 'merge-suite-timings.sh', 'stage-leg-caches.sh', 'windows-current-compiler.sh',
                        'trunk-compiler-keys.sh',
                        'restore-queue-artifact.sh', 'lens-gate.lua']) {
        p.write('.github/scripts/test-' + name);
    }
    const restore = '.github/scripts/test-restore-pr-compiler.' + restoreExtension;
    p.write(restore, restoreExtension === 'mjs'
        ? "import {writeFileSync} from 'node:fs'; writeFileSync('.git/restore-checked','yes');\n"
        : "open('.git/restore-checked','w').write('yes')\n");
    p.write('.github/scripts/validate-ci-coverage.lua');
    p.install('scripts/author-checks', ':');
    p.env.PATH = p.file('scripts') + ':' + p.env.PATH;
    p.env.CALLS = p.file('.git/calls');
    return p;
}

test('suite-only validation runs the selected workers without repeating the driver tests', t => {
    const {install, write, read, file, commit, run} = host(t);
    for (const path of ['scripts/test-selection.lua', 'tests/groups.nupp']) {
        write(path, readFileSync(join(scripts, '../..', path)));
    }
    install('scripts/nupp-validation-host', 'cat >/dev/null; echo "$1" >> "$CALLS"; echo "validated $1 $3"');
    write('.github/scripts/test-validate-local.mjs',
        "import {writeFileSync} from 'node:fs'; writeFileSync('.git/driver-checked','yes');\n");
    const base = commit('tests/a/leaftest.lua');
    write('tests/a/leaftest.lua', 'return {}\n');
    const head = commit();
    run(validator, [base, head]);
    assert.equal(existsSync(file('.git/driver-checked')), false);
    assert.equal(read('.git/restore-checked'), 'yes');
    const targets = read('.git/calls').trim().split('\n');
    assert.ok(targets.includes('aarch64-unknown-linux-gnu'));
    assert.ok(targets.some(t => t.includes('-pc-windows-')));
    assert.ok(!targets.includes('x86_64-unknown-linux-gnu'));

    const mixed = commit('scripts/validate-local');
    run(validator, [base, mixed]);
    assert.equal(read('.git/driver-checked'), 'yes');
    assert.match(read('.git/calls'), /^x86_64-unknown-linux-gnu$/m);
});

test('local preflight rejects a broken cache staging fixture before dispatch', t => {
    const {base, commit, write, run} = host(t);
    write('.github/scripts/test-stage-leg-caches.sh', 'exit 38\n');
    const head = commit('specs/todo/compiler/staging.md');
    run(validator, [base, head], 38);
});

test('local preflight propagates a failed Windows compiler probe before dispatch', t => {
    const {base, commit, write, run} = host(t);
    write('.github/scripts/test-windows-current-compiler.sh', 'exit 37\n');
    const head = commit('specs/todo/compiler/another.md');
    run(validator, [base, head], 37);
});

function mockWindows({install}) {
    install('scripts/nupp-validation-host', `case "$1" in
    *-pc-windows-*) export MOCK_TARGET="$1"; bash ;;
    *) cat >/dev/null; echo "validated $1 $3" ;;
esac`);
    install('scripts/stage0-runtime', 'echo "$MOCK_TARGET"');
    install('scripts/cygpath', 'echo "$2"');
    install('scripts/toolchain', 'echo /unused');
    install('scripts/core-bridge', 'echo "bridge $*" >> "$CALLS"; echo /bridge');
    install('scripts/native-libraries', 'echo /ffi');
    install('bin/nupp', 'test "$NUPP_CORE_SECOND_STAGE" = 1\necho "$* bridge=${NUPP_CORE_BRIDGE:-}" >> "$CALLS"');
    for (const name of ['scripts/core-cli', '.github/scripts/run-suite-shard.sh',
                        '.github/scripts/test-gpu-conformance-windows.sh', 'scripts/setup-win64']) {
        install(name, ':');
    }
}

test('Windows worker runs both Win64 cases on the selected bridge', t => {
    const p = host(t);
    mockWindows(p);
    const {install, env, file, read, commit, run, base, plan} = p;
    install('.github/scripts/run-suite-shard.sh', 'echo "$*" >> .git/shards');
    const head = commit('tests/compiler/pe/petieruptest.lua');
    env.NUPP_LOCAL_WIN64_SETUP = file('scripts/setup-win64');
    env.NUPP_LOCAL_TEST_JOBS = '3';
    run(validator, [base, head]);
    const expected = plan(head).windows.filter(leg =>
        leg.shard === 1 && ['lane', 'native-core'].includes(leg.kind));
    assert.ok(expected.some(leg => leg.jobs === 0));
    assert.ok(expected.some(leg => leg.jobs === 1));
    assert.deepEqual(read('.git/shards').trim().split('\n'), expected.map(leg =>
        ['all', leg.shards, leg.batch, leg.jobs || 3, leg.select].join(' ').trim()));
    assert.equal(read('.git/restore-checked'), 'yes');
    const calls = read('.git/calls');
    const arm = plan(head).windowsTarget.startsWith('aarch64');
    assert.equal(calls.match(/--case=petieruptest\//g).length, 2);
    assert.equal(calls.includes('--win64-contracts'), arm);
    assert.equal(calls.match(/^bridge --test/gm).length, 1);
    assert.equal(calls.match(/^bridge /gm).length, arm ? 2 : 1);
    assert.match(calls, /--case=petieruptest\/.*bridge=\/bridge\/nupp-core.exe/);
});

test('a separate Windows x64 host runs only the two tier cases and must report success', t => {
    const p = host(t);
    mockWindows(p);
    const {install, read, commit, run, plan} = p;
    install('scripts/host-machine', 'if [ "$MODE" = emulated ]; then echo MSYS_NT:aarch64; else echo MINGW64_NT:x86_64; fi');
    install('scripts/nupp-validation-host-win64', `test "$1" = x86_64-pc-windows-msvc
echo dispatch >> "$CALLS"
if [ "$MODE" = missing ]; then cat >/dev/null; exit 0; fi
export MOCK_TARGET="$1"
bash`);
    install('bin/nupp', `echo "$MOCK_TARGET $*" >> "$CALLS"
case "$*" in
    *--case=petieruptest/*)
        test "$NUPP_TEST_WIN64_LIBFFI" = /ffi/lib/libnuppffi.dll
        test "$NUPP_CORE_BRIDGE" = /bridge/nupp-core.exe
        if [ "$MODE" = fail ]; then exit 19; fi
        if [ "$MODE" = skip ]; then echo "2 tests, 1 passed, 1 skipped, 0 failed (10ms)"; exit 0; fi
        echo "2 tests, 2 passed, 0 skipped, 0 failed (10ms)" ;;
esac`);
    const fixtures = commit();
    const docs = commit('specs/todo/compiler/no-host.md');
    run(validator, [fixtures, docs]);
    const head = commit('tests/compiler/pe/petieruptest.lua');
    if (!plan(head).windowsTarget.startsWith('aarch64')) return;
    run(validator, [docs, head], 0, {MODE: 'pass'});
    const calls = read('.git/calls');
    assert.equal(calls.match(/^dispatch$/gm).length, 1);
    assert.equal(calls.match(/^bridge --test$/gm).length, 1);
    assert.equal(calls.match(/^bridge --win64-contracts$/gm).length, 1);
    assert.match(calls, /^aarch64-pc-windows-gnullvm check$/m);
    assert.equal(calls.match(/--case=petieruptest\//g).length, 2);
    assert.match(calls, /^x86_64-pc-windows-msvc test --jobs=1 --fresh --case=petieruptest\//m);
    assert.doesNotMatch(calls, /^x86_64-pc-windows-msvc (check|.*--group=)/m);
    run(validator, [docs, head], 1, {MODE: 'fail'});
    run(validator, [docs, head], 2, {MODE: 'missing'});
    run(validator, [docs, head], 2, {MODE: 'skip'});
    run(validator, [docs, head], 2, {MODE: 'emulated'});
});

const waitForBoth = `: > "$CALLS.$lane"
    remaining=100
    while [ ! -f "$CALLS.first" ] || [ ! -f "$CALLS.second" ]; do
        [ "$remaining" -gt 0 ] || { echo "lanes did not overlap" >&2; exit 1; }
        remaining=$((remaining-1))
        sleep 0.05
    done`;

test('Windows ARM64 overlaps both shell groups and waits for them before native checks', t => {
    const p = host(t);
    mockWindows(p);
    const {install, write, file, read, commit, run, base, plan} = p;
    write('.gitignore', '.nupp/\n');
    install('scripts/core-cli', 'test "$1" = current && test "$(cat .nupp/version)" = "$(git rev-parse HEAD)"');
    install('bin/nupp', `mkdir -p .nupp
git rev-parse HEAD > .nupp/version
case "$*" in
    *--group=external-corpus*) echo gate >> "$CALLS.log" ;;
esac`);
    install('.github/scripts/run-suite-shard.sh', `if [ "$PWD" -ef "$PRIMARY" ]; then lane=first; else lane=second; fi
if [ "$lane" = second ]; then : > build/runner; fi
echo "$lane $*" >> "$CALLS.log"
if grep -qx gate "$CALLS.log"; then
    if [ "$lane" = second ] && [ "$FAIL" = after ]; then exit 1; fi
else
    if [ "$FAIL" = no ] && [ "$NUPP_LOCAL_WINDOWS_ARM64_LANES" = 2 ]; then
        ${waitForBoth}
    fi
    if [ "$FAIL" = "$lane" ]; then exit 1; fi
fi`);
    const head = commit('src/nupp/compiler/example.nupp');
    const groups = plan(head).windows.filter(leg => leg.shard === 1);
    const gate = groups.findIndex(leg => leg.kind === 'gates');
    assert.ok(gate > 0 && gate < groups.length - 2);
    const env = {PRIMARY: file(''), NUPP_LOCAL_TEST_JOBS: '3', NUPP_LOCAL_WINDOWS_ARM64_LANES: '2', FAIL: 'no'};
    run(validator, [base, head], 0, env);
    const lines = read('.git/calls.log').trim().split('\n');
    const args = leg => ['all', leg.shards, leg.batch, leg.jobs || 3, leg.select].join(' ').trim();
    assert.equal(gate, 2);
    assert.deepEqual(lines.slice(0, gate).sort(), ['first ' + args(groups[0]), 'second ' + args(groups[1])]);
    assert.equal(lines[gate], 'gate');
    const after = lines.slice(gate + 1);
    assert.deepEqual(after.map(line => line.replace(/^(first|second) /, '')).sort(),
                     groups.slice(gate + 1).map(args).sort());
    const loads = {first: 0, second: 0};
    for (const leg of groups.slice(gate + 1)) {
        const lane = after.find(line => line.endsWith(' ' + args(leg))).split(' ')[0];
        assert.equal(loads[lane], Math.min(loads.first, loads.second), leg.id);
        loads[lane] += leg.shards;
    }
    for (const FAIL of ['first', 'second', 'after']) {
        write('.git/calls.log');
        run(validator, [base, head], 1, {...env, FAIL});
        assert.equal(read('.git/calls.log').split('\n').includes('gate'), FAIL === 'after');
    }
    write('.git/calls.log');
    run(validator, [base, head], 0, {...env, NUPP_LOCAL_WINDOWS_ARM64_LANES: '1'});
    assert.deepEqual(read('.git/calls.log').trim().split('\n'),
                     groups.map(leg => leg.kind === 'gates' ? 'gate' : 'first ' + args(leg)));
    run(validator, [base, head], 2, {...env, NUPP_LOCAL_WINDOWS_ARM64_LANES: '3'});
});

test('two Linux lanes run the same groups in separate checkouts and report either failure', t => {
    const {install, commit, write, file, read, run, plan} = host(t);
    install('scripts/nupp-validation-host', `if [ "$1" != aarch64-unknown-linux-gnu ]; then
    cat >/dev/null
    echo "validated $1 $3"
    exit 0
fi
bash`);
    install('scripts/stage0-runtime', 'echo aarch64-unknown-linux-gnu');
    install('scripts/core-bridge', ':');
    install('scripts/toolchain', 'echo /unused');
    install('scripts/core-cli', 'test "$1" = current && test "$(cat .nupp/version)" = "$(git rev-parse HEAD)"');
    install('bin/nupp', 'mkdir -p .nupp; git rev-parse HEAD > .nupp/version');
    write('.gitignore', '.nupp/\n');
    install('.github/scripts/run-suite-shard.sh', `test "$(cat "$TIMINGS")" = snapshot
test "$NUPP_CORE_AUTO_REBUILD" = 0
if [ "$PWD" -ef "$PRIMARY" ]; then lane=first; else lane=second; fi
echo "$lane $*" >> "$CALLS"
if [ "$NUPP_LOCAL_LINUX_LANES" = 2 ] && [ -z "$FAIL" ]; then
    ${waitForBoth}
    # Hold the first group until its sibling has taken the third group.
    if [ "$lane" = first ]; then
        remaining=100
        until [ "$(grep -c '^second ' "$CALLS")" -ge 2 ]; do
            [ "$remaining" -gt 0 ] || { echo "idle checkout did not take waiting work" >&2; exit 1; }
            remaining=$((remaining-1))
            sleep 0.05
        done
    fi
fi
if [ "$FAIL" = "$lane" ]; then exit 1; fi
if [ "$FAIL" = later ] && [ "$(wc -l < "$CALLS")" -gt 2 ]; then exit 1; fi
if [ "$FAIL" = dirty ] && [ "$lane" = second ]; then echo changed >> .gitignore; fi`);
    const base = commit();
    const head = commit('tests/new case.lua');
    write('.git/history', 'snapshot\n');
    const env = {PRIMARY: file(''), NUPP_LOCAL_TEST_JOBS: '3', NUPP_LOCAL_HISTORY: file('.git/history')};
    const groups = plan(head).linux.filter(leg => leg.shard === 1 && leg.kind !== 'gates');
    assert.ok(groups.length > 2);
    for (const lanes of ['1', '2']) {
        write('.git/calls');
        run(validator, [base, head], 0, {...env, NUPP_LOCAL_LINUX_LANES: lanes, FAIL: ''});
        const expected = groups.map(leg => ['all', leg.shards, leg.batch, leg.jobs || 3, leg.select].join(' ').trim());
        const calls = read('.git/calls').trim().split('\n');
        if (lanes === '1') {
            assert.deepEqual(calls, expected.map(args => 'first ' + args));
        } else {
            const args = prefix => expected[groups.findIndex(leg => leg.id.startsWith(prefix))];
            assert.ok(calls.includes('first ' + args('linux-isolated-')));
            assert.ok(calls.includes('second ' + args('linux-shell-1')));
            assert.ok(calls.includes('second ' + args('linux-shell-cases-')));
            assert.deepEqual(calls.map(line => line.replace(/^(first|second) /, '')).sort(), expected.sort());
        }
    }
    for (const FAIL of ['first', 'second', 'dirty', 'later']) {
        write('.git/calls');
        run(validator, [base, head], 1, {...env, NUPP_LOCAL_LINUX_LANES: '2', FAIL});
    }
    run(validator, [base, head], 2, {...env, NUPP_LOCAL_LINUX_LANES: '0'});
});

test('macOS smoke uses the first compiler stage for packaging', t => {
    const {install, commit, run, read, base} = host(t);
    install('scripts/nupp-validation-host', `case "$1" in
    aarch64-apple-darwin) bash ;;
    *) cat >/dev/null; echo "validated $1 $3" ;;
esac`);
    install('scripts/stage0-runtime', 'echo aarch64-apple-darwin');
    install('scripts/core-cli', 'test "$1" = current');
    install('scripts/core-bridge', 'test "$1" = --test');
    install('bin/nupp', 'echo "$NUPP_CORE_SECOND_STAGE $1" >> "$CALLS"');
    const head = commit('src/nupp/tools/build/package.nupp');
    run(validator, [base, head], 0, {NUPP_CORE_SECOND_STAGE: '1'});
    assert.equal(read('.git/calls'), '0 --version\n0 test\n');
});

test('Linux x64 runs both tier-up fixtures together and checks their result', t => {
    const {install, read, commit, run, base} = host(t);
    install('scripts/nupp-validation-host', `case "$1" in
    x86_64-unknown-linux-gnu) bash ;;
    *) cat >/dev/null; echo "validated $1 $3" ;;
esac`);
    install('scripts/stage0-runtime', 'echo x86_64-unknown-linux-gnu');
    install('scripts/core-cli', 'test "$NUPP_CORE_SECOND_STAGE" = 0');
    install('bin/nupp', `echo "$*" >> "$CALLS"
case "$*" in
    *anX64TierUpRequest*) exit "\${PUBLISH_STATUS:-0}" ;;
    *anX64GuestRuns*) exit "\${GUEST_STATUS:-0}" ;;
    *hotLoopsTierUp*) exit "$HOT_STATUS" ;;
esac`);
    const head = commit('tests/compiler/pe/petieruptest.lua');
    run(validator, [base, head], 0, {HOT_STATUS: '0'});
    const calls = read('.git/calls').trim().split('\n');
    assert.deepEqual(calls.filter(line => line.includes('--case=petieruptest/')), [
        'test --jobs=1 --fresh --case=petieruptest/aCheckedFunctionCanResumeInTheInterpreter ' +
        '--case=petieruptest/hotLoopsTierUpAndAgreeWithTheInterpreter'
    ]);
    assert.deepEqual(calls.filter(line => line.includes('--case=pepublishtest/')), [
        'test --jobs=1 --fresh --case=pepublishtest/anX64TierUpRequestPublishesItsCode',
        'test --jobs=1 --fresh --case=pepublishtest/anX64GuestRunsACheckedProgram'
    ]);
    for (const name of ['PUBLISH_STATUS', 'GUEST_STATUS', 'HOT_STATUS']) {
        run(validator, [base, head], 1, {HOT_STATUS: '0', [name]: '1'});
    }
});


test('Linux checks new cases on the base and rejects a failed bootstrap', t => {
    const {install, commit, run, file, read, git} = host(t);
    install('bin/nupp', `if [ "$1" = --version ] && [ "$(git rev-parse HEAD)" = "$EXPECTED" ]; then
    test "$BROKEN" = no
fi`);
    install('scripts/core-cli', 'test "$1" = current');
    install('scripts/nupp-validation-host', `if [ "$1" != aarch64-unknown-linux-gnu ]; then
    cat >/dev/null
    echo "validated $1 $3"
    exit 0
fi
export EXPECTED="$2" NUPP_LOCAL_BUILD_LOCK=/shared/slot
bash`);
    install('scripts/flock', `test "$5" = /shared/slot
shift 5
test "$1" = ./bin/nupp
test "$2" = --version
test "$NUPP_CORE_SECOND_STAGE" = 0
git rev-parse HEAD >> "$CALLS.boot"
exec "$@"`);
    install('scripts/stage0-runtime', 'echo aarch64-unknown-linux-gnu');
    install('scripts/author-checks', `while [ "$#" -gt 0 ]; do
    if [ "$1" = --list-cases ]; then
        printf '%s\\n' example/first example/second > "$2"
        exit 0
    fi
    shift
done`);
    install('scripts/test-strength', `test "$(git rev-parse HEAD)" = "$EXPECTED"
test "$(cat 'tests/new case.lua')" = fixture
test "$NUPP_CORE_AUTO_REBUILD" = 0
test "$3" = --require-all
cat "$1" > "$CALLS"`);
    chmodSync(file('scripts/test-strength'), 0o644);
    install('scripts/core-bridge', ':');
    install('scripts/toolchain', 'echo /unused');
    install('.github/scripts/run-suite-shard.sh', ':');
    const base = commit();
    const head = commit('tests/new case.lua');
    for (const [broken, status] of [['yes', 2], ['no', 0]]) {
        run(validator, [base, head], status, {BROKEN: broken});
        assert.equal(git('worktree', 'list', '--porcelain').match(/^worktree /gm).length, 1);
        if (status) assert.ok(!existsSync(file('.git/calls')));
    }
    assert.deepEqual(read('.git/calls.boot').trim().split('\n'), [base, base, head]);
    assert.equal(read('.git/calls'), 'example/first\nexample/second\n');
});

test('a fixpoint shares the compiler lock and propagates the compiler exit code', t => {
    const {install, commit, run, read, write, base} = host(t);
    install('scripts/nupp-validation-host', `if [ "$1" != aarch64-unknown-linux-gnu ]; then
    cat >/dev/null
    echo "validated $1 $3"
    exit 0
fi
export NUPP_LOCAL_BUILD_LOCK=/shared/slot
bash`);
    install('scripts/stage0-runtime', 'echo aarch64-unknown-linux-gnu');
    install('scripts/core-cli', 'test "$1" = current');
    write('tests/tools/packaging/pages-current.test.mjs');
    install('scripts/flock', `test "$5" = /shared/slot
shift 5
echo "$*" >> "$CALLS"
exec "$@"`);
    install('bin/nupp', 'if [ "$1" = fixpoint ]; then exit "$RESULT"; fi');
    const head = commit('src/nupp/compiler/vm/nativeunit.nupp');
    for (const status of [1, 2]) {
        write('.git/calls');
        run(validator, [base, head], status, {RESULT: String(status)});
        assert.equal(read('.git/calls'), './bin/nupp --version\n./bin/nupp fixpoint\n');
    }
});

test('a successful host must finish its worker', t => {
    const {install, commit, base, run, read, plan} = host(t, existsSync(join(scripts, 'test-restore-pr-compiler.py')) ? 'py' : 'mjs');
    install('scripts/nupp-validation-host', 'bash -n || exit 1\nexit 0');
    const head = commit('src/nupp/compiler/vm/nativeunit.nupp');
    const result = run(validator, [base, head], 2);
    assert.equal(read('.git/restore-checked'), 'yes');
    for (const target of ['x86_64-unknown-linux-gnu', plan(head).windowsTarget]) {
        assert.ok(result.stderr.includes('Validation incomplete on ' + target + ' (host exit 0)'));
    }
});

test('only a cold Linux compiler can satisfy a selected fixpoint during bootstrap', t => {
    const {env, install, commit, run, read, write, file, git} = host(t);
    install('scripts/nupp-validation-host', `case "$1" in
    aarch64-unknown-linux-gnu) bash ;;
    *) cat >/dev/null; echo "validated $1 $3" ;;
esac`);
    install('scripts/stage0-runtime', 'echo aarch64-unknown-linux-gnu');
    install('scripts/core-cli', 'test "$1" = current && test "$WARM" = yes');
    write('.git/info/exclude', '.nupp/\n');
    install('scripts/local-bootstrap-fixpoint', `echo combined >> "$CALLS"
mkdir -p .nupp/core-cli
echo selected > .nupp/core-cli/current
exit "$RESULT"`);
    install('bin/nupp', 'case "$1" in --version|fmt|fixpoint) echo "$1" >> "$CALLS" ;; esac');
    write('tests/tools/packaging/pages-current.test.mjs');
    write('tests/core/guests/run.lua');
    install('scripts/core-bridge', ':');
    install('scripts/toolchain', 'echo /corpus');
    install('.github/scripts/run-suite-shard.sh', ':');
    install('.github/scripts/test-gpu-conformance.sh', ':');
    const base = commit();
    const head = commit('src/nupp/compiler/vm/nativeunit.nupp');
    env.NUPP_LOCAL_BOOTSTRAP_FIXPOINT = '1';
    env.WARM = 'no';
    function check(candidate, result, status, expected) {
        write('.git/calls');
        run(validator, [base, candidate], status, {RESULT: String(result)});
        assert.equal(read('.git/calls'), expected);
        assert.equal(existsSync(file('.nupp/core-cli/current')), false);
    }
    check(head, 2, 2, 'combined\n');
    check(head, 1, 1, 'combined\n');
    check(head, 0, 0, 'combined\nfmt\n');
    env.WARM = 'yes';
    check(head, 0, 0, '--version\nfmt\nfixpoint\n');
    env.WARM = 'no';
    const key = 'a'.repeat(64);
    write('.nupp/core-cli/current', key);
    write('.nupp/core-cli/' + key + '/source', '\n');
    const interrupted = run(validator, [base, head], 2);
    assert.match(interrupted.stdout, /Unverified Linux compiler selection/);
    assert.equal(read('.nupp/core-cli/current'), key);
    rmSync(file('.nupp/core-cli/current'));
    write('.nupp/core-cli/stamp', 'older');
    check(head, 0, 2, '--version\n');
    assert.equal(read('.nupp/core-cli/stamp'), 'older');
    rmSync(file('.nupp/core-cli/stamp'));
    const bridge = commit('scripts/core-bridge');
    check(bridge, 0, 2, '--version\n');
    git('checkout', head, '--', 'scripts/core-bridge');
    const changed = commit('scripts/local-bootstrap-fixpoint');
    check(changed, 0, 2, '--version\n');
});

test('only local Linux formatting and checking use the host check cache', t => {
    const {install, commit, run, read, write, file, base, env} = host(t);
    install('scripts/nupp-validation-host', `if [ "$1" != aarch64-unknown-linux-gnu ]; then
    cat >/dev/null
    echo "validated $1 $3"
    exit 0
fi
bash`);
    install('scripts/stage0-runtime', 'echo aarch64-unknown-linux-gnu');
    install('scripts/core-cli', 'test "$1" = current');
    write('tests/tools/packaging/pages-current.test.mjs');
    install('bin/nupp', `echo "$* @$NUPP_CACHE_DIR" >> "$CALLS"
if [ "$1" = "$FAIL" ]; then exit 1; fi
if [ "$1" = fixpoint ]; then exit 2; fi`);
    const head = commit('src/nupp/compiler/vm/nativeunit.nupp');
    const cache = file('.git/check cache');
    const original = file('.git/other');
    env.NUPP_CACHE_DIR = original;
    delete env.NUPP_LOCAL_CHECK_CACHE;
    for (const named of [undefined, cache]) {
        write('.git/calls');
        run(validator, [base, head], 2, named ? {NUPP_LOCAL_CHECK_CACHE: named, FAIL: ''} : {FAIL: ''});
        const calls = read('.git/calls').trim().split('\n');
        assert.deepEqual(calls.filter(line => /^(fmt|check) /.test(line)), [
            'fmt --write @' + (named || original),
            'check --deny inline-module-path @' + (named || original),
        ]);
        assert.ok(calls.includes('fixpoint @' + original));
        for (const line of calls) {
            if (!/^(fmt|check) /.test(line)) assert.ok(line.endsWith('@' + original), line);
        }
    }
    for (const FAIL of ['fmt', 'check']) {
        write('.git/calls');
        run(validator, [base, head], 1, {NUPP_LOCAL_CHECK_CACHE: cache, FAIL});
        assert.ok(read('.git/calls').trim().split('\n').at(-1).startsWith(FAIL + ' '));
    }
});

test('the extension manifest and checker run the Node check before dispatch', t => {
    const {write, read, run, commit, file} = host(t);
    for (const path of ['scripts/test-changed', 'scripts/test-selection.lua']) {
        write(path, readFileSync(join(scripts, '../..', path)));
    }
    const check = 'editors/vscode/scripts/check-extension.js';
    const manifest = 'editors/vscode/package.json';
    write(check, "require('node:fs').appendFileSync('.git/extension-checked', 'x');\n");
    write(manifest, '{}\n');
    const base = commit();
    write(manifest, '{"name":"nupp"}\n');
    const head = commit();
    const selection = JSON.parse(run(validator, ['--plan', base, head]).stdout);
    assert.equal(selection.linux.length, 0);
    assert.equal(selection.windows.length, 0);
    assert.ok(selection.jobs.surfaces.includes('vscode-manifest'));
    run(validator, [base, head]);
    run('sh', ['scripts/test-changed', base]);
    assert.equal(read('.git/extension-checked'), 'xx');
    assert.match(run('sh', ['scripts/test-changed', base, '--list-suites']).stdout, /check-extension\.js/);
    assert.equal(read('.git/extension-checked'), 'xx');
    assert.equal(existsSync(file('.git/calls')), false);

    write(check, 'process.exit(41);\n');
    const broken = commit();
    run(validator, [head, broken], 41);
    run('sh', ['scripts/test-changed', head], 41);
    const mixed = commit('src/nupp/compiler/check/callexpr.nupp');
    assert.ok(JSON.parse(run(validator, ['--plan', head, mixed]).stdout).jobs.fixpoint);
    run(validator, [head, mixed], 41);
});
