// These synthetic artifacts test provisioning only; none is loaded as a library.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import {fileURLToPath} from 'node:url';
import {spawn, spawnSync} from 'node:child_process';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const digest = file => crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
const shellPath = file => file.replaceAll('\\', '/');
const nativePath = file => {
  if (process.platform !== 'win32') return file;
  // MSYS mount aliases such as /tmp are not necessarily drive-root paths.
  const result = spawnSync('cygpath', ['-w', file], {encoding: 'utf8'});
  assert.equal(result.status, 0, result.stderr);
  return result.stdout.trim();
};
function fixture(t) {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'nupp-c-library-pins-'));
  t.after(() => fs.rmSync(directory, {recursive: true, force: true}));
  const write = (name, text, mode) => {
    const file = path.join(directory, name);
    fs.mkdirSync(path.dirname(file), {recursive: true});
    fs.writeFileSync(file, text, mode ? {mode} : undefined);
  };
  for (const name of ['scripts/native-libraries', 'scripts/host-machine', 'scripts/lock-owner', 'scripts/c-libraries/zlib.sh']) {
    write(name, fs.readFileSync(path.join(root, name)));
  }
  write('scripts/c-libraries/libcurl.sh', '# unrelated recipe\n');
  write('notices/zlib-LICENSE.txt', 'test notice\n');
  write('source/zlib-1.4/LICENSE', 'test notice\n');
  fs.mkdirSync(path.join(directory, 'archives'));
  // Relative archive names avoid GNU tar interpreting a Windows drive as a
  // remote host; cwd is a native process argument rather than shell text.
  const result = spawnSync('tar', ['-czf', 'archives/zlib-1.4.tar.gz', '-C', 'source', 'zlib-1.4'], {cwd: directory, encoding: 'utf8'});
  assert.equal(result.status, 0, result.stderr);
  write('scripts/toolchain.pins', `ZLIB_VERSION=1.4\nZLIB_SHA256=${digest(path.join(directory, 'archives/zlib-1.4.tar.gz'))}\nZLIB_URL=https://invalid.example/zlib.tar.gz\n`);
  write('tools/uname', '#!/bin/sh\ncase "$1" in -s) echo Linux ;; -m) echo x86_64 ;; *) exit 1 ;; esac\n', 0o755);
  write('tools/cc', '#!/bin/sh\necho test-compiler-1\n', 0o755);
  write('tools/cmake', `#!/bin/sh
if [ "$1" = --version ]; then echo test-cmake-1; exit; fi
echo "$*" >> "$TEST_BUILD_CALLS"
case "$1" in
  -S)
    for option in "$@"; do
      case "$option" in -DCMAKE_INSTALL_PREFIX=*) install=\${option#*=} ;; esac
    done
    mkdir -p "$install/include" "$install/lib"
    echo 'test header, never compiled' > "$install/include/zlib.h"
    echo 'test library, never loaded' > "$install/lib/libz.so"
    ;;
esac
`, 0o755);
  const env = {...process.env, PATH: path.join(directory, 'tools') + path.delimiter + process.env.PATH,
    NUPP_CC: shellPath(path.join(directory, 'tools/cc')), NUPP_TOOLCHAIN_DIR: shellPath(path.join(directory, 'cache')),
    NUPP_HOST_SOURCE_DIR: shellPath(path.join(directory, 'archives')), NUPP_HOST_OFFLINE: '1',
    NUPP_NATIVE_TARGET: 'x86_64-unknown-linux-gnu', TEST_BUILD_CALLS: shellPath(path.join(directory, 'calls'))};
  const args = [shellPath(path.join(directory, 'scripts/native-libraries')), 'zlib'];
  const run = (extra = {}) => spawnSync('sh', args, {env: {...env, ...extra}, encoding: 'utf8'});
  const success = result => {assert.equal(result.status, 0, result.stderr); return nativePath(result.stdout.trim());};
  return {directory, write, env, args, run, success};
}

