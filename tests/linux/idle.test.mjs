// linux/scripts/idle.sh: hypridle's dim / undim / can-suspend, run against
// stub brightnessctl and playerctl and a fake /sys/class/power_supply, so
// nothing touches the real screen. can-suspend is a condition_cmd: its exit
// status is the answer, and hypridle itself runs `systemctl suspend`.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const script = fileURLToPath(new URL('../../linux/scripts/idle.sh', import.meta.url));
// flock is util-linux: absent on macOS, where these scripts never run. Without
// it the lock is never taken and the tests that wait on it would spin forever.
const noFlock = spawnSync('flock', ['--version']).status !== 0 && 'flock (util-linux) is not installed';


function fixture(t, { brightness = 44, supplies = {}, playing = false } = {}) {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-idle-'));
    t.after(() => fs.rmSync(root, { recursive: true, force: true }));
    const bin = path.join(root, 'bin');
    const power = path.join(root, 'power_supply');
    const log = path.join(root, 'calls.log');
    fs.mkdirSync(bin);
    fs.mkdirSync(power);
    for (const [name, files] of Object.entries(supplies)) {
        fs.mkdirSync(path.join(power, name));
        for (const [file, value] of Object.entries(files)) fs.writeFileSync(path.join(power, name, file), `${value}\n`);
    }
    const stub = (name, body) => fs.writeFileSync(path.join(bin, name), `#!/bin/bash\necho "${name} $*" >> "${log}"\n${body}\n`, { mode: 0o755 });
    stub('brightnessctl', `[ "$1" = -m ] && echo "intel_backlight,backlight,1,${brightness}%,100"; exit 0`);
    stub('systemctl', 'exit 0');
    stub('playerctl', playing ? 'echo Playing' : 'echo Paused');
    const run = (command) => spawnSync('bash', [script, command], {
        encoding: 'utf8',
        env: { PATH: `${bin}:/usr/bin:/bin`, XDG_RUNTIME_DIR: root, IDLE_POWER_SUPPLY: power },
    });
    const calls = () => (fs.existsSync(log) ? fs.readFileSync(log, 'utf8').trim().split('\n') : []);
    return { run, calls };
}

const laptopOnBattery = { ADP1: { type: 'Mains', online: 0 }, BAT0: { type: 'Battery', status: 'Discharging' }, 'ucsi-1': { type: 'USB', online: 0 } };

test('dim saves and drops to 20%, and undim restores only after a dim', t => {
    // Arrange
    const f = fixture(t, { brightness: 44 });
    // Act
    f.run('dim');
    f.run('undim');
    f.run('undim');
    // Assert: one save-and-set, one restore -- the second undim is a no-op.
    const changes = f.calls().filter((c) => !c.includes(' -m'));
    assert.deepEqual(changes, ['brightnessctl -q -s set 20%', 'brightnessctl -q -r']);
});

test('dim never brightens a screen already at or below 20%', t => {
    const f = fixture(t, { brightness: 12 });
    f.run('dim');
    f.run('undim');
    assert.deepEqual(f.calls().filter((c) => !c.includes(' -m')), []);
});

test('can-suspend allows a laptop on battery with nothing playing', t => {
    const f = fixture(t, { supplies: laptopOnBattery });
    const result = f.run('can-suspend');
    assert.equal(result.status, 0, result.stderr);
    // The decision is the exit status; the script never suspends by itself.
    assert.ok(!f.calls().some((c) => c.startsWith('systemctl')), f.calls().join('\n'));
});

test('can-suspend refuses whenever the battery is not discharging', t => {
    for (const status of ['Charging', 'Full', 'Not charging']) {
        // Arrange: on a charger the battery reports anything but Discharging.
        const supplies = structuredClone(laptopOnBattery);
        supplies.ADP1.online = 1;
        supplies.BAT0.status = status;
        const f = fixture(t, { supplies });
        // Act / Assert
        assert.equal(f.run('can-suspend').status, 1, status);
    }
});

test('can-suspend trusts a discharging battery over a stale USB-C online flag', t => {
    // Arrange: the UCSI driver missed the unplug (2026-11-08) and still
    // reports the monitor's power as online, while the battery discharges.
    const supplies = structuredClone(laptopOnBattery);
    supplies['ucsi-1'].online = 1;
    const f = fixture(t, { supplies });
    // Act / Assert
    assert.equal(f.run('can-suspend').status, 0);
});

