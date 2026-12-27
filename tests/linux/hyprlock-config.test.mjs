// The lock screen config must parse cleanly: a broken one could leave the
// session without a working lock. hyprlock parses its config before it
// connects to Wayland, so pointing it at a display that does not exist checks
// the config and exits without locking anything.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { THEME_DEFAULTS } from '../../linux/configs/quickshell/bar-logic.mjs';

const root = fileURLToPath(new URL('../..', import.meta.url));
const config = path.join(root, 'linux/configs/hypr/hyprlock.conf');
const hasHyprlock = spawnSync('hyprlock', ['--version'], { encoding: 'utf8' }).status === 0;

function parse(file, home) {
    // hyprlock aborts once it finds no display, which is the point. With core
    // dumps off, systemd-coredump stores nothing for these runs, so a real
    // lock-screen crash is the only hyprlock core in coredumpctl.
    const result = spawnSync('bash', ['-c', 'ulimit -c 0; exec hyprlock "$@"', 'hyprlock', '--config', file, '--display', 'wayland-initd-test-none'], {
        encoding: 'utf8', timeout: 10000, env: { ...process.env, HOME: home, WAYLAND_DISPLAY: 'wayland-initd-test-none' },
    });
    return `${result.stdout}\n${result.stderr}`;
}

test('hyprlock.conf parses with no config errors', { skip: !hasHyprlock && 'hyprlock not installed' }, t => {
    // Arrange
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-lock-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    // Act
    const output = parse(config, home);
    // Assert
    assert.doesNotMatch(output, /Config error/, output);
});

test('the static hyprlock and GTK3 palettes match the Quickshell palette', () => {
    const lock = fs.readFileSync(config, 'utf8');
    const gtk3 = fs.readFileSync(path.join(root, 'linux/configs/gtk-3.0/gtk.css'), 'utf8');
    const rgba = hex => `rgba(${hex.slice(1, 7)}ff)`;
    for (const [name, hex] of [
        ['accent', THEME_DEFAULTS.accent],
        ['on_accent', THEME_DEFAULTS.onAccent],
        ['text', THEME_DEFAULTS.text],
        ['text_muted', THEME_DEFAULTS.textMuted],
        ['bad', THEME_DEFAULTS.bad],
    ]) {
        assert.ok(lock.includes(`$${name} = ${rgba(hex)}`), `hyprlock.conf missing $${name}`);
    }
    assert.ok(gtk3.includes(`@define-color accent_color ${THEME_DEFAULTS.accent};`));
    assert.ok(gtk3.includes(`@define-color window_fg_color ${THEME_DEFAULTS.text};`));
});
