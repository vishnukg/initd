// agent-state.sh and the tmux.conf pieces that read it: hook transitions, tab
// icons, the status line and its cross-session agent counts, "done" clearing once
// seen, C-a a and the C-a g picker. Every test runs its own tmux server on a private socket with
// a temporary HOME whose ~/.config/tmux links back to this repo, so the real
// bindings and hooks are what is exercised.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { agentPill } from '../../shared/configs/tmux/.config/tmux/status-renderer.mjs';

const root = fileURLToPath(new URL('../..', import.meta.url));
const tmuxDir = path.join(root, 'shared/configs/tmux/.config/tmux');
const script = path.join(tmuxDir, 'agent-state.sh');
const noTmux = spawnSync('tmux', ['-V']).status !== 0 && 'tmux is not installed';
const skip = noTmux || (process.env.INITD_TEST_TMUX !== '1' && 'set INITD_TEST_TMUX=1');
const noFzf = spawnSync('fzf', ['--version']).status !== 0 && 'fzf is not installed';
const options = { skip, timeout: 45000 };
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));

async function waitUntil(predicate, description) {
    const end = Date.now() + 15000;
    while (!predicate()) {
        if (Date.now() >= end) throw new Error(`timed out waiting for ${description}`);
        await delay(50);
    }
}

// The C-a g table without its colours, header first.
const pickerRows = tmux => tmux('run-shell', `${script} list`).replace(/\x1b\[[0-9;]*m/g, '').split('\n');

// A tmux server loaded with the repo's tmux.conf. Agents are node hard-linked
// (or copied) as "claude", which is what #{pane_current_command} reports.
async function server(t) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-agent-'));
    fs.mkdirSync(path.join(dir, '.config'));
    fs.mkdirSync(path.join(dir, 'bin'));
    fs.symlinkSync(tmuxDir, path.join(dir, '.config/tmux'));
    const claude = path.join(dir, 'bin/claude');
    try { fs.linkSync(process.execPath, claude); } catch { fs.copyFileSync(process.execPath, claude); }
    fs.chmodSync(claude, 0o755);
    const socket = path.join(dir, 's');
    const outer = path.join(dir, 'o');
    const env = { ...process.env, HOME: dir };
    delete env.TMUX;
    delete env.TMUX_PANE;
    t.after(() => {
        for (const s of [outer, socket]) spawnSync('tmux', ['-S', s, 'kill-server'], { stdio: 'ignore' });
        // kill-server returns before the server has unlinked its socket here,
        // so the delete can race it: retry rather than fail on ENOTEMPTY.
        fs.rmSync(dir, { recursive: true, force: true, maxRetries: 10, retryDelay: 50 });
    });

    const tmux = (...args) => execFileSync('tmux', ['-S', socket, ...args], { encoding: 'utf8', env }).trimEnd();
    // Pass argv elements directly so tmux execs the binary without wrapping it
    // in $SHELL -c (under Fish 4.10+, fish -c keeps itself as pane_current_command).
    const agent = [claude, '-e', 'setInterval(Object, 1e9)'];
    // Ids come from creation, not from list-panes: a pane whose agent died is
    // missing there, which would leave an id undefined and fail far from here.
    const id = ['-P', '-F', '#{pane_id}'];
    const nova0 = tmux('-f', path.join(tmuxDir, 'tmux.conf'), 'new-session', '-d', ...id, '-s', 'nova', '-x', '120', '-y', '30', ...agent);
    const nova1 = tmux('new-window', ...id, '-t', 'nova', ...agent);
    const vega0 = tmux('new-session', '-d', ...id, '-s', 'vega', '-x', '120', '-y', '30', ...agent);
    const running = () => tmux('list-panes', '-a', '-F', '#{pane_id} #{pane_current_command}').split('\n');
    for (const pane of [nova0, nova1, vega0]) {
        await waitUntil(() => running().includes(`${pane} claude`), `agent pane ${pane} to report claude`);
    }
    const serverPid = tmux('display-message', '-p', '#{pid}');

    return {
        tmux, agent, panes: { nova0, nova1, vega0 },
        // What a Claude Code hook does: run the script with the agent's own
        // $TMUX/$TMUX_PANE inherited.
        hook(pane, state) {
            return spawnSync(script, [state], {
                encoding: 'utf8', env: { ...env, TMUX: `${socket},${serverPid},0`, TMUX_PANE: pane },
            });
        },
        state: pane => tmux('display-message', '-p', '-t', pane, '#{@agent-state}'),
        since: pane => tmux('display-message', '-p', '-t', pane, '#{@agent-since}'),
        // A real client, attached from inside a second server's pane so that it
        // has a terminal; keys typed there go through the C-a prefix like yours.
        async attach(pane) {
            execFileSync('tmux', ['-S', outer, '-f', '/dev/null', 'new-session', '-d', '-x', '120', '-y', '30',
                `tmux -S ${socket} attach -t ${pane}`], { env });
            await waitUntil(() => tmux('list-clients', '-F', '#{client_name}') !== '', 'the client to attach');
            tmux('switch-client', '-t', pane);
            const type = async (...keys) => {
                for (const key of keys) {
                    execFileSync('tmux', ['-S', outer, 'send-keys', key], { env });
                    await delay(150);
                }
            };
            const screen = () => execFileSync('tmux', ['-S', outer, 'capture-pane', '-p'], { encoding: 'utf8', env });
            return {
                type,
                screen,
                at: () => tmux('list-clients', '-F', '#{pane_id}'),
                // fzf draws its prompt before the rows arrive, and keys typed in
                // between act on an empty list, so wait for its match count.
                openPicker: async rows => {
                    await type('C-a', 'g');
                    await waitUntil(() => screen().includes(`${rows}/${rows}`), `the picker to list ${rows} rows`);
                },
                // The client moves before the popup closes, and until it does the
                // popup still takes every key. Its title outlasts fzf's own screen.
                pickerClosed: () => waitUntil(() => !screen().includes('agents and projects'), 'the picker to close'),
            };
        },
    };
}

