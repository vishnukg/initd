import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../../', import.meta.url));

function launcher(t, { fresh = false } = {}) {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-lima-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    const bin = path.join(home, '.local/bin');
    fs.mkdirSync(bin, { recursive: true });
    if (!fresh) {
        fs.mkdirSync(path.join(home, '.lima/dev'), { recursive: true });
        fs.writeFileSync(path.join(home, '.lima/dev/lima.yaml'), '');
    }
    fs.writeFileSync(path.join(bin, 'limactl'), `#!/bin/sh
case "$1" in
  start|stop) echo "$*" ;;
  list) echo "$MATCH" ;;
  shell) echo "$*"; exit "$RESULT" ;;
  *) exit 10 ;;
esac
`, { mode: 0o755 });
    return (match, result, ...args) => spawnSync('/bin/bash', ['macos/lima.sh', ...args], {
        cwd: root, encoding: 'utf8',
        env: { HOME: home, PATH: '/usr/bin:/bin', MATCH: match, RESULT: String(result) },
    });
}

test('new dev and sandbox instances select Ubuntu Minimal and stop after setup', t => {
    const run = launcher(t, { fresh: true });

    const dev = run('dev', 0, 'setup', 'dev');
    const sandbox = run('sandbox', 0, 'setup', 'sandbox');

    assert.equal(dev.status, 0, dev.stderr);
    assert.equal(sandbox.status, 0, sandbox.stderr);
    assert.match(dev.stdout, /^start -y --name=dev --image-variant=minimal .*dev\.yaml\n/);
    assert.match(sandbox.stdout, /^start -y --name=sandbox --image-variant=minimal --cpus=2 --memory=4 --disk=40 /);
    assert.match(sandbox.stdout, /--set del\(\.portForwards\)/);
    assert.doesNotMatch(dev.stdout, /del\(\.portForwards\)/);
    assert.match(dev.stdout, /stop dev\n$/);
    assert.match(sandbox.stdout, /stop sandbox\n$/);
});

test('dev forwards only the selected TCP ports to matching Mac loopback ports', () => {
    const yaml = fs.readFileSync(path.join(root, 'macos/configs/lima/dev.yaml'), 'utf8');
    const rules = yaml.split('\nportForwards:\n')[1].trim().split('\n');
    assert.deepEqual(rules, [3000, 4200, 5001, 5173, 8000, 8080].map(port =>
        `- {guestPort: ${port}, hostIP: "127.0.0.1", proto: tcp, static: true}`));
});

test('kitty enters guest Fish in dev and never falls back to the Mac on failure', t => {
    const run = launcher(t);

    const ok = run('dev', 0);
    const broken = run('dev', 1);
    const unsafe = run('', 0);

    assert.equal(ok.status, 0, ok.stderr);
    assert.match(ok.stdout, /^shell --start --workdir \/ dev -- .*fish -l/);
    assert.ok(ok.stdout.includes('mkdir -p "$HOME/Dev" && cd "$HOME/Dev" && test -x /usr/bin/fish && { /usr/bin/fish -l; exit 0; }'));
    for (const destination of ['mac', 'exe.dev']) {
        assert.equal(run('dev', 0, destination).status, 2);
    }
    assert.notEqual(broken.status, 0);
    assert.match(broken.stderr, /Could not connect to dev, or the connection was lost/);
    assert.match(broken.stderr, /\.lima\/dev\/ha\.stderr\.log/);
    assert.notEqual(unsafe.status, 0);
    assert.equal(unsafe.stdout, '');
});

test('Lima template disables host integration', () => {
    const yaml = fs.readFileSync(path.join(root, 'macos/configs/lima/dev.yaml'), 'utf8');
    for (const setting of ['plain: true', 'mounts: []', 'hostLoopback: false',
        'forwardAgent: false', 'loadDotSSHPubKeys: false', 'propagateProxyEnv: false']) {
        assert.ok(yaml.split('\n').some(line => line.trim() === setting), setting);
    }
});

test('a failed last command in the guest shell is not a failed connection', t => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-lima-guest-'));
    t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
    const fish = path.join(dir, 'fish');
    const source = fs.readFileSync(path.join(root, 'macos/lima.sh'), 'utf8');
    const command = source.match(/-- \/bin\/sh -c '([^']+)'/)[1].replaceAll('/usr/bin/fish', fish);
    const guest = () => spawnSync('/bin/sh', ['-c', command], { env: { HOME: dir, PATH: '/usr/bin:/bin' } }).status;

    const missing = guest();
    fs.writeFileSync(fish, '#!/bin/sh\nexit 1\n', { mode: 0o755 });
    const failedLast = guest();

    assert.notEqual(missing, 0, 'no shell at all is still an error');
    assert.equal(failedLast, 0);
});
