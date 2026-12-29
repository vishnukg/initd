// bootstrap.sh picks the platform bootstrap: the one named on the command
// line, or the one this machine's OS maps to. The real dispatcher runs in a
// scratch root whose platform scripts only record that they ran, with uname and
// os-release faked, so every platform can be exercised from any host.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../..', import.meta.url));

function fixture(t, uname, osId = '') {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-dispatch-'));
    t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
    const bin = path.join(dir, 'bin');
    fs.mkdirSync(bin);
    fs.writeFileSync(path.join(bin, 'uname'), `#!/bin/sh\necho ${uname}\n`, { mode: 0o755 });
    fs.copyFileSync(path.join(root, 'bootstrap.sh'), path.join(dir, 'bootstrap.sh'));
    fs.copyFileSync(path.join(root, 'update.sh'), path.join(dir, 'update.sh'));
    for (const platform of ['macos', 'linux', 'vm']) {
        fs.mkdirSync(path.join(dir, platform));
        fs.writeFileSync(path.join(dir, platform, 'bootstrap.sh'),
            `#!/bin/sh\necho "ran ${platform} $# $*"\n`, { mode: 0o755 });
    }
    const osRelease = path.join(dir, 'os-release');
    if (osId) fs.writeFileSync(osRelease, `NAME="Some Linux"\nID=${osId}\n`);
    const invoke = (script, args) => spawnSync('bash', [path.join(dir, script), ...args], {
        env: { PATH: `${bin}:/usr/bin:/bin`, INITD_OS_RELEASE: osRelease }, encoding: 'utf8', timeout: 10000,
    });
    const run = (...args) => invoke('bootstrap.sh', args);
    run.update = (...args) => invoke('update.sh', args);
    return run;
}

for (const [uname, osId, args, expected] of [
    ['Darwin', '', [], 'macos 0'],
    ['Linux', 'fedora', [], 'linux 0'],
    ['Linux', 'ubuntu', [], 'vm 0'],
    ['Darwin', '', ['macos'], 'macos 0'],
    ['Darwin', '', ['mac'], 'macos 0'],
    ['Linux', 'fedora', ['linux'], 'linux 0'],
    ['Linux', 'ubuntu', ['vm'], 'vm 0'],
    // A name wins over detection: the platform's own guard then refuses it.
    ['Linux', 'ubuntu', ['linux'], 'linux 0'],
    // Everything after the platform is the platform bootstrap's to check.
    ['Darwin', '', ['macos', 'work'], 'macos 1 work'],
    ['Darwin', '', ['work'], 'macos 1 work'],
    ['Linux', 'ubuntu', ['--help'], 'vm 1 --help'],
    ['Darwin', '', ['macos', 'a b', 'c'], 'macos 2 a b c'],
]) {
    test(`${osId || uname}: bootstrap.sh ${args.join(' ')} runs ${expected}`, t => {
        // Arrange
        const run = fixture(t, uname, osId);

        // Act
        const result = run(...args);

        // Assert
        assert.equal(result.status, 0, result.stderr);
        assert.equal(result.stdout.trim(), `ran ${expected}`);
    });
}

for (const [uname, osId, args, expected] of [
    ['Darwin', '', [], 'macos 1 --update'],
    ['Linux', 'ubuntu', [], 'vm 1 --update'],
    ['Linux', 'ubuntu', ['vm'], 'vm 1 --update'],
    ['Darwin', '', ['--help'], 'macos 2 --update --help'],
]) {
    test(`${osId || uname}: update.sh ${args.join(' ')} runs ${expected}`, t => {
        // Arrange
        const run = fixture(t, uname, osId);

        // Act
        const result = run.update(...args);

        // Assert
        assert.equal(result.status, 0, result.stderr);
        assert.equal(result.stdout.trim(), `ran ${expected}`);
    });
}

for (const [uname, osId, named] of [['FreeBSD', '', 'FreeBSD'], ['Linux', 'arch', 'arch'], ['Linux', '', 'Linux']]) {
    test(`an unsupported OS (${named}${osId ? '' : ', no os-release'}) is refused before anything runs`, t => {
        // Arrange
        const run = fixture(t, uname, osId);

        // Act
        const result = run();

        // Assert
        assert.equal(result.status, 1);
        assert.equal(result.stdout, '');
        assert.match(result.stderr, new RegExp(`Unsupported OS: ${named}\\.`));
    });
}
