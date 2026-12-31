import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';
import { releaseDownloads } from './release-downloads.mjs';

const workflow = readFileSync(new URL('../workflows/main.yml', import.meta.url), 'utf8')
  .replaceAll('\r\n', '\n');
const start = workflow.indexOf('          require_asset() {');
const end = workflow.indexOf('          body_file=', start);
assert.ok(start >= 0 && end > start, 'Release asset validation step must exist');
const validation = workflow.slice(start, end).replace(/^ {10}/gm, '');
const bash = process.env.VENERA_BASH || 'bash';
const packages = [
  'VeneraX-ios-9.8.7+654.ipa',
  'VeneraX-9.8.7+654.dmg',
  'VeneraX-9.8.7.apk',
  'VeneraX-9.8.7-armeabi-v7a.apk',
  'VeneraX-9.8.7-arm64-v8a.apk',
  'VeneraX-9.8.7-x86_64.apk',
  'VeneraX-9.8.7-windows.zip',
  'VeneraX-9.8.7-windows-installer.exe',
  'VeneraX-9.8.7-amd64.deb',
  'VeneraX-9.8.7-arm64.deb',
  'VeneraX-9.8.7-x86_64.rpm',
  'VeneraX-9.8.7-aarch64.rpm',
  'VeneraX-9.8.7-654-x86_64.pkg.tar.zst',
  'VeneraX-9.8.7-x86_64.AppImage',
  'VeneraX-9.8.7-aarch64.AppImage',
  'VeneraX-9.8.7+654-harmonyos-unsigned.hap',
];

test('manual download links cover exactly the required full packages', () => {
  for (const version of ['9.8.7', '9.8.7-beta.1']) {
    const body = releaseDownloads('https://github.com/Kyosee/VeneraX', `v${version}`, `${version}+654`);
    const links = [...body.matchAll(/\]\((https:[^)]+)\)/g)].map(match => new URL(match[1]));
    assert.equal(links.length, packages.length);
    assert.deepEqual(
      links.map(url => decodeURIComponent(url.pathname.split('/').at(-1))).sort(),
      packages.map(name => name.replace('9.8.7', version)).sort(),
    );
    assert.ok(links.every(url => url.pathname.startsWith(`/Kyosee/VeneraX/releases/download/v${version}/`)));
    assert.match(body, /无需手动下载/);
    assert.match(body, /cannot be installed manually/);
  }
});

for (const [scope, extensions] of [
  ['mobile', /\.(apk|hap)$/],
  ['mobile-windows', /\.(apk|hap|exe|zip)$/],
  ['android-windows-preview', /\.(apk|exe|zip)$/],
]) {
  test(`${scope} preview links match its required packages`, () => {
    const tag = scope === 'android-windows-preview' ? 'v9.8.7-beta.1' : 'mobile-9.8.7-beta.1';
    const body = releaseDownloads('https://github.com/Kyosee/VeneraX', tag, '9.8.7-beta.1+654', scope);
    const urls = [...body.matchAll(/\]\((https:[^)]+)\)/g)].map(match => new URL(match[1]));
    const assets = urls.map(url => decodeURIComponent(url.pathname.split('/').at(-1))).sort();
    assert.deepEqual(assets, packages.filter(name => extensions.test(name))
      .map(name => name.replace('9.8.7', '9.8.7-beta.1')).sort());
    assert.ok(urls.every(url => url.pathname.startsWith(`/Kyosee/VeneraX/releases/download/${tag}/`)));
  });
}

for (const scope of ['mobile-windows', 'android-windows-preview']) {
  test(`${scope} preview requires both Windows files and rejects extras`, (t) => {
    const script = readFileSync(new URL('./publish-mobile-preview.sh', import.meta.url), 'utf8');
    const check = script.replaceAll('\r\n', '\n').match(/^root="\$RUNNER_TEMP\/mobile-preview"[\s\S]*?(?=^repo_url=)/m);
    assert.ok(check);
    const directory = mkdtempSync(join(tmpdir(), 'venera-preview-'));
    t.after(() => rmSync(directory, { recursive: true, force: true }));
    const root = join(directory, 'mobile-preview');
    for (const platform of ['android', 'windows', 'harmonyos']) mkdirSync(join(root, platform), { recursive: true });
    const packageFiles = packages.filter(name => scope === 'android-windows-preview'
      ? name.endsWith('.apk') : /\.(apk|hap)$/.test(name));
    for (const file of packageFiles) {
      writeFileSync(join(root, file.endsWith('.apk') ? 'android' : 'harmonyos', file), 'package');
    }
    const validateScript = `set -euo pipefail
    fail() { echo "$*" >&2; exit 1; }
    RUNNER_TEMP=.
    PREVIEW_SCOPE=${scope}
    version=9.8.7
    app_version=9.8.7+654
    scope=\${PREVIEW_SCOPE:-mobile}
    ${check[0]}`;
    const validate = () => spawnSync(bash, ['-s'], {
      cwd: directory,
      input: validateScript,
      encoding: 'utf8',
    });
    for (const file of ['VeneraX-9.8.7-windows-installer.exe', 'VeneraX-9.8.7-windows.zip']) {
      const result = validate();
      assert.equal(result.status, 1, result.stderr);
      assert.ok(result.stderr.includes(file), result.stderr);
      writeFileSync(join(root, 'windows', file), 'package');
    }
    const complete = validate();
    assert.equal(complete.status, 0, complete.stderr);
    writeFileSync(join(root, 'harmonyos', 'unexpected.hap'), 'package');
    const extra = validate();
    assert.equal(extra.status, 1, extra.stderr);
    assert.match(extra.stderr, /Unexpected additional packages/);
  });
}

