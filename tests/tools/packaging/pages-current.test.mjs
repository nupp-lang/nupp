import test from 'node:test';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

const ROOT = fileURLToPath(new URL('../../../', import.meta.url));

test('A build deploys unless the site shows its revision or a newer one, and a failed lookup cannot authorize deployment', t => {
  const repo = mkdtempSync(path.join(tmpdir(), 'nupp-pages-current-'));
  t.after(() => rmSync(repo, {recursive: true, force: true}));
  const bin = path.join(repo, 'fake-bin');
  mkdirSync(bin);
  const script = path.join(ROOT, '.github/scripts/pages-current.sh');
  writeFileSync(path.join(bin, 'gh'), [
    '#!/bin/sh',
    'case "$2" in',
    '*/git/ref/heads/main) [ "$FAIL_LOOKUP" != main ] || exit 1; printf "%s\\n" "$CURRENT_MAIN" ;;',
    '*/deployments\\?*) [ "$FAIL_LOOKUP" != shown ] || exit 1; printf "%s\\n" "$SHOWN" ;;',
    '*/compare/*) [ "$FAIL_LOOKUP" != order ] || exit 1; printf "%s\\n" "$ORDER" ;;',
    '*) exit 1 ;;',
    'esac',
    '',
  ].join('\n'));
  chmodSync(path.join(bin, 'gh'), 0o755);
  const output = path.join(repo, 'output');
  const sha = 'a'.repeat(40);
  const other = 'b'.repeat(40);
  const env = {...process.env, PATH: bin + path.delimiter + process.env.PATH,
    GITHUB_OUTPUT: output, GITHUB_REPOSITORY: 'fixture/repo', GITHUB_SHA: sha};
  for (const [CURRENT_MAIN, SHOWN, ORDER, expected] of [
    [sha, other, 'behind', 'true'],
    [other, '', 'ahead', 'true'],
    [other, 'c'.repeat(40), 'ahead', 'true'],
    [other, sha, 'identical', 'false'],
    [other, 'c'.repeat(40), 'behind', 'false'],
    [other, 'c'.repeat(40), 'diverged', 'false'],
  ]) {
    writeFileSync(output, '');
    execFileSync('sh', [script], {env: {...env, CURRENT_MAIN, SHOWN, ORDER}});
    assert.equal(readFileSync(output, 'utf8'), `deploy=${expected}\n`);
  }
  for (const FAIL_LOOKUP of ['main', 'shown', 'order']) {
    writeFileSync(output, '');
    assert.throws(() => execFileSync('sh', [script],
      {env: {...env, CURRENT_MAIN: other, SHOWN: 'c'.repeat(40), ORDER: 'ahead', FAIL_LOOKUP}, stdio: 'pipe'}));
    assert.equal(readFileSync(output, 'utf8'), '');
  }
});

test('A push does not cancel the build before it', () => {
  const workflow = readFileSync(path.join(ROOT, '.github/workflows/pages.yml'), 'utf8').replaceAll('\r\n', '\n');
  const build = workflow.split('\n  build:\n')[1].split('\n  deploy:\n')[0];
  assert.match(build, /group: pages-build-[^\n]*\n(?: +#[^\n]*\n)* +cancel-in-progress: false\n/);
});

test('The main push saves the Linux x64 compiler for later builds', () => {
  const workflow = readFileSync(path.join(ROOT, '.github/workflows/pages.yml'), 'utf8').replaceAll('\r\n', '\n');
  const build = workflow.split('\n  build:\n')[1].split('\n  deploy:\n')[0];
  assert.match(build, /runs-on: ubuntu-24\.04\n/);
  assert.match(build, /\n      actions: read\n/);
  const prepare = build.split('uses: ./.github/actions/prepare\n')[1].split('\n      - name:')[0];
  assert.match(prepare, /save: "true"/);
});

test('The guard runs in a job that records no deployment of its own', () => {
  const workflow = readFileSync(path.join(ROOT, '.github/workflows/pages.yml'), 'utf8').replaceAll('\r\n', '\n');
  const guard = workflow.split('\n  current:\n')[1].split('\n  deploy:\n')[0];
  assert.match(guard, /run: \.github\/scripts\/pages-current\.sh\n/);
  assert.doesNotMatch(guard, /\n    environment:/);
  const deploy = workflow.split('\n  deploy:\n')[1];
  assert.match(deploy, /\n    needs: current\n    if: needs\.current\.outputs\.deploy == 'true'\n/);
  assert.doesNotMatch(deploy, /pages-current\.sh/);
});