test('Linux compiler builders restore the C archive for their own architecture', () => {
  const workflow = file => fs.readFileSync(path.join(root, '.github', file), 'utf8').replaceAll('\r\n', '\n');
  const prepare = workflow('actions/prepare/action.yml');
  const restore = workflow('actions/restore-c-libraries/action.yml');
  const producer = workflow('workflows/c-libraries.yml');
  const step = prepare.split('- name: Restore the pinned C libraries for the Linux build')[1]?.split('\n    - ')[0];
  assert.ok(step, 'the compiler builder needs the library cache before the first build');
  assert.ok(prepare.indexOf(step) < prepare.indexOf('- name: Validate the restored compiler'));
  assert.match(step, /runner.os == 'Linux' && inputs.save == 'true'/);
  assert.match(step, /steps.unpack-compiler.outputs.restored != 'true'/);
  assert.match(step, /steps.corecli.outputs.cache-hit != 'true'/);
  assert.match(step, /uses: \.\/.github\/actions\/restore-c-libraries/);
  const target = "${{ runner.arch == 'ARM64' && 'aarch64' || 'x86_64' }}-unknown-linux-gnu";
  const key = producer.match(/key: (c-libraries-\$\{\{ matrix.target \}\}-[^\n]+)/)[1];
  const linux = restore.split('- name: Restore the pinned Windows')[0].replace(/\s+/g, ' ');
  assert.ok(linux.includes(key.replace('${{ matrix.target }}', target)));
  assert.ok(linux.includes('restore-keys: c-libraries-' + target + '-'));
});

