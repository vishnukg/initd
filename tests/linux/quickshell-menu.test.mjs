// The bar's popups (BarMenu.qml, BarTooltip.qml) in a real Quickshell, on Qt's
// offscreen platform: no compositor, nothing on screen. Quickshell 0.2.1
// segfaults if a popup's anchor item is ever reset while the popup exists, and
// setting `anchor.window` beside `anchor.item` resets it. node --check and the
// bar-logic tests cannot see that.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const source = fileURLToPath(new URL('../../linux/configs/quickshell', import.meta.url));
const noQuickshell = spawnSync('qs', ['--version']).status !== 0 && 'quickshell not installed';

// Two bars. A menu and a tooltip open on the second, then `step` happens.
const shell = step => `
import QtQuick
import Quickshell

ShellRoot {
    id: root
    property var menuAnchor: null
    property var bars: ["first", "second"]
    property var items: ({})
    property bool open: false

    Variants {
        model: root.bars
        delegate: Component {
            FloatingWindow {
                id: bar
                required property var modelData
                implicitWidth: 300
                implicitHeight: 40
                Rectangle {
                    id: item
                    width: 50
                    height: 30
                    BarTooltip {
                        anchorItem: item
                        title: "tip"
                        active: root.open && bar.modelData === "second"
                    }
                }
                Component.onCompleted: root.items[modelData] = item
                Component.onDestruction: root.open = false
            }
        }
    }

    LazyLoader {
        id: loader
        active: root.open
        BarMenu {
            anchorItem: root.menuAnchor
            Rectangle { width: 100; height: 100 }
        }
    }

    Timer { interval: 200; running: true; onTriggered: { root.menuAnchor = root.items.second; root.open = true; } }
    Timer { interval: 700; running: true; onTriggered: { console.warn("menu up: " + (loader.item !== null)); ${step} } }
    Timer { interval: 1000; running: true; onTriggered: { console.warn("still running"); Qt.quit(); } }
}
`;

async function run(t, step) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-qs-'));
    t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
    for (const name of ['BarMenu.qml', 'BarTooltip.qml', 'GlassSurface.qml', 'Theme.qml', 'bar-logic.mjs'])
        fs.copyFileSync(path.join(source, name), path.join(dir, name));
    fs.writeFileSync(path.join(dir, 'shell.qml'), shell(step));
    // Its own home and runtime directory, no display, and no core dump kept.
    const env = {
        PATH: process.env.PATH, HOME: dir, XDG_RUNTIME_DIR: dir,
        QT_QPA_PLATFORM: 'offscreen', QT_QPA_PLATFORMTHEME: 'none', QS_DISABLE_CRASH_HANDLER: '1',
    };
    const child = spawn('bash', ['-c', 'ulimit -c 0; exec qs -p "$1" --no-color', 'qs', dir],
        { env, timeout: 15000, stdio: ['ignore', 'pipe', 'pipe'] });
    let output = '';
    child.stdout.on('data', data => { output += data; });
    child.stderr.on('data', data => { output += data; });
    const [code, signal] = await new Promise(resolve => child.on('close', (...result) => resolve(result)));
    return { code, signal, output };
}

test('open bar popups survive their anchor changing', { skip: noQuickshell, concurrency: true }, async t => {
    await Promise.all([
        ['the anchor moves to another bar', 'root.menuAnchor = root.items.first;'],
        ['the menu closes as the anchor moves', 'root.open = false; root.menuAnchor = root.items.first;'],
        ['the bar they hang from is destroyed', 'root.bars = ["first"];'],
    ].map(([name, step]) => t.test(name, async t => {
        // Act
        const { code, signal, output } = await run(t, step);
        // Assert
        assert.match(output, /menu up: true/, output);
        assert.match(output, /still running/, `qs ended early (${signal || code})\n${output}`);
        assert.equal(code, 0, output);
    })));
});

test('QML writes glyphs as escapes, never as raw Private Use Area characters', () => {
    // Editors and terminals drop the raw characters without a word.
    for (const name of fs.readdirSync(source).filter(name => /\.(qml|mjs)$/.test(name))) {
        const raw = fs.readFileSync(path.join(source, name), 'utf8').split('\n')
            .flatMap((line, index) => /[\u{E000}-\u{F8FF}\u{F0000}-\u{10FFFD}]/u.test(line) ? [index + 1] : []);
        assert.deepEqual(raw, [], `${name} has raw glyphs on lines ${raw.join(', ')}`);
    }
});
