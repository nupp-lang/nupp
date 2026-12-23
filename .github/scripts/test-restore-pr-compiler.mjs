import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { test } from 'node:test';

import { currentTree, restore } from './restore-pr-compiler.mjs';

const repository = 'example/nupp';
const parent = 'a'.repeat(40);
const producer = 'b'.repeat(40);
const tree = 'c'.repeat(40);
const selected = '3'.repeat(64);
const anchor = '1'.repeat(64);
const receipt = 'platform-image-compiler-key-stage-0';
const artifactName = 'nupp-compiler-platform';

function fixture(context, { windows = false, key = receipt, overrides = {} } = {}) {
    const root = mkdtempSync(join(tmpdir(), 'nupp-restore-pr-'));
    context.after(() => rmSync(root, { recursive: true, force: true }));
    const archiveDir = join(root, 'archive');
    mkdirSync(archiveDir);
    const suffix = windows ? '.exe' : '';
    const runtime = 'anchor runtime';
    const bundle = 'anchor image';
    const digest = createHash('sha256').update(runtime).update(bundle).digest('hex');
    const files = {
        'core-cli/current': selected + '\n',
        'core-cli/builder': `${'2'.repeat(64)} ${anchor}\n`,
        [`core-cli/${selected}/builder`]: `core ${digest}\n`,
    };
    for (const generation of [selected, anchor]) {
        const prefix = `core-cli/${generation}`;
        files[`${prefix}/source`] = '4'.repeat(64) + '\n';
        files[`${prefix}/lowering`] = '5'.repeat(64) + '\n';
        files[`${prefix}/format`] = 'nupp-core-cli-1\n';
        files[`${prefix}/runtime${suffix}`] = runtime;
        files[`${prefix}/compiler.bundle`] = bundle;
    }
    Object.assign(files, overrides);
    for (const [name, data] of Object.entries(files)) {
        if (data === null) continue;
        const file = join(archiveDir, name);
        mkdirSync(dirname(file), { recursive: true });
        writeFileSync(file, data);
    }
    const tar = join(archiveDir, 'core-cli.tar');
    execFileSync('cmake', ['-E', 'tar', 'cf', tar, '--format=gnutar', 'core-cli'], { cwd: archiveDir });
    writeFileSync(join(archiveDir, 'compiler-key'), `${key}\n`);
    const zip = join(root, 'fixture.zip');
    execFileSync('cmake', ['-E', 'tar', 'cf', zip, '--format=zip', 'compiler-key', 'core-cli.tar'], { cwd: archiveDir });

    const head = { repo: { full_name: repository }, ref: 'task/example', sha: producer };
    const pull = {
        number: 28,
        state: 'open',
        head,
        base: { ref: 'core-dev', repo: { full_name: repository } },
    };
    const commit = { sha: producer, tree: { sha: tree } };
    const run = {
        id: 10,
        path: '.github/workflows/compiler.yml',
        event: 'pull_request',
        pull_requests: [{
            number: 28,
            base: { ref: pull.base.ref, sha: parent },
            head: { ref: head.ref, sha: producer },
        }],
        status: 'completed',
        conclusion: 'success',
        head_repository: { full_name: repository },
        head_branch: head.ref,
        head_sha: producer,
    };
    const artifact = { id: 11, name: artifactName, expired: false, size_in_bytes: 60 };
    const destinations = {
        [`repos/${repository}/pulls/28`]: pull,
        [`repos/${repository}/git/commits/${producer}`]: commit,
        [`repos/${repository}/actions/workflows/compiler.yml/runs`]: { workflow_runs: [run] },
        [`repos/${repository}/actions/runs/10/artifacts`]: { artifacts: [artifact] },
    };
    const attempts = [];
    const options = {
        environment: {
            GITHUB_REPOSITORY: repository,
            GITHUB_REF: `refs/heads/gh-readonly-queue/core-dev/pr-28-${parent}`,
            GITHUB_EVENT_NAME: 'merge_group',
            RUNNER_OS: windows ? 'Windows' : 'Linux',
        },
        request(path, ...fields) {
            if (path.endsWith('/compiler.yml/runs')) {
                assert.ok(fields.includes('event=pull_request'));
                assert.ok(fields.includes('head_sha=' + producer));
            }
            assert(Object.hasOwn(destinations, path), `unexpected request ${path}`);
            return destinations[path];
        },
        findTree: () => tree,
        fetch(_repo, record, target) {
            attempts.push(record.id);
            copyFileSync(zip, target);
        },
    };
    const destination = join(root, 'restored');
    return {
        artifact, run, pull, commit, attempts, tar, destination, options, destinations, root,
        restore: (extra = {}) => restore(artifactName, destination, receipt, { ...options, ...extra }),
    };
}