test('can-suspend refuses on a charger even if a full battery briefly reads Discharging', t => {
    // Arrange: the ACPI adapter (which also reports USB-C power) is online.
    const supplies = structuredClone(laptopOnBattery);
    supplies.ADP1.online = 1;
    const f = fixture(t, { supplies });
    // Act / Assert
    assert.equal(f.run('can-suspend').status, 1);
});

test('can-suspend refuses while media plays, and always on a machine without a battery', t => {
    const playing = fixture(t, { supplies: laptopOnBattery, playing: true });
    assert.equal(playing.run('can-suspend').status, 1);
    const desktop = fixture(t, { supplies: { ADP1: { type: 'Mains', online: 0 } } });
    assert.equal(desktop.run('can-suspend').status, 1);
});

test('an unknown command is a usage error', t => {
    const f = fixture(t);
    assert.equal(f.run('bogus').status, 2);
});

// lock: hyprlock is a stub that exits with the next status listed in a file,
// so a crash (139), a SIGTERM (143), an unlock (0) and a refusal (1) can be
// played in order without a compositor.
function lockFixture(t, statuses, { running = false } = {}) {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-lock-'));
    t.after(() => fs.rmSync(root, { recursive: true, force: true }));
    const bin = path.join(root, 'bin');
    const queue = path.join(root, 'statuses');
    const log = path.join(root, 'calls.log');
    fs.mkdirSync(bin);
    fs.writeFileSync(queue, statuses.join('\n') + '\n');
    const stub = (name, body) => fs.writeFileSync(path.join(bin, name), `#!/bin/bash\necho "${name} $*" >> "${log}"\n${body}\n`, { mode: 0o755 });
    stub('hyprlock', `s=$(head -n1 "${queue}"); sed -i 1d "${queue}"; exit "\${s:-0}"`);
    stub('pgrep', running ? 'exit 0' : 'exit 1');
    const env = { PATH: `${bin}:/usr/bin:/bin`, XDG_RUNTIME_DIR: root, LOCK_RESTART_DELAY: '0' };
    const run = () => spawnSync('bash', [script, 'lock'], { encoding: 'utf8', env });
    const launches = () => (fs.existsSync(log) ? fs.readFileSync(log, 'utf8').trim().split('\n') : [])
        .filter((c) => c.startsWith('hyprlock'));
    return { root, env, run, launches };
}

test('lock restarts hyprlock after a crash or a kill, and stops at the unlock', { skip: noFlock }, t => {
    // Arrange: segfault, then SIGTERM (a TTY pkill), then a normal unlock.
    const f = lockFixture(t, [139, 143, 0, 0]);
    // Act
    const result = f.run();
    // Assert: three launches, every one without the fade-in, none after the unlock.
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(f.launches(), Array(3).fill('hyprlock --no-fade-in'));
});

test('lock does not retry an ordinary failure, such as another client holding the lock', { skip: noFlock }, t => {
    const f = lockFixture(t, [1, 0]);
    f.run();
    assert.equal(f.launches().length, 1);
});

test('lock gives up after five restarts of a client that keeps crashing', { skip: noFlock }, t => {
    const f = lockFixture(t, Array(10).fill(134));
    f.run();
    assert.equal(f.launches().length, 6);
});

test('lock starts nothing while a hyprlock is already running', { skip: noFlock }, t => {
    const f = lockFixture(t, [0], { running: true });
    f.run();
    assert.deepEqual(f.launches(), []);
});

test('lock runs one supervisor at a time', { skip: noFlock }, async t => {
    // Arrange: the first client stays up until released, the way a real lock
    // screen does until the password is typed.
    const f = lockFixture(t, [0]);
    const release = path.join(f.root, 'release');
    fs.writeFileSync(path.join(f.root, 'bin/hyprlock'),
        `#!/bin/bash\necho "hyprlock $*" >> "${path.join(f.root, 'calls.log')}"\nwhile [ ! -e "${release}" ]; do sleep 0.05; done\n`, { mode: 0o755 });
    const { spawn } = await import('node:child_process');
    const first = new Promise((resolve) => spawn('bash', [script, 'lock'], { env: f.env }).on('exit', resolve));
    while (f.launches().length === 0) await new Promise((r) => setTimeout(r, 20));
    // Act: a second lock-session while the first is showing.
    const second = f.run();
    fs.writeFileSync(release, '');
    await first;
    // Assert
    assert.equal(second.status, 0);
    assert.equal(f.launches().length, 1);
});
