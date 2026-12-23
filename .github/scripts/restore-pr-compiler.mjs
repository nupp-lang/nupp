// Recover a verified PR compiler for the identical merge-group tree.
import { execFileSync, spawn } from 'node:child_process';
import { createWriteStream, existsSync, mkdirSync, mkdtempSync, readFileSync, renameSync, rmSync, statSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { Transform } from 'node:stream';
import { pipeline } from 'node:stream/promises';
import { pathToFileURL } from 'node:url';

import { HandoffUnavailable, MAX_TAR_BYTES, requireCompilerProducer } from './verify-compiler-archive.mjs';

const MAX_DOWNLOAD = 64 * 1024 * 1024;
const DOWNLOAD_SECONDS = 45;
const OBJECT_ID = /^[0-9a-f]{40}$/;
const QUEUE_REF = /^refs\/heads\/gh-readonly-queue\/(.+)\/pr-([1-9][0-9]*)-([0-9a-f]{40})$/;
const WORKFLOW = '.github/workflows/compiler.yml';

function api(path, ...fields) {
    return JSON.parse(execFileSync('gh', ['api', '--method', 'GET', path, ...fields], {
        encoding: 'utf8', timeout: 15000,
    }));
}

export function currentTree(revision) {
    const [head, tree] = execFileSync('git', ['rev-parse', 'HEAD', 'HEAD^{tree}'], {
        encoding: 'utf8', timeout: 15000,
    }).trim().split(/\r?\n/);
    if (head !== revision || !OBJECT_ID.test(tree)) {
        throw new HandoffUnavailable('checkout differs from the current merge candidate');
    }
    return tree;
}

function* prRuns(request, repo, base, number, parent, tree) {
    const pull = request(`${repo}/pulls/${number}`);
    const head = pull.head;
    const name = repo.slice('repos/'.length);
    if (pull.number !== Number(number) || pull.state !== 'open' || pull.base.ref !== base
        || pull.base.repo.full_name !== name || head.repo?.full_name !== name) {
        throw new HandoffUnavailable('PR repository, state or base differs from the merge candidate');
    }
    const { sha: revision, ref: branch } = head;
    if (!OBJECT_ID.test(revision) || !branch || branch.startsWith('gh-readonly-queue/')) {
        throw new HandoffUnavailable('expected a same-repository PR branch head');
    }
    const commit = request(`${repo}/git/commits/${revision}`);
    if (commit.sha !== revision || commit.tree.sha !== tree) {
        throw new HandoffUnavailable('PR tree differs from the merge candidate');
    }
    // Task branches run only through ready PRs. Their jobs check out a
    // synthetic merge, so also bind the run to this PR and queue parent.
    const runs = request(`${repo}/actions/workflows/compiler.yml/runs`,
        '-f', `head_sha=${revision}`, '-f', `branch=${branch}`, '-f', 'event=pull_request', '-f', 'status=success', '-F', 'per_page=3');
    for (const run of runs.workflow_runs) {
        if (Number.isSafeInteger(run.id) && run.id > 0 && run.path === WORKFLOW && run.event === 'pull_request'
            && run.status === 'completed' && run.conclusion === 'success'
            && run.head_repository?.full_name === name && run.head_branch === branch && run.head_sha === revision
            && run.pull_requests?.some(pr => pr.number === Number(number)
                && pr.base?.ref === base && pr.base.sha === parent
                && pr.head?.ref === branch && pr.head.sha === revision)) {
            yield run.id;
        }
    }
}

async function download(repo, artifact, path, limit) {
    const child = spawn('gh', ['api', `${repo}/actions/artifacts/${artifact.id}/zip`], {
        stdio: ['ignore', 'pipe', 'ignore'],
    });
    const finished = new Promise(complete => {
        child.once('error', () => complete(null));
        child.once('close', complete);
    });
    let expired = false;
    const timer = setTimeout(() => {
        expired = true;
        child.kill('SIGKILL');
    }, DOWNLOAD_SECONDS * 1000);
    let copied = 0;
    const bounded = new Transform({
        transform(chunk, _, complete) {
            copied += chunk.length;
            if (copied > limit) {
                complete(new HandoffUnavailable('compiler archive exceeds its size limit'));
            } else {
                complete(null, chunk);
            }
        },
    });
    try {
        await pipeline(child.stdout, bounded, createWriteStream(path, { mode: 0o600 }));
        if (await finished !== 0) throw new HandoffUnavailable('compiler artifact download failed');
    } catch (problem) {
        child.kill('SIGKILL');
        await finished;
        throw problem;
    } finally {
        clearTimeout(timer);
        if (expired) throw new HandoffUnavailable(`compiler artifact transfer exceeded ${DOWNLOAD_SECONDS} seconds`);
    }
}

function findArtifact(request, repo, run, name, limit) {
    const result = request(`${repo}/actions/runs/${run}/artifacts`, '-f', `name=${name}`);
    const artifact = result.artifacts.find(item => item.name === name && item.expired === false);
    if (!artifact) return;
    if (!Number.isSafeInteger(artifact.id) || artifact.id <= 0 || !Number.isSafeInteger(artifact.size_in_bytes)
        || artifact.size_in_bytes <= 0 || artifact.size_in_bytes > limit) {
        throw new HandoffUnavailable('compiler artifact metadata exceeds the download limit or is invalid');
    }
    return artifact;
}

async function unpack(workspace, kind, artifact, receipt, { fetch, repo, downloadLimit, tarLimit }) {
    const seed = kind === 'windows-stage';
    const transport = join(workspace, kind + '.zip');
    const extracted = join(workspace, kind);
    await fetch(repo, artifact, transport, downloadLimit);
    const zipBytes = statSync(transport).size;
    if (zipBytes <= 0 || zipBytes > downloadLimit) {
        throw new HandoffUnavailable('compiler archive exceeds its size limit');
    }
    try {
        execFileSync('bash', ['.github/scripts/extract-mini-compiler.sh', transport, extracted, '1024', String(tarLimit), kind], {
            stdio: 'ignore', timeout: DOWNLOAD_SECONDS * 1000,
        });
    } catch {
        throw new HandoffUnavailable('unexpected compiler handoff archive or member size');
    }
    const key = readFileSync(join(extracted, seed ? 'stage-key' : 'compiler-key'));
    if (key.some(byte => byte > 127 || byte === 0) || key.toString('ascii').trim() !== receipt) {
        throw new HandoffUnavailable('compiler receipt differs from this build');
    }
    const raw = join(extracted, seed ? 'windows-stage.tar' : 'core-cli.tar');
    return { raw, zipBytes, tarBytes: statSync(raw).size };
}

async function restoreArtifact(destination, artifact, receipt, suffix, options) {
    const workspace = mkdtempSync(join(dirname(destination), '.nupp-pr-compiler.'));
    try {
        const { raw, zipBytes, tarBytes } = await unpack(workspace, 'compiler', artifact, receipt, options);
        const stage = options.seed && await unpack(workspace, 'windows-stage', options.seed, options.windowsStageKey, options);
        requireCompilerProducer(raw, suffix, stage?.raw, options.ancestor);
        mkdirSync(destination, { recursive: true });
        if (stage) renameSync(join(workspace, 'compiler', 'compiler-key'), join(destination, 'compiler-key'));
        renameSync(raw, join(destination, 'core-cli.tar'));
        return { zipBytes: zipBytes + (stage?.zipBytes ?? 0), tarBytes: tarBytes + (stage?.tarBytes ?? 0) };
    } finally {
        rmSync(workspace, { recursive: true, force: true });
    }
}

export async function restore(name, destination, receipt, options = {}) {
    const {
        environment = process.env, request = api, findTree = currentTree, fetch = download,
        downloadLimit = MAX_DOWNLOAD, tarLimit = MAX_TAR_BYTES, windowsStageKey,
    } = options;
    const ref = QUEUE_REF.exec(environment.GITHUB_REF ?? '');
    if (environment.GITHUB_EVENT_NAME !== 'merge_group' || !ref || existsSync(join(destination, 'core-cli.tar'))) return;
    const [, base, number, parent] = ref;
    const repo = `repos/${environment.GITHUB_REPOSITORY}`;
    const tree = findTree(environment.GITHUB_SHA);
    const suffix = environment.RUNNER_OS === 'Windows' ? '.exe' : '';
    if (windowsStageKey !== undefined && (suffix !== '.exe' || environment.RUNNER_ARCH !== 'ARM64' || !windowsStageKey)) {
        throw new HandoffUnavailable('only Windows ARM64 can supply a separate seed');
    }
    const ancestor = environment.RUNNER_OS === 'Linux' && environment.NUPP_CORE_SECOND_STAGE === '0'
        && receipt.endsWith('-stage-0') && environment.NUPP_QUEUE_ANCESTOR;
    for (const run of prRuns(request, repo, base, number, parent, tree)) {
        const artifact = findArtifact(request, repo, run, name, downloadLimit);
        if (!artifact) continue;
        const seed = windowsStageKey && findArtifact(request, repo, run, 'windows-arm64-stage-one', downloadLimit);
        if (windowsStageKey && !seed) continue;
        const started = performance.now();
        const { zipBytes, tarBytes } = await restoreArtifact(destination, artifact, receipt, suffix,
            { fetch, repo, downloadLimit, tarLimit, seed, windowsStageKey, ancestor });
        const seconds = ((performance.now() - started) / 1000).toFixed(2);
        process.stdout.write(`Restored verified compiler from PR #${number} run ${run} for tree ${tree} in ${seconds}s (${zipBytes} ZIP bytes, ${tarBytes} TAR bytes).\n`);
        return;
    }
    throw new HandoffUnavailable('matching completed PR compiler archive is missing');
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
    try {
        const [name, destination, receipt, windowsStageKey] = process.argv.slice(2);
        await restore(name, resolve(destination), receipt, { windowsStageKey });
    } catch (problem) {
        const reason = problem instanceof HandoffUnavailable ? problem.message : problem.name;
        process.stdout.write(`Exact PR compiler unavailable (${reason}). Preparing the compiler normally.\n`);
    }
}
