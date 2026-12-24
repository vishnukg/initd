// How a pane gets its agent's model and quota: the agent's status-line hook
// leaves them on the pane, and the watcher shows them while that agent runs.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { processes, hookAgent, readAncestors, createStatusPublisher } from '../../shared/configs/tmux/.config/tmux/tmux.mjs';

const root = fileURLToPath(new URL('../..', import.meta.url));
const tmuxDir = path.join(root, 'shared/configs/tmux/.config/tmux');
const noTmux = (spawnSync('tmux', ['-V']).status !== 0 && 'tmux is not installed')
    || (process.env.INITD_TEST_TMUX !== '1' && 'set INITD_TEST_TMUX=1');

// A process may rename its main thread, so `comm` reads e.g. "MainThread" while
// argv[0] - and so tmux's pane_current_command - still reads the agent's name.
test('an agent that renamed its process is still found by argv[0]', () => {
    // Arrange
    const rows = [
        '   10       1 fish fish',
        '   11      10 MainThread /opt/bin/claude --resume',
        '   12      11 /bin/sh /bin/sh -c hook',
        '   13       1 node /opt/claude/cli.js',
        'not a process row',
    ].join('\n');

    // Act
    const procs = processes(rows);
    const agent = hookAgent(procs, 12, 'claude');

    // Assert
    assert.deepEqual(procs.map(p => p.names), [['fish', 'fish'], ['MainThread', 'claude'], ['sh', 'sh'], ['node', 'cli.js']]);
    assert.equal(agent, 11);
});

for (const { name, rows, expected } of [
    { name: 'the agent directly above the hook', rows: [[5, 4, 'claude'], [4, 1, 'fish']], expected: 5 },
    { name: 'an agent above the shell that ran the hook', rows: [[5, 4, 'sh'], [4, 3, 'claude'], [3, 1, 'fish']], expected: 4 },
    { name: 'nothing for an agent started by another agent', rows: [[5, 4, 'claude'], [4, 3, 'sh'], [3, 1, 'claude']], expected: null },
    { name: 'nothing when no ancestor is the agent', rows: [[5, 4, 'sh'], [4, 1, 'agy'], [9, 1, 'claude']], expected: null },
    { name: 'nothing, without hanging, in a looping process table', rows: [[5, 6, 'sh'], [6, 5, 'fish']], expected: null },
]) {
    test(`the hook finds ${name}`, () => {
        // Arrange
        const procs = rows.map(([pid, parent, command]) => ({ pid, parent, names: [command, command] }));

        // Act
        const agent = hookAgent(procs, 5, 'claude');

        // Assert
        assert.equal(agent, expected);
    });
}

test('readAncestors queries the controlling terminal first and resolves off-TTY ancestors by pid', () => {
    // Arrange: the pane's TTY only shows the inner shell and inner claude; an
    // outer claude above a detached subshell lives off-TTY and must still be
    // discovered via `ps -p` so nested agents are rejected.
    const calls = [];
    const byPid = new Map([
        ['20', '20 10 bash bash'],
        ['10', '10 5 claude /opt/bin/claude'],
        ['5', '5 1 tmux tmux'],
    ]);
    const fakeRun = (command, args) => {
        calls.push([command, args]);
        if (args[0] === '-o') return '31 30 sh sh\n30 20 claude /opt/bin/claude\n';
        if (args[0] === '-p') return `${byPid.get(args[1]) || ''}\n`;
        return '';
    };

    // Act
    const procs = readAncestors(31, fakeRun);

    // Assert
    assert.deepEqual(calls.map(([, args]) => args[0]), ['-o', '-p', '-p', '-p']);
    assert.equal(hookAgent(procs, 31, 'claude'), null, 'outer off-TTY claude is found and blocks nested reporting');
});

// The hook runs as its own process, as the agents run it, with a fake `ps` and
// `tmux`. Its parent is this test, which the process table is built around.
function hookFixture(t, rows, agent = 'claude', tmuxEnv = { TMUX: '/tmp/s,1,0', TMUX_PANE: '%7' }) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-hook-'));
    t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
    const table = rows.map(([pid, parent, name]) => `${pid} ${parent} ${name} ${name}`).join('\n');
    // PATH holds only these, so the real commands can never answer instead, and
    // the fakes may use only shell builtins.
    fs.writeFileSync(path.join(dir, 'ps'), `#!/bin/sh\necho ran > '${dir}/ps-ran'\necho '${table}'\n`, { mode: 0o755 });
    fs.writeFileSync(path.join(dir, 'tmux'), `#!/bin/sh\nfor arg; do printf '%s\\n' "$arg"; done > '${dir}/tmux-args'\n`, { mode: 0o755 });
    const read = name => { try { return fs.readFileSync(path.join(dir, name), 'utf8').trimEnd().split('\n'); } catch { return null; } };
    return {
        run: data => spawnSync(process.execPath, [path.join(tmuxDir, `${agent}-statusline-hook.mjs`)], {
            // The hook's own command limit is 3 s, which a busy parallel suite can
            // exceed even for these fakes, so both get headroom.
            input: JSON.stringify(data), env: { HOME: dir, PATH: dir, INITD_COMMAND_TIMEOUT_MS: '15000', ...tmuxEnv },
            encoding: 'utf8', timeout: 30000,
        }),
        tmuxArgs: () => read('tmux-args'),
        scanned: () => read('ps-ran') !== null,
    };
}
const soon = () => Math.floor(Date.now() / 1000) + 7200;