test('restores a self-hosted compiler with POSIX and Windows runtime names', async context => {
    for (const windows of [false, true]) {
        const setup = fixture(context, { windows });
        await setup.restore();
        assert.deepEqual(readFileSync(join(setup.destination, 'core-cli.tar')), readFileSync(setup.tar));
        await setup.restore();
        assert.deepEqual(setup.attempts, [11]);
    }
});

test('only an associated ready PR run on the queue parent can supply the compiler', async context => {
    const setup = fixture(context);
    const [association] = setup.run.pull_requests;
    for (const unrelated of [
        [],
        [{ ...association, number: 29 }],
        [{ ...association, base: { ...association.base, ref: 'other' } }],
        [{ ...association, base: { ...association.base, sha: 'd'.repeat(40) } }],
        [{ ...association, head: { ...association.head, sha: 'e'.repeat(40) } }],
    ]) {
        setup.run.pull_requests = unrelated;
        await assert.rejects(setup.restore(), /matching completed PR compiler archive is missing/);
    }
    setup.run.pull_requests = [association];
    setup.run.event = 'push';
    await assert.rejects(setup.restore(), /matching completed PR compiler archive is missing/);
    assert.deepEqual(setup.attempts, []);
});

test('refuses a fork, different tree, or unrelated workflow before downloading', async context => {
    const fork = fixture(context);
    fork.pull.head.repo.full_name = 'other/nupp';
    await assert.rejects(fork.restore(), /repository, state or base differs/);
    assert.deepEqual(fork.attempts, []);

    const otherTree = fixture(context);
    otherTree.commit.tree.sha = 'd'.repeat(40);
    await assert.rejects(otherTree.restore(), /tree differs/);
    assert.deepEqual(otherTree.attempts, []);

    const unrelated = fixture(context);
    unrelated.run.event = 'workflow_dispatch';
    await assert.rejects(unrelated.restore(), /matching completed PR compiler archive is missing/);
    assert.deepEqual(unrelated.attempts, []);
});

test('a stale receipt or a different builder never publishes the TAR', async context => {
    const wrongKey = fixture(context, { key: 'stale' });
    await assert.rejects(wrongKey.restore(), /receipt differs/);
    assert.equal(existsSync(wrongKey.destination), false);

    const wrongBuilder = fixture(context, { overrides: { [`core-cli/${anchor}/runtime`]: 'different runtime' } });
    await assert.rejects(wrongBuilder.restore(), /builder digest differs/);
    assert.equal(existsSync(wrongBuilder.destination), false);
});

function singleBuild(context, overrides = {}) {
    const setup = fixture(context, {
        overrides: {
            [`core-cli/${anchor}/source`]: '6'.repeat(64),
            [`core-cli/${anchor}/lowering`]: '7'.repeat(64),
            ...overrides,
        },
    });
    const cache = join(setup.root, 'restored-ancestor');
    mkdirSync(join(cache, anchor), { recursive: true });
    writeFileSync(join(cache, 'builder'), `${'2'.repeat(64)} ${anchor}\n`);
    const files = {
        format: 'nupp-core-cli-1', source: '6'.repeat(64), lowering: '7'.repeat(64),
        runtime: 'anchor runtime', 'compiler.bundle': 'anchor image',
    };
    for (const [name, data] of Object.entries(files)) writeFileSync(join(cache, anchor, name), data);
    setup.options.environment.NUPP_CORE_SECOND_STAGE = '0';
    setup.options.environment.NUPP_QUEUE_ANCESTOR = cache;
    return { ...setup, cache };
}

test('the single-build Linux queue accepts the exact ancestor that produced the PR compiler', async context => {
    const setup = singleBuild(context);
    await setup.restore();
    assert.deepEqual(readFileSync(join(setup.destination, 'core-cli.tar')), readFileSync(setup.tar));
});

test('a different producer, missing cache or changed source records require a fresh build', async context => {
    for (const path of ['builder', 'source', 'lowering', 'runtime', 'compiler.bundle', 'format']) {
        const setup = singleBuild(context);
        writeFileSync(path === 'builder' ? join(setup.cache, path) : join(setup.cache, anchor, path), 'changed');
        await assert.rejects(setup.restore(), /builder/);
        assert.equal(existsSync(setup.destination), false);
    }
    const missing = singleBuild(context);
    rmSync(missing.cache, { recursive: true });
    await assert.rejects(missing.restore());
    assert.equal(existsSync(missing.destination), false);

    const corrupt = singleBuild(context, { [`core-cli/${selected}/source`]: 'invalid' });
    await assert.rejects(corrupt.restore(), /source/);
    assert.equal(existsSync(corrupt.destination), false);
});