test('hooks record transitions on the agent pane and stay silent', options, async t => {
    // Arrange
    const { hook, state, since, tmux, panes: { nova0 } } = await server(t);

    // Act
    const results = ['working', 'blocked', 'clear'].map(s => [s, hook(nova0, s)]);

    // Assert: hook stdout would become model context.
    for (const [s, result] of results) {
        assert.equal(result.status, 0, s);
        assert.equal(result.stdout + result.stderr, '', s);
    }
    assert.equal(state(nova0), '');
    assert.equal(since(nova0), '');

    // Arrange: a repeat event is not a transition.
    hook(nova0, 'blocked');
    tmux('set-option', '-p', '-t', nova0, '@agent-since', '1');

    // Act
    hook(nova0, 'blocked');

    // Assert: "blocked for 5m" must keep meaning five minutes.
    assert.equal(since(nova0), '1');

    // Act: idle_prompt must never hide a blocked agent.
    hook(nova0, 'settle');

    // Assert
    assert.equal(state(nova0), 'blocked');

    // Act: but it does settle an Esc-interrupted turn (no client: unseen).
    hook(nova0, 'working');
    hook(nova0, 'settle');

    // Assert
    assert.equal(state(nova0), 'done');
});

test('each tab shows its most urgent agent, and nothing for a dead one', options, async t => {
    // Arrange
    const { hook, tmux, panes: { nova0, nova1 } } = await server(t);
    const dot = pane => tmux('display-message', '-p', '-t', pane, '#{E:@agent-dot}');
    const split = tmux('split-window', '-P', '-F', '#{pane_id}', '-t', nova1, 'sh');

    // Act
    hook(nova0, 'working');
    hook(nova1, 'done');
    tmux('set-option', '-p', '-t', split, '@agent-state', 'blocked');

    // Assert: a blocked state on a pane that is not running claude is ignored.
    assert.match(dot(nova0), /fg=#e0af68\]#\[bold\]\u{F051F}/u);
    assert.match(dot(nova1), /\u{F012C}/u);

    // Act: blocked outranks done within one window.
    hook(nova1, 'blocked');

    // Assert
    assert.match(dot(nova1), /fg=#f7768e\]#\[bold\]\u{F0028}/u);

    // Act: the agent dies without SessionEnd, leaving its state behind.
    tmux('respawn-pane', '-k', '-t', nova0, 'sh');
    await waitUntil(() => tmux('display-message', '-p', '-t', nova0, '#{pane_current_command}') !== 'claude', 'the agent to be replaced');

    // Assert
    assert.equal(dot(nova0), '');
});

test('the status line counts agents per state across every session', options, async t => {
    // Arrange
    const { hook, tmux, panes: { nova0, nova1, vega0 } } = await server(t);
    const pill = () => tmux('display-message', '-p', '-t', 'nova', '#{E:@agent-pill}')
        .replace(/#\[[^\]]*\]/g, '');

    // Act
    const none = pill();
    hook(nova0, 'blocked');
    hook(vega0, 'blocked');
    hook(nova1, 'working');
    const mixed = pill();

    // Assert: blocked in two sessions, one working, and no done segment at zero.
    assert.equal(none, '');
    assert.match(mixed, /\u{F0028} 2 \u{F051F} 1 /u);
    assert.doesNotMatch(mixed, /\u{F012C}/u);

    // Act
    hook(nova1, 'done');
    hook(nova0, 'clear');
    hook(vega0, 'clear');

    // Assert
    assert.match(pill(), /\u{F012C} 1 /u);
    assert.doesNotMatch(pill(), /\u{F0028}|\u{F051F}/u);
});

test('the status line shows the session, its tabs and the agent counts', options, async t => {
    // Arrange
    const { hook, attach, panes: { nova0, vega0 } } = await server(t);
    hook(vega0, 'blocked');

    // Act
    const client = await attach(nova0);
    const bottom = () => client.screen().trimEnd().split('\n').at(-1);
    await waitUntil(() => /\u{F0028} 1/u.test(bottom()), 'the status line to draw');

    // Assert
    assert.match(bottom(), / nova .*1:claude:\S+ .*2:claude:\S+ .*\u{F0028} 1 /u);
});

test('watcher pills keep their % and palette colours when status-right expands them', options, async t => {
    // Arrange: the same E: expansion status-right applies to @initd-agent-pill.
    // It resolves #{@c-amber} but also runs strftime, which eats a bare '%'.
    const { tmux } = await server(t);
    const now = Math.floor(Date.now() / 1000);
    tmux('set-option', '-g', '@initd-agent-pill', agentPill('claude', `${now}\nclaude\nOpus 5 · 12% · 1h\n`, now));

    // Act
    const rendered = tmux('display-message', '-p', '#{E:@initd-agent-pill}');

    // Assert
    assert.match(rendered, /Opus 5 · 12% · 1h/);
    assert.match(rendered, /fg=#e0af68,bg=#111116,bold/);
    assert.doesNotMatch(rendered, /#\{@c-/);
});

test('picker rows keep their columns when names contain spaces or run long', options, async t => {
    // Arrange
    const { hook, tmux, agent } = await server(t);
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'initd agent '));
    t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
    tmux('rename-session', '-t', 'nova', 'side quest');
    tmux('rename-session', '-t', 'vega', 'a-session-name-past-the-column');
    const pane = tmux('new-window', '-P', '-F', '#{pane_id}', '-c', dir, '-t', 'side quest', ...agent);
    await waitUntil(() => tmux('display-message', '-p', '-t', pane, '#{pane_current_command}') === 'claude', 'the agent');
    hook(pane, 'blocked');
    tmux('set-option', '-p', '-t', pane, '@initd-branch', 'feature/one');
    tmux('set-option', '-p', '-t', pane, '@initd-agent-data',
        JSON.stringify({ agent: 'claude', pid: 1, data: { model: { id: 'x', display_name: 'Opus 5' } } }));

    // Act
    const [header, ...rows] = pickerRows(tmux);
    const row = rows.find(line => line.startsWith(`${pane}\t`));
    const long = rows.find(line => line.includes('a-session'));

    // Assert: every value starts under its own heading.
    const under = (line, heading) => line.split('\t')[1].slice(header.split('\t')[1].indexOf(heading));
    assert.match(row, /\u{F0028} blocked /u);
    assert.match(under([...row].map(c => c.length > 1 ? '*' : c).join(''), 'project'), /^side quest:\d+ /);
    assert.match(under([...row].map(c => c.length > 1 ? '*' : c).join(''), 'directory'), /^initd agent /);
    assert.match(under([...row].map(c => c.length > 1 ? '*' : c).join(''), 'branch'), /^feature\/one +Opus 5$/);
    assert.match(under(long, 'project'), /^a-session-name-p… /);
});

test('the picker lists agents by urgency, then the projects with no agent', options, async t => {
    // Arrange
    const { hook, tmux, panes: { nova0, nova1, vega0 } } = await server(t);
    const quiet = tmux('new-session', '-d', '-P', '-F', '#{pane_id}', '-s', 'quiet', 'sh');
    hook(nova0, 'done');
    hook(vega0, 'blocked');

    // Act
    const rows = pickerRows(tmux).slice(1).map(row => row.split('\t'));

    // Assert: a session with an agent is not repeated as a project.
    assert.deepEqual(rows.map(([pane]) => pane), [vega0, nova0, nova1, quiet]);
    assert.match(rows[2][1], /idle/);
    assert.match(rows[3][1], /no agent +quiet /);
});

test('C-a a visits blocked agents oldest first and skips the one you are in', options, async t => {
    // Arrange
    const { hook, tmux, attach, panes: { nova0, nova1, vega0 } } = await server(t);
    hook(nova1, 'blocked');
    hook(vega0, 'blocked');
    tmux('set-option', '-p', '-t', nova1, '@agent-since', '200');
    tmux('set-option', '-p', '-t', vega0, '@agent-since', '100');
    const client = await attach(nova0);

    // Act
    await client.type('C-a', 'a');
    await waitUntil(() => client.at() !== nova0, 'the first jump');
    const first = client.at();
    await client.type('C-a', 'a');
    await waitUntil(() => client.at() !== first, 'the second jump');
    const second = client.at();
    hook(nova1, 'working');
    hook(vega0, 'working');
    await client.type('C-a', 'a');
    const none = client.at();

    // Assert
    assert.equal(first, vega0);
    assert.equal(second, nova1);
    assert.equal(none, nova1);
    assert.notEqual(first, nova0);
});

test('done shows only until you have looked at the agent', options, async t => {
    // Arrange
    const { hook, state, attach, panes: { nova0, nova1, vega0 } } = await server(t);
    const client = await attach(nova0);
    hook(nova0, 'working');
    hook(nova1, 'working');
    hook(vega0, 'working');

    // Act
    hook(nova0, 'done');
    hook(nova1, 'done');
    hook(vega0, 'done');

    // Assert: finished in front of you is already seen; elsewhere is not.
    assert.equal(state(nova0), '');
    assert.equal(state(nova1), 'done');
    assert.equal(state(vega0), 'done');

    // Act: visit the other window.
    await client.type('C-a', 'n');

    // Assert
    assert.equal(client.at(), nova1);
    assert.equal(state(nova1), '');
    assert.equal(state(vega0), 'done');
});

test('C-a g picks an agent with C-n/C-p and jumps to it on Enter', { ...options, skip: skip || noFzf }, async t => {
    // Arrange
    const { hook, attach, tmux, panes: { nova0, nova1, vega0 } } = await server(t);
    // Start from a plain shell window, so every agent is somewhere else.
    const shell = tmux('new-window', '-P', '-F', '#{pane_id}', '-t', 'nova', 'sh');
    const client = await attach(shell);
    hook(nova0, 'done');
    hook(nova1, 'blocked');
    hook(vega0, 'working');

    // Act: rows are blocked, working, done; C-n C-n C-p lands on working.
    await client.openPicker(3);
    await client.type('C-n', 'C-n', 'C-p', 'Enter');
    await waitUntil(() => client.at() !== shell, 'the jump out of the picker');
    await client.pickerClosed();

    // Assert
    assert.equal(client.at(), vega0);

    // Act: from the top, Enter takes the longest-blocked agent.
    await client.openPicker(3);
    await client.type('Enter');
    await waitUntil(() => client.at() === nova1, 'the jump to the blocked agent');

    // Assert
    assert.equal(client.at(), nova1);
});

test('the preview leaves out the pane you are in and the Claude text box', options, async t => {
    // Arrange: panes that print a screen and wait, as the picker would find them.
    const { tmux, panes: { nova0 } } = await server(t);
    const rule = '─'.repeat(40);
    const show = async (...lines) => {
        const pane = tmux('new-window', '-d', '-P', '-F', '#{pane_id}', '-t', 'nova', `printf '%s\\n' ${lines.map(l => `'${l}'`).join(' ')}; cat`);
        await waitUntil(() => tmux('capture-pane', '-p', '-t', pane).includes(lines.at(-1)), 'the pane to print');
        return pane;
    };
    const preview = (pane, here) => tmux('run-shell', `${script} preview '${pane}' '${here}'`).replace(/\x1b\[[0-9;]*m/g, '');
    const idle = await show('Tests pass.', '', rule, '❯ half a prompt', rule, '  Opus 5 · 12%');
    const asking = await show('Update(a.txt)', rule, 'Do you want to proceed?', '❯ 1. Yes', '  2. No');

    // Act + Assert: neither the box nor the blank lines around it.
    assert.equal(preview(idle, nova0), 'Tests pass.');

    // Act + Assert: a permission prompt is the point of looking.
    assert.match(preview(asking, nova0), /Do you want to proceed\?\n❯ 1\. Yes\n {2}2\. No$/);

    // Act + Assert
    assert.equal(preview(idle, idle).trim(), 'You are in this one.');
});

test('C-a g finds a project with no agent by name and jumps to it', { ...options, skip: skip || noFzf }, async t => {
    // Arrange
    const { attach, tmux, panes: { nova0 } } = await server(t);
    const quiet = tmux('new-session', '-d', '-P', '-F', '#{pane_id}', '-s', 'quiet', 'sh');
    const client = await attach(nova0);

    // Act
    await client.openPicker(4);
    const screen = client.screen();
    await client.type('q', 'u', 'i');
    await waitUntil(() => client.screen().includes('1/4'), 'the search to narrow to one row');
    await client.type('Enter');
    await waitUntil(() => client.at() !== nova0, 'the jump out of the picker');

    // Assert: the headings are shown, and are not a row you can pick.
    assert.match(screen, /state +for +project +directory +branch +model/);
    assert.equal(client.at(), quiet);
});

test('the status watcher starts when only mise shims have node', options, async t => {
    // Arrange: kitty starts tmux without a login shell, so the server's PATH has
    // no mise directories. Reproduce that: tmux itself, the system paths, and
    // node only as a shim under HOME.
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-watch-'));
    const [socket, outer, bin] = ['s', 'o', 'bin'].map(name => path.join(dir, name));
    const shims = path.join(dir, '.local/share/mise/shims');
    for (const made of [bin, shims, path.join(dir, '.config')]) fs.mkdirSync(made, { recursive: true });
    fs.symlinkSync(tmuxDir, path.join(dir, '.config/tmux'));
    fs.symlinkSync(execFileSync('/bin/sh', ['-c', 'command -v tmux'], { encoding: 'utf8' }).trim(), path.join(bin, 'tmux'));
    fs.writeFileSync(path.join(shims, 'node'), `#!/bin/sh\nexec '${process.execPath}' "$@"\n`, { mode: 0o755 });
    const env = { ...process.env, HOME: dir, SHELL: '/bin/sh', PATH: `${bin}:/usr/bin:/bin:/usr/sbin:/sbin` };
    delete env.TMUX;
    delete env.TMUX_PANE;
    t.after(() => {
        for (const s of [outer, socket]) spawnSync('tmux', ['-S', s, 'kill-server'], { stdio: 'ignore' });
        fs.rmSync(dir, { recursive: true, force: true, maxRetries: 10, retryDelay: 50 });
    });

    // Act: #() jobs run only while a client draws the status line.
    execFileSync('tmux', ['-S', socket, '-f', path.join(tmuxDir, 'tmux.conf'), 'new-session', '-d', 'sleep 60'], { env });
    execFileSync('tmux', ['-S', outer, '-f', '/dev/null', 'new-session', '-d', '-x', '120', '-y', '30',
        `tmux -S ${socket} attach`], { env });

    // Assert: the watcher publishes its options. Anchored to the line start:
    // status-right mentions the same names.
    await waitUntil(() => /^@initd-battery /m.test(execFileSync('tmux', ['-S', socket, 'show-options', '-g'],
        { encoding: 'utf8', env })), 'the watcher to publish');
});