test('the Claude hook prints its line and leaves model and quota on its pane', t => {
    // Arrange
    const hook = hookFixture(t, [[process.pid, 4242, 'node'], [4242, 1, 'claude'], [9999, 1, 'claude']]);
    const model = { display_name: 'Opus é' };
    const rateLimits = { five_hour: { used_percentage: 30, resets_at: soon() } };

    // Act
    const result = hook.run({ model, rate_limits: rateLimits, context_window: { used_percentage: 42.4 }, cwd: '/secret' });

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /^Opus é · 30% · \d+h\d+m · 42% ctx$/);
    const args = hook.tmuxArgs();
    assert.deepEqual(args.slice(0, -1), ['set-option', '-p', '-t', '%7', '@initd-agent-data']);
    assert.match(args.at(-1), /^[\x20-\x7e]+$/, 'tmux replaces anything but plain ASCII');
    assert.deepEqual(JSON.parse(args.at(-1)), { agent: 'claude', pid: 4242, data: { model, rate_limits: rateLimits } });
});

test('the agy hook leaves its own quota map on its pane', t => {
    // Arrange: a Claude higher up the tree is not this hook's agent.
    const hook = hookFixture(t, [[process.pid, 4244, 'node'], [4244, 1, 'agy'], [1, 0, 'claude']], 'agy');
    const quota = { 'gemini-5h': { remaining_fraction: 0.7, reset_time: new Date(soon() * 1000).toISOString() } };
    const model = { id: 'Gemini 3.8 Flash (Medium)', display_name: 'Gemini 3.8 Flash (Medium)' };

    // Act
    const result = hook.run({ model, quota, context_window: { used_percentage: 2.4 }, cwd: '/repo' });

    // Assert
    assert.match(result.stdout, /^Flash 3\.8 \(Medium\) · 30% · \d+h\d+m · 2% ctx$/);
    assert.deepEqual(JSON.parse(hook.tmuxArgs().at(-1)), { agent: 'agy', pid: 4244, data: { model, quota } });
});

test('the hook still prints, and leaves nothing, when it has no pane or no agent', t => {
    // Arrange
    const outside = hookFixture(t, [[process.pid, 4243, 'node'], [4243, 1, 'claude']], 'claude', {});
    const orphaned = hookFixture(t, [[process.pid, 1, 'node']]);

    // Act
    const outsideTmux = outside.run({ model: { display_name: 'Opus 5' } });
    const withoutAgent = orphaned.run({ model: { display_name: 'Opus 5' } });

    // Assert
    assert.equal(outsideTmux.stdout, 'Opus 5');
    assert.equal(outside.scanned(), false, 'outside tmux there is nothing to look up');
    assert.equal(outside.tmuxArgs(), null);
    assert.equal(withoutAgent.stdout, 'Opus 5');
    assert.equal(orphaned.tmuxArgs(), null);
});

