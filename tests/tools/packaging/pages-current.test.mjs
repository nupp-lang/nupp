import test from 'node:test';
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

const ROOT = fileURLToPath(new URL('../../../', import.meta.url));

test('Only current main can deploy and a failed lookup cannot authorize deployment', t => {
  const repo = mkdtempSync(path.join(tmpdir(), 'nupp-pages-current-'));
  t.after(() => rmSync(repo, {recursive: true, force: true}));
  const bin = path.join(repo, 'fake-bin');
  mkdirSync(bin);
  const script = path.join(ROOT, '.github/scripts/pages-current.sh');
  writeFileSync(path.join(bin, 'gh'), '#!/bin/sh\n[ "$FAIL_LOOKUP" != 1 ] || exit 1\nprintf "%s\\n" "$CURRENT_MAIN"\n');
  chmodSync(path.join(bin, 'gh'), 0o755);
  const output = path.join(repo, 'output');
  const env = {...process.env, PATH: bin + path.delimiter + process.env.PATH,
    GITHUB_OUTPUT: output, GITHUB_REPOSITORY: 'fixture/repo', GITHUB_SHA: 'a'.repeat(40)};
  for (const [head, expected] of [['a'.repeat(40), 'true'], ['b'.repeat(40), 'false']]) {
    writeFileSync(output, '');
    execFileSync('sh', [script], {env: {...env, CURRENT_MAIN: head}});
    assert.equal(readFileSync(output, 'utf8'), `deploy=${expected}\n`);
  }
  writeFileSync(output, '');
  assert.throws(() => execFileSync('sh', [script], {env: {...env, FAIL_LOOKUP: '1'}}));
  assert.equal(readFileSync(output, 'utf8'), '');
});

test('The main push can restore the queued Linux x64 compiler and save it for branches', () => {
  const workflow = readFileSync(path.join(ROOT, '.github/workflows/pages.yml'), 'utf8').replaceAll('\r\n', '\n');
  const build = workflow.split('\n  build:\n')[1].split('\n  deploy:\n')[0];
  assert.match(build, /runs-on: ubuntu-24\.04\n/);
  assert.match(build, /\n      actions: read\n/);
  const prepare = build.split('uses: ./.github/actions/prepare\n')[1].split('\n      - name:')[0];
  assert.ok(prepare.includes("NUPP_CI_COMPILER_HANDOFF: ${{ github.event_name == 'push' }}"));
  assert.match(prepare, /save: "true"/);
});
