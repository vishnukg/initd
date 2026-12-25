// linux/configs/quickshell/glass-state.mjs: persists the macOS 27 Liquid Glass
// intensity slider and applies Hyprland 0.57's native acrylic blur live.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { applySavedGlass, glassPaths, setGlassIntensity } from '../../linux/configs/quickshell/glass-state.mjs';
import { GLASS_DEFAULT_INTENSITY, parseGlassState, renderGlassLua } from '../../linux/configs/quickshell/bar-logic.mjs';

const tempHome = t => {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-glass-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    return home;
};

const hasHyprland = spawnSync('Hyprland', ['--version'], { encoding: 'utf8' }).status === 0;

test('setGlassIntensity writes glass.json and glass.lua atomically and invokes hyprctl eval', t => {
    // Arrange
    const home = tempHome(t);
    const calls = [];
    const run = (command, args) => {
        calls.push([command, ...args]);
        return '';
    };

    // Act
    const result = setGlassIntensity(0.75, { home, run });

    // Assert
    const files = glassPaths(home);
    assert.equal(result.intensity, 0.75);
    assert.equal(parseGlassState(fs.readFileSync(files.json, 'utf8')), 0.75);
    assert.ok(fs.readFileSync(files.lua, 'utf8').includes(renderGlassLua(0.75)));
    assert.deepEqual(calls, [['hyprctl', 'eval', renderGlassLua(0.75)]]);
});

test('setGlassIntensity clamps out-of-range inputs and tolerates missing hyprctl', t => {
    // Arrange
    const home = tempHome(t);
    const failingRun = () => { throw new Error('hyprctl unavailable'); };

    // Act
    const high = setGlassIntensity(4.2, { home, run: failingRun });
    const low = setGlassIntensity(-1.5, { home, run: failingRun });

    // Assert
    assert.equal(high.intensity, 1);
    assert.equal(low.intensity, 0);
    assert.equal(parseGlassState(fs.readFileSync(glassPaths(home).json, 'utf8')), 0);
});

test('applySavedGlass falls back to GLASS_DEFAULT_INTENSITY when no state file exists', t => {
    // Arrange
    const home = tempHome(t);
    const calls = [];
    const run = (command, args) => { calls.push([command, ...args]); return ''; };

    // Act
    const result = applySavedGlass({ home, run });

    // Assert
    assert.equal(result.intensity, GLASS_DEFAULT_INTENSITY);
    assert.equal(calls.length, 1);
});

test('generated glass.lua parses cleanly under Hyprland --verify-config', { skip: !hasHyprland && 'Hyprland not installed' }, t => {
    // Arrange
    const home = tempHome(t);
    for (const level of [0, 0.35, 0.60, 1]) {
        const { files } = setGlassIntensity(level, { home, live: false });

        // Act
        const verify = spawnSync('Hyprland', ['--verify-config', '--config', files.lua], {
            encoding: 'utf8',
            timeout: 10000,
            env: { ...process.env, XDG_RUNTIME_DIR: os.tmpdir() },
        });

        // Assert
        assert.equal(verify.status, 0, `intensity=${level}:\n${verify.stdout}\n${verify.stderr}`);
    }
});