test('a new mobile draft can be used before it appears in the releases list', () => {
  const script = readFileSync(new URL('./publish-mobile-preview.sh', import.meta.url), 'utf8')
    .replaceAll('\r\n', '\n');
  const setup = script.match(/^api="repos\/\$GITHUB_REPOSITORY"[\s\S]*?(?=^read_release\(\))/m);
  assert.ok(setup, 'Mobile draft setup must exist');
  const draftScript = `set -euo pipefail
    root=. tag=mobile-1.0.0-beta.1 body_file=notes.md title='v1.0.0 Beta 1 (Android & HarmonyOS)'
    GITHUB_REPOSITORY=test/app GITHUB_SHA=abc123
    fail() { echo "$*" >&2; exit 1; }
    gh() {
      case "$*" in
        *'/releases?per_page='*) ;; # The list has not indexed the new draft yet.
        *'/git/matching-refs/'*) echo "refs/tags/$tag" ;;
        *'/commits/refs/tags/'*) echo "$GITHUB_SHA" ;;
        *'POST repos/test/app/releases '*"name=$title"*) echo 314 ;;
        'release create '*) echo "https://example.com/draft" ;;
        *) fail "Unexpected request: $*" ;;
      esac
    }
    ${setup[0]}
    [[ "$id" == 314 ]]`;
  const result = spawnSync(bash, ['-s'], { input: draftScript, encoding: 'utf8' });
  assert.ifError(result.error);
  assert.equal(result.status, 0, result.stdout + result.stderr);
});

test('prerelease titles describe only platforms with an installable package', () => {
  const script = fileURLToPath(new URL('./prerelease-title.mjs', import.meta.url));
  for (const [version, files, expected] of [
    ['3.0.2-beta.2', ['a.hap', 'one.apk', 'two.apk'], 'v3.0.2 Beta 2 (Android & HarmonyOS)'],
    ['3.0.2-beta.3', ['a.hap', 'one.apk', 'installer.exe', 'portable.zip'], 'v3.0.2 Beta 3 (Android, HarmonyOS & Windows)'],
    ['3.0.4-beta.1', ['one.apk', 'installer.exe', 'portable.zip'], 'v3.0.4 Beta 1 (Android & Windows)'],
    ['3.0.8-beta.1', ['VeneraX-3.0.8-beta.1-x86_64.rpm'], 'v3.0.8 Beta 1 (Linux)'],
    ['2.3.12-test.1', ['device.hap', 'HarmonyOS-TESTING.md'], 'v2.3.12 Test 1 (HarmonyOS)'],
    ['9.8.7-rc.10', packages, 'v9.8.7 RC 10 (Android, HarmonyOS, iOS, Windows, macOS & Linux)'],
  ]) {
    const result = spawnSync(process.execPath, [script, version, ...files], { encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.stdout.trim(), expected);
  }
});

function validate(t, { missing, empty, extra } = {}) {
  const directory = mkdtempSync(join(tmpdir(), 'venera-release-assets-'));
  t.after(() => {
    assert.equal(dirname(resolve(directory)), resolve(tmpdir()));
    rmSync(directory, { recursive: true, force: true });
  });
  mkdirSync(join(directory, 'release-assets'));
  for (const filename of packages) {
    if (filename !== missing) {
      writeFileSync(join(directory, 'release-assets', filename), filename === empty ? '' : 'package');
    }
  }
  writeFileSync(join(directory, 'release-assets', 'VeneraX-debug-9.8.7-654-x86_64.pkg.tar.zst'), 'debug symbols');
  if (extra) writeFileSync(join(directory, 'release-assets', extra), 'unexpected');
  const validationScript = `set -euo pipefail
app_version=9.8.7+654
version=9.8.7
${validation}`;
  const result = spawnSync(bash, ['-s'], {
    cwd: directory,
    input: validationScript,
    encoding: 'utf8',
  });
  assert.ifError(result.error);
  return result;
}

test('accepts a complete set of release packages', (t) => {
  const result = validate(t);
  assert.equal(result.status, 0, result.stdout + result.stderr);
});

for (const filename of packages) {
  test(`rejects a release missing ${filename}`, (t) => {
    const result = validate(t, { missing: filename });
    assert.equal(result.status, 1, `Missing ${filename} was accepted: ${result.stdout}${result.stderr}`);
    assert.match(result.stdout, /Missing/);
  });
}

test('rejects an empty release package', (t) => {
  const result = validate(t, { empty: 'VeneraX-9.8.7.apk' });
  assert.equal(result.status, 1, result.stdout + result.stderr);
  assert.match(result.stdout, /Empty release asset/);
});

test('rejects a transaction-only RPM fixture in release assets', (t) => {
  const result = validate(t, { extra: 'venera-upgrade-fixture.rpm' });
  assert.equal(result.status, 1);
  assert.match(result.stdout, /Unexpected RPM asset/);
});