// Publishes one round against the given panes and returns each pane's pill text.
async function pills(panes, alive = () => true) {
    const calls = [];
    const pillOf = new Map();
    const runCommand = async (command, args) => {
        calls.push([command, args[0]]);
        if (args[0] === 'list-panes') return panes.map(row => row.join('\t')).join('\n') + '\n';
        args.forEach((arg, i) => { if (arg === '@initd-agent-pill' && args[i - 2] === '-t') pillOf.set(args[i - 1], args[i + 1]); });
        return '';
    };
    await createStatusPublisher({ runCommand, readBattery: async () => '', readGit: async () => '', alive })(1000);
    return { calls, text: id => pillOf.get(id)?.match(/#\[fg=#\{@c-text\}\](.*?) #\[/)?.[1] ?? null };
}
const left = (agent, pid, model) => JSON.stringify({ agent, pid, data: { model: { display_name: model } } });

test('a pane shows only what its own, still running agent left', async () => {
    // Arrange
    const panes = [
        ['%1', 'claude', '/repo', '1', left('claude', 11, 'Opus 5')],
        ['%2', 'agy', '/repo', '0', left('claude', 11, 'Opus 5')],
        ['%3', 'claude', '/repo', '0', left('claude', 99, 'Opus 5')],
        ['%4', 'claude', '/repo', '0', '{"agent":"claude","pid":11'],
        ['%5', 'claude', '/repo', '0', ''],
        ['%6', 'fish', '/repo', '0', left('claude', 11, 'Opus 5')],
        ['%7', 'antigravity', '/repo', '0', left('agy', 11, 'Neon')],
    ];

    // Act
    const shown = await pills(panes, pid => pid === 11);

    // Assert
    assert.equal(shown.text('%1'), 'Opus 5');
    assert.equal(shown.text('%2'), '', 'another agent left this');
    assert.equal(shown.text('%3'), '', 'the agent that left this has quit');
    assert.equal(shown.text('%4'), '', 'unreadable data');
    assert.equal(shown.text('%5'), '', 'no hook has run yet');
    assert.equal(shown.text('%6'), null, 'a shell has no agent pill');
    assert.equal(shown.text('%7'), 'Neon', 'antigravity binary alias maps to agy');
});

test('agents cost the watcher no process scan', async () => {
    // Arrange
    const panes = [['%1', 'claude', '/repo', '1', left('claude', 11, 'Opus 5')]];

    // Act
    const { calls } = await pills(panes);

    // Assert
    assert.deepEqual(calls, [['tmux', 'list-panes'], ['tmux', 'set-option']]);
});

test('malformed list-panes rows are dropped rather than published against', async () => {
    // Arrange: not a pane id, a tab inside the path, and a row cut short.
    const panes = [
        ['%1', 'claude', '/repo', '1', left('claude', 11, 'Opus 5')],
        ['x1', 'claude', '/repo', '1', ''],
        ['%2', 'claude', '/re', 'po', '1', ''],
        ['%3', 'claude'],
    ];

    // Act
    const shown = await pills(panes);

    // Assert
    assert.equal(shown.text('%1'), 'Opus 5');
    assert.deepEqual(['x1', '%2', '%3'].map(shown.text), [null, null, null]);
});

test('a real agent in a real pane gets its pill, and its successor starts blank', { skip: noTmux, timeout: 30000 }, async t => {
    // Arrange: node, linked as "claude", runs the hook through a shell like
    // Claude does. The pane runs one with a payload, then one that never reports.
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-pane-'));
    const socket = path.join(dir, 's');
    const claude = path.join(dir, 'claude');
    try { fs.linkSync(process.execPath, claude); } catch { fs.copyFileSync(process.execPath, claude); }
    const agent = path.join(dir, 'agent.mjs');
    fs.writeFileSync(agent, `import { spawnSync } from 'node:child_process';
        const report = () => spawnSync('/bin/sh', ['-c', "'${process.execPath}' '${tmuxDir}/claude-statusline-hook.mjs'; true"],
            { input: '{"model":{"display_name":"Opus 5"}}' });
        setInterval(process.argv[2] === 'reports' ? report : Object, 300);`);
    const env = { ...process.env, HOME: dir, INITD_COMMAND_TIMEOUT_MS: '15000' };
    delete env.TMUX;
    delete env.TMUX_PANE;
    const tmux = (...args) => execFileSync('tmux', ['-S', socket, ...args], { env, encoding: 'utf8' }).trim();
    // Pass argv directly so tmux execs claude without $SHELL -c wrapping it.
    tmux('-f', '/dev/null', 'new-session', '-d', '-x', '100', '-y', '30', claude, agent, 'reports');
    tmux('set-option', '-g', 'remain-on-exit', 'on');
    const watcher = spawn(process.execPath, [path.join(tmuxDir, 'tmux.mjs'), 'watch'],
        { env: { ...env, TMUX: `${socket},${tmux('display-message', '-p', '#{pid}')},0` }, stdio: 'ignore' });
    t.after(() => {
        watcher.kill();
        spawnSync('tmux', ['-S', socket, 'kill-server'], { stdio: 'ignore' });
        fs.rmSync(dir, { recursive: true, force: true, maxRetries: 10, retryDelay: 50 });
    });
    const pill = () => tmux('display-message', '-p', '#{@initd-agent-pill}');
    const until = async check => {
        const end = Date.now() + 10000;
        while (!check(pill()) && Date.now() < end) await new Promise(resolve => setTimeout(resolve, 50));
        return pill();
    };

    // Act
    const reported = await until(text => text.includes('Opus 5'));
    tmux('respawn-pane', '-k', claude, agent, 'silent');
    const successor = await until(text => text && !text.includes('Opus 5'));

    // Assert
    assert.match(reported, /Opus 5/);
    assert.match(successor, /@c-amber/, 'the icon stays');
    assert.doesNotMatch(successor, /Opus 5/);
});