test('an older builder cannot supply a self-lowered build, Windows, or an unbound cache', async context => {
    for (const change of [{ NUPP_CORE_SECOND_STAGE: '' }, { RUNNER_OS: 'Windows' }, { NUPP_QUEUE_ANCESTOR: '' }]) {
        const setup = singleBuild(context);
        Object.assign(setup.options.environment, change);
        await assert.rejects(setup.restore());
        assert.equal(existsSync(setup.destination), false);
    }
});

test('bounds the transport and TAR and leaves no destination after a refusal', async context => {
    const setup = fixture(context);
    await assert.rejects(setup.restore({ downloadLimit: 10 }), /metadata exceeds the download limit/);
    assert.deepEqual(setup.attempts, []);
    await assert.rejects(setup.restore({ downloadLimit: 64 }), /archive exceeds its size limit/);
    await assert.rejects(setup.restore({ tarLimit: 100 }), /handoff archive or member size/);
    assert.equal(existsSync(setup.destination), false);
});

test('the checkout must be the expected merge candidate', () => {
    const [head, tree] = execFileSync('git', ['rev-parse', 'HEAD', 'HEAD^{tree}'], { encoding: 'utf8' }).trim().split(/\r?\n/);
    assert.equal(currentTree(head), tree);
    assert.throws(() => currentTree('0'.repeat(40)), /checkout differs/);
});

// The Windows ARM64 seed and its result travel separately. The seed is
// a private builder. Never install its files into the selected compiler.
function windowsPair(context, runtime = 'anchor runtime') {
    const setup = fixture(context, { windows: true, overrides: { 'core-cli/builder': null } });
    const dir = join(setup.root, 'seed');
    mkdirSync(dir);
    const key = 'nupp-windows-arm64-stage-one-v1-' + '4'.repeat(64);
    writeFileSync(join(dir, 'stage-key'), key + '\n');
    writeFileSync(join(dir, 'runtime.exe'), runtime);
    writeFileSync(join(dir, 'compiler.bundle'), 'anchor image');
    const tar = join(setup.root, 'windows-stage.tar');
    const zip = join(setup.root, 'seed.zip');
    execFileSync('cmake', ['-E', 'tar', 'cf', tar, '--format=gnutar', '.'], { cwd: dir });
    copyFileSync(tar, join(dir, 'windows-stage.tar'));
    execFileSync('cmake', ['-E', 'tar', 'cf', zip, '--format=zip', 'stage-key', 'windows-stage.tar'], { cwd: dir });
    const stage = { ...setup.artifact, name: 'windows-arm64-stage-one', id: 12 };
    setup.destinations[`repos/${repository}/actions/runs/10/artifacts`].artifacts.push(stage);
    const { fetch, environment } = setup.options;
    environment.RUNNER_ARCH = 'ARM64';
    const request = setup.options.request;
    setup.options.request = (path, ...fields) => {
        const result = request(path, ...fields);
        if (!path.endsWith('/artifacts')) return result;
        return { artifacts: result.artifacts.filter(item => fields.includes('name=' + item.name)) };
    };
    setup.options.fetch = (repo, artifact, path) => {
        if (artifact.id !== 12) return fetch(repo, artifact, path);
        setup.attempts.push(12);
        copyFileSync(zip, path);
    };
    return { ...setup, stage, key };
}

test('verifies a Windows ARM64 PR compiler against the seed pair from the same run', async context => {
    const setup = windowsPair(context);
    await setup.restore({ windowsStageKey: setup.key });
    assert.deepEqual(readFileSync(join(setup.destination, 'core-cli.tar')), readFileSync(setup.tar));
    assert.equal(readFileSync(join(setup.destination, 'compiler-key'), 'utf8').trim(), receipt);
    assert.equal(existsSync(join(setup.destination, 'windows-stage.tar')), false);
    assert.deepEqual(setup.attempts.sort(), [11, 12]);
});

test('rejects an absent, stale or unrelated Windows seed before publishing', async context => {
    const setup = windowsPair(context);
    const environment = { ...setup.options.environment, RUNNER_ARCH: 'X64' };
    await assert.rejects(setup.restore({ environment, windowsStageKey: setup.key }), /only Windows ARM64/);
    assert.deepEqual(setup.attempts, []);
    await assert.rejects(setup.restore(), /missing or oversized/);
    await assert.rejects(setup.restore({ windowsStageKey: setup.key + '0' }), /receipt differs/);
    setup.stage.size_in_bytes = 100001;
    await assert.rejects(setup.restore({ windowsStageKey: setup.key, downloadLimit: 100000 }), /metadata exceeds/);
    setup.stage.expired = true;
    await assert.rejects(setup.restore({ windowsStageKey: setup.key }), /missing/);
    assert.equal(existsSync(setup.destination), false);
    const other = windowsPair(context, 'another runtime');
    await assert.rejects(other.restore({ windowsStageKey: other.key }), /builder digest differs/);
    assert.equal(existsSync(other.destination), false);
});