test('the compiler reuses matching pinned libraries and rebuilds after a toolchain change', t => {
  const f = fixture(t);
  const installed = f.success(f.run());
  const source = path.join(f.directory, '.nupp-c-library-cache');
  const target = path.join(f.directory, '.nupp-cache', 'toolchain');
  const action = fs.readFileSync(path.join(root, '.github/actions/restore-c-libraries/action.yml'), 'utf8').replaceAll('\r\n', '\n');
  const script = action.match(/- name: Place the pinned C libraries\n +shell: bash\n +run: \|\n((?: +[^\n]+\n)+)/)[1];
  function place() {
    const result = spawnSync('bash', ['-e', '-o', 'pipefail'], {input: script, cwd: f.directory, encoding: 'utf8'});
    assert.equal(result.status, 0, result.stderr);
    return result.stdout;
  }
  assert.equal(place(), '');
  fs.renameSync(f.env.NUPP_TOOLCHAIN_DIR, source);
  f.write('.nupp-c-library-cache/c-libraries/zlib/busy.lock/owner', 'other job');
  f.write('.nupp-c-library-cache/c-libraries/zlib/existing/owner', 'old');
  f.write('.nupp-cache/toolchain/c-libraries/zlib/existing/owner', 'current');
  assert.match(place(), /placed zlib\//);
  assert.equal(place(), '');
  assert.equal(fs.existsSync(path.join(target, 'c-libraries/zlib/busy.lock')), false);
  assert.equal(fs.readFileSync(path.join(target, 'c-libraries/zlib/existing/owner'), 'utf8'), 'current');
  const calls = () => fs.readFileSync(f.env.TEST_BUILD_CALLS, 'utf8');
  const cold = calls();
  const env = {NUPP_TOOLCHAIN_DIR: shellPath(target)};
  const warm = f.success(f.run(env));
  assert.equal(path.basename(warm), path.basename(installed));
  assert.equal(calls(), cold);
  f.write('tools/cc', '#!/bin/sh\necho test-compiler-2\n', 0o755);
  assert.notEqual(f.success(f.run(env)), warm);
  assert.notEqual(calls(), cold);
});

test('Linux ARM64 selects Clang for zstd without changing other libraries or explicit compilers', t => {
  const f = fixture(t);
  for (const name of ['lib/header', 'build/cmake/CMakeLists.txt', 'build/VS2010/libzstd-dll/libzstd-dll.rc', 'LICENSE']) {
    f.write('source/zstd-fixture/' + name, 'test notice\n');
  }
  const archive = 'archives/zstd-fixture.tar.gz';
  const packed = spawnSync('tar', ['-czf', archive, '-C', 'source', 'zstd-fixture'], {cwd: f.directory, encoding: 'utf8'});
  assert.equal(packed.status, 0, packed.stderr);
  fs.appendFileSync(path.join(f.directory, 'scripts/toolchain.pins'),
    `ZSTD_VERSION=fixture\nZSTD_SHA256=${digest(path.join(f.directory, archive))}\nZSTD_URL=https://invalid.example/zstd.tar.gz\n`);
  f.write('scripts/c-libraries/zstd.sh', fs.readFileSync(path.join(root, 'scripts/c-libraries/zstd.sh')));
  f.write('notices/zstd-LICENSE.txt', 'test notice\n');
  f.write('tools/uname', '#!/bin/sh\ncase "$1" in -s) echo Linux ;; -m) echo aarch64 ;; esac\n', 0o755);
  f.write('tools/clang', '#!/bin/sh\necho clang-1\n', 0o755);
  const arm = {NUPP_NATIVE_TARGET: 'aarch64-unknown-linux-gnu', NUPP_CC: ''};
  f.args.push('zstd');
  const both = f.run(arm);
  assert.equal(both.status, 0, both.stderr);
  const commands = fs.readFileSync(f.env.TEST_BUILD_CALLS, 'utf8').split('\n').filter(line => line.startsWith('-S '));
  assert.equal(commands.length, 2);
  assert.match(commands[0], /-DCMAKE_C_COMPILER=cc /);
  assert.match(commands[1], /-DCMAKE_C_COMPILER=clang /);
  f.args.splice(1, 1);
  const prefix = f.success(f.run(arm));
  assert.equal(prefix, nativePath(both.stdout.trim().split('\n').pop()));
  assert.notEqual(f.success(f.run({...arm, NUPP_CC: 'cc'})), prefix);
  f.write('tools/clang', '#!/bin/sh\necho clang-2\n', 0o755);
  assert.notEqual(f.success(f.run(arm)), prefix);
});

test('verified cold and offline warm reuse performs no build', t => {
  const f = fixture(t), prefix = f.success(f.run());
  const calls = fs.readFileSync(f.env.TEST_BUILD_CALLS, 'utf8');
  assert.match(calls, /--build/);
  fs.rmSync(f.env.NUPP_HOST_SOURCE_DIR, {recursive: true});
  assert.equal(f.success(f.run()), prefix);
  assert.equal(fs.readFileSync(f.env.TEST_BUILD_CALLS, 'utf8'), calls);
});
test('wrong source digest is refused before configure', t => {
  const f = fixture(t);
  fs.writeFileSync(path.join(f.env.NUPP_HOST_SOURCE_DIR, 'zlib-1.4.tar.gz'), 'corrupt');
  const result = f.run();
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /digest/);
  assert.equal(fs.existsSync(f.env.TEST_BUILD_CALLS), false);
});
test('corrupt cached header or truncated file manifest is refused', t => {
  for (const corrupt of ['include/zlib.h', 'files.sha256']) {
    const f = fixture(t), prefix = f.success(f.run());
    fs.writeFileSync(path.join(prefix, corrupt), '');
    const result = f.run();
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /corrupt cache/);
  }
});
test('an unrelated dependency recipe does not invalidate the artifact', t => {
  const f = fixture(t), prefix = f.success(f.run());
  f.write('scripts/c-libraries/libcurl.sh', '# changed unrelated recipe\n');
  assert.equal(f.success(f.run()), prefix);
});
test('Markdown extension and notice bytes participate in the shared artifact key', t => {
  const f = fixture(t);
  f.write('source/cmark-gfm-fixture/COPYING', 'test notice\n');
  const archive = 'archives/cmark-gfm-fixture.tar.gz';
  const packed = spawnSync('tar', ['-czf', archive, '-C', 'source', 'cmark-gfm-fixture'], {cwd: f.directory, encoding: 'utf8'});
  assert.equal(packed.status, 0, packed.stderr);
  f.write('scripts/toolchain.pins', `CMARK_REV=fixture\nCMARK_SHA256=${digest(path.join(f.directory, archive))}\nCMARK_URL=https://invalid.example/cmark.tar.gz\n`);
  f.write('scripts/c-libraries/cmark.sh', `cmake -S "$source" -B "$staged/build" -DCMAKE_INSTALL_PREFIX="$install"
cmake --build "$staged/build"
license="$source/COPYING"
`);
  f.write('notices/cmark-gfm-LICENSE.txt', 'test notice\n');
  f.write('native/markdown/definitionlist.c', 'synthetic extension version 1\n');
  f.args[1] = 'cmark';
  const prefix = f.success(f.run());
  assert.equal(f.success(f.run()), prefix);
  f.write('native/markdown/definitionlist.c', 'synthetic extension version 2\n');
  assert.notEqual(f.success(f.run()), prefix);
  f.write('notices/cmark-gfm-LICENSE.txt', 'wrong notice\n');
  const refused = f.run();
  assert.notEqual(refused.status, 0);
  assert.match(refused.stderr, /notice differs/);
});
test('libyaml build, probe and notice bytes participate in its artifact key', t => {
  const f = fixture(t);
  f.write('source/yaml-0.0.1/License', 'test notice\n');
  const archive = 'archives/yaml-0.0.1.tar.gz';
  const packed = spawnSync('tar', ['-czf', archive, '-C', 'source', 'yaml-0.0.1'], {cwd: f.directory, encoding: 'utf8'});
  assert.equal(packed.status, 0, packed.stderr);
  f.write('scripts/toolchain.pins', `LIBYAML_VERSION=0.0.1\nLIBYAML_SHA256=${digest(path.join(f.directory, archive))}\nLIBYAML_URL=https://invalid.example/yaml.tar.gz\n`);
  f.write('scripts/c-libraries/libyaml.sh', `cmake -S "$source" -B "$staged/build" -DCMAKE_INSTALL_PREFIX="$install"
license="$source/License"
`);
  f.write('notices/libyaml-LICENSE.txt', 'test notice\n');
  f.write('native/yaml/CMakeLists.txt', 'synthetic build version 1\n');
  f.write('scripts/c-libraries/libyamlprobe.c', 'synthetic probe version 1\n');
  f.args[1] = 'libyaml';
  const prefix = f.success(f.run());
  assert.equal(f.success(f.run()), prefix);
  f.write('native/yaml/CMakeLists.txt', 'synthetic build version 2\n');
  const rebuilt = f.success(f.run());
  assert.notEqual(rebuilt, prefix);
  f.write('scripts/c-libraries/libyamlprobe.c', 'synthetic probe version 2\n');
  assert.notEqual(f.success(f.run()), rebuilt);
  f.write('notices/libyaml-LICENSE.txt', 'wrong notice\n');
  const refused = f.run();
  assert.notEqual(refused.status, 0);
  assert.match(refused.stderr, /notice differs/);
});
test('SQLite\'s build file and notice participate in its artifact key', t => {
  const f = fixture(t);
  const blessing = '** The author disclaims copyright to this source code.  In place of\n' +
    '** a legal notice, here is a blessing:\n**\n**    May you do good and not evil.\n' +
    '**    May you find forgiveness for yourself and forgive others.\n' +
    '**    May you share freely, never taking more than you give.\n';
  f.write('source/sqlite-autoconf-fixture/sqlite3.c', `/* amalgamation */\n/*\n${blessing}**\n*/\n`);
  const archive = 'archives/sqlite-autoconf-fixture.tar.gz';
  const packed = spawnSync('tar', ['-czf', archive, '-C', 'source', 'sqlite-autoconf-fixture'], {cwd: f.directory, encoding: 'utf8'});
  assert.equal(packed.status, 0, packed.stderr);
  f.write('scripts/toolchain.pins', `SQLITE_VERSION=fixture\nSQLITE_SHA256=${digest(path.join(f.directory, archive))}\n` +
    'SQLITE_URL=https://invalid.example/2026/sqlite-autoconf-fixture.tar.gz\n');
  f.write('scripts/c-libraries/sqlite.sh', fs.readFileSync(path.join(root, 'scripts/c-libraries/sqlite.sh')));
  f.write('notices/sqlite-PUBLIC-DOMAIN.txt', blessing);
  f.write('native/sqlite/CMakeLists.txt', 'synthetic build file version 1\n');
  f.args[1] = 'sqlite';
  const prefix = f.success(f.run());
  assert.equal(fs.readFileSync(path.join(prefix, 'notices/sqlite-PUBLIC-DOMAIN.txt'), 'utf8'), blessing);
  assert.equal(f.success(f.run()), prefix);
  f.write('native/sqlite/CMakeLists.txt', 'synthetic build file version 2\n');
  assert.notEqual(f.success(f.run()), prefix);
  f.write('notices/sqlite-PUBLIC-DOMAIN.txt', 'wrong notice\n');
  const refused = f.run();
  assert.notEqual(refused.status, 0);
  assert.match(refused.stderr, /notice differs/);
});
test('a redirected loader alias is refused',{skip: process.platform === 'win32'}, t => {
  const f = fixture(t);
  const tool = fs.readFileSync(path.join(f.directory, 'tools/cmake'), 'utf8');
  f.write('tools/cmake', tool.replace("echo 'test library, never loaded' > \"$install/lib/libz.so\"",
    "echo 'test library, never loaded' > \"$install/lib/libz.so.1\"\n    ln -s libz.so.1 \"$install/lib/libz.so\""), 0o755);
  const prefix = f.success(f.run());
  f.write('foreign.so', 'unverified bytes');
  fs.unlinkSync(path.join(prefix, 'lib/libz.so'));
  fs.symlinkSync(path.join(f.directory, 'foreign.so'), path.join(prefix, 'lib/libz.so'));
  const result = f.run();
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /corrupt cache/);
});
test('a launcher environment is not a build input', {skip: process.platform === 'win32'}, t => {
  const f = fixture(t);
  // An Apple host, as Xcode's python3 runs a child there: it names the SDK
  // xcrun selects anyway and adds /usr/local search paths.
  const sdk = shellPath(path.join(f.directory, 'sdk/MacOSX.sdk'));
  f.write('sdk/MacOSX.sdk/SDKSettings.json', '{}\n');
  f.write('tools/uname', '#!/bin/sh\ncase "$1" in -s) echo Darwin ;; -m) echo arm64 ;; *) exit 1 ;; esac\n', 0o755);
  f.write('tools/xcrun', `#!/bin/sh
if [ "$1" = --sdk ]; then
  [ "$2" = macosx ] || exit 1
  shift 2
fi
case "$1" in
  --find) [ "$2" = clang ] && echo '${f.env.NUPP_CC}' ;;
  --show-sdk-path) echo '${sdk}' ;;
  --show-sdk-version) echo 1.0 ;;
  *) exit 1 ;;
esac
`, 0o755);
  f.write('tools/install_name_tool', '#!/bin/sh\nexit 0\n', 0o755);
  f.write('tools/otool', '#!/bin/sh\necho "$2:"\n', 0o755);
  const tool = fs.readFileSync(path.join(f.directory, 'tools/cmake'), 'utf8');
  f.write('tools/cmake', tool.replace('echo "$*" >> "$TEST_BUILD_CALLS"',
    'echo "$* CPATH=${CPATH:-} LIBRARY_PATH=${LIBRARY_PATH:-} SDKROOT=$SDKROOT MACOSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET" >> "$TEST_BUILD_CALLS"')
    .replace('> "$install/lib/libz.so"', '> "$install/lib/libz.dylib"'), 0o755);
  const apple = {NUPP_NATIVE_TARGET: 'aarch64-apple-darwin', NUPP_CC: '', SDKROOT: '', MACOSX_DEPLOYMENT_TARGET: ''};
  const prefix = f.success(f.run(apple));
  const launched = f.success(f.run({...apple, NUPP_CC: f.env.NUPP_CC, SDKROOT: sdk, MACOSX_DEPLOYMENT_TARGET: '11.0',
    CPATH: '/usr/local/include', LIBRARY_PATH: '/usr/local/lib'}));
  assert.equal(launched, prefix, 'the same pin provisioned under a launcher took another key');
  const calls = fs.readFileSync(f.env.TEST_BUILD_CALLS, 'utf8');
  assert.doesNotMatch(calls, /CPATH=\/usr\/local/);
  assert.ok(calls.includes(`SDKROOT=${sdk} MACOSX_DEPLOYMENT_TARGET=11.0`));
  f.write('sdk/Other.sdk/SDKSettings.json', '{}\n');
  assert.notEqual(f.success(f.run({...apple, SDKROOT: shellPath(path.join(f.directory, 'sdk/Other.sdk'))})), prefix,
    'another SDK is another build');
});
test('target mismatch and invalid offline flags fail before a build', t => {
  const f = fixture(t);
  assert.match(f.run({NUPP_NATIVE_TARGET: 'aarch64-apple-darwin'}).stderr, /refusing host output/);
  assert.match(f.run({NUPP_HOST_OFFLINE: 'sometimes'}).stderr, /invalid NUPP_HOST_OFFLINE/);
  assert.equal(fs.existsSync(f.env.TEST_BUILD_CALLS), false);
});
test('MSVC linker takes precedence over the shell linker', t => {
  const f = fixture(t);
  f.write('tools/uname', '#!/bin/sh\ncase "$1" in -s) echo MINGW64_NT ;; -m) echo x86_64 ;; *) exit 1 ;; esac\n', 0o755);
  if (process.platform !== 'win32') {
    f.write('tools/cygpath', '#!/bin/sh\nprintf "%s\\n" "$2"\n', 0o755);
  }
  f.write('tools/link.exe', 'shell linker\n', 0o755);
  f.write('selected SDK/link.exe', 'MSVC linker\n', 0o755);
  const cmake = fs.readFileSync(path.join(f.directory, 'tools/cmake'), 'utf8');
  f.write('tools/cmake', cmake.replace('case "$1" in',
    'if [ "$1" = -G ]; then shift 2; fi\ncat "$(command -v link.exe)" > "$TEST_LINKER"\ncase "$1" in'), 0o755);
  const linker = path.join(f.directory, 'linker');
  f.success(f.run({NUPP_NATIVE_TARGET: 'x86_64-pc-windows-msvc',
    NUPP_NATIVE_MSVC_BIN: shellPath(path.join(f.directory, 'selected SDK')),
    NUPP_NATIVE_PERL_BIN: '', TEST_LINKER: shellPath(linker)}));
  assert.equal(fs.readFileSync(linker, 'utf8').trim(), 'MSVC linker');
});
test('concurrent producers publish one complete artifact', async t => {
  const f = fixture(t);
  const cmake = fs.readFileSync(path.join(f.directory, 'tools/cmake'), 'utf8');
  f.write('tools/cmake', cmake.replace('case "$1" in', 'if [ "$1" = --build ]; then sleep 5; fi\ncase "$1" in'), 0o755);
  const run = () => new Promise((resolve, reject) => {
    const child = spawn('sh', f.args, {env: f.env});
    let stdout = '', stderr = '';
    child.stdout.on('data', chunk => {stdout += chunk;});
    child.stderr.on('data', chunk => {stderr += chunk;});
    child.on('error', reject);
    child.on('close', status => resolve({status, stdout, stderr}));
  });
  const prefixes = await Promise.all([run(), run(), run()]);
  assert.equal(new Set(prefixes.map(result => f.success(result))).size, 1);
  assert(prefixes.some(result => /waiting for zlib, which pid \d+ is building/.test(result.stderr)));
  const calls = fs.readFileSync(f.env.TEST_BUILD_CALLS, 'utf8').split('\n');
  assert.equal(calls.filter(line => line.startsWith('--build ')).length, 1);
});

test('an abandoned lock refuses without publishing an artifact', t => {
  const f = fixture(t), prefix = f.success(f.run());
  const calls = fs.readFileSync(f.env.TEST_BUILD_CALLS, 'utf8');
  fs.rmSync(prefix, {recursive: true});
  fs.mkdirSync(prefix + '.lock');
  fs.writeFileSync(path.join(prefix + '.lock', 'pid'), 'invalid\n');
  const result = f.run();
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /abandoned zlib build lock/);
  assert.equal(fs.existsSync(prefix), false);
  assert.equal(fs.readFileSync(f.env.TEST_BUILD_CALLS, 'utf8'), calls);
});
