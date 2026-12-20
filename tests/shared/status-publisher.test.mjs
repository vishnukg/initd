import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { refresh, createStatusPublisher } from '../../shared/configs/tmux/.config/tmux/tmux.mjs';
import { agentPill, claudeValue, gitPill, readGitBranch } from '../../shared/configs/tmux/.config/tmux/status-renderer.mjs';

// Decode the same argv framing tmux receives, for readable batch assertions.
function tmuxCommands(args) {
    const commands = [[]];
    for (const arg of args) {
        if (arg === ';') commands.push([]);
        else commands.at(-1).push(arg);
    }
    return commands;
}

for (const command of ['fish', 'constructor', 'toString', '__proto__']) {
    test(`agentPill does not style unrecognized command ${command}`, () => {
        // Arrange
        const paneCommand = command;

        // Act
        const rendered = agentPill(paneCommand);

        // Assert
        assert.equal(rendered, '');
    });
}

test('Claude can show its model without rate limits and strips tmux formatting', () => {
    // Arrange
    const plain = { model: { display_name: 'Sonnet' } };
    const withFormatting = { model: { display_name: '#[bg=red]\nSonnet' } };

    // Act
    const modelOnly = claudeValue(plain);
    const sanitized = claudeValue(withFormatting);

    // Assert
    assert.equal(modelOnly, 'Sonnet');
    assert.equal(sanitized, '[bg=red]Sonnet');
});

for (const { name, five, week, budget, expected } of [
    { name: 'near-tied quiet week keeps five-hour quota', five: [19, 20000], week: [21, 200000], expected: 'Opus 5 · 19% · 4h0m' },
    { name: 'fuller week above threshold escalates', five: [7, 20000], week: [62, 200000], expected: 'Opus 5 · 62% week · 2d6h' },
    { name: 'nearly exhausted five-hour quota wins', five: [95, 20000], week: [62, 200000], expected: 'Opus 5 · 95% · 4h0m' },
    { name: 'fuller budget escalates', budget: [88, 20000], five: [19, 20000], week: [21, 200000], expected: 'Opus 5 · 88% budget · 4h0m' },
    { name: 'quiet budget keeps five-hour quota', budget: [30, 20000], five: [19, 20000], expected: 'Opus 5 · 19% · 4h0m' },
    { name: 'week is shown without five-hour quota', week: [21, 200000], expected: 'Opus 5 · 21% week · 2d6h' },
    { name: 'expired five-hour quota is ignored', five: [99, 5000], week: [21, 200000], expected: 'Opus 5 · 21% week · 2d6h' },
    { name: 'negative usage is ignored', five: [-1, 20000], expected: 'Opus 5' },
    { name: 'nonnumeric usage is ignored', five: ['19', 20000], expected: 'Opus 5' },
]) {
    test(`Claude quota selection: ${name}`, () => {
        // Arrange
        const limit = values => values && { used_percentage: values[0], resets_at: values[1] };
        const data = { model: { display_name: 'Opus 5' }, rate_limits: {
            five_hour: limit(five), seven_day: limit(week), spend_limit: limit(budget),
        } };

        // Act
        const rendered = claudeValue(data, 5600);

        // Assert
        assert.equal(rendered, expected);
    });
}

test('discovery and publishing share a snapshot and recheck ownership each cycle', async () => {
    // Arrange
    const snapshot = [['%1', '1', '10', 'claude', '/repo', '1']];
    const records = new Map();
    const sent = [];
    let scans = 0;
    const commandsRun = [];
    const runCommand = async (command, args) => {
        commandsRun.push(args[0]);
        if (command === 'tmux' && args[0] === 'set-option') sent.push(...tmuxCommands(args));
        return '';
    };
    const io = {
        run: runCommand,
        processes: async () => { scans++; return []; },
        atomic: (file, value) => records.set(path.basename(file), value),
    };

    // Act
    const publish = createStatusPublisher(runCommand,
        (server, root) => records.get(`pane-${server}-${root}`), async () => '', () => {});
    for (let tick = 0; tick < 2; tick++) {
        await refresh(io, snapshot);
        await publish(undefined, snapshot);
    }

    // Assert
    assert.equal(scans, 2, 'ownership must not be cached across cycles');
    assert.match(records.get('pane-1-10'), /\nclaude\nclaude\n$/);
    assert.ok(sent.some(args => args.includes('@initd-agent') && args.at(-1) === 'claude'));

    // Act
    await refresh(io, []);
    await publish(undefined, []);

    // Assert
    assert.equal(scans, 2, 'an empty snapshot must not trigger discovery');
    assert.ok(!commandsRun.includes('list-panes'), 'the supplied snapshot needs no extra query');
});

test('publisher renders every pill and sends well-formed set-option commands', async () => {
    // Arrange
    const sent = [];
    const runCommand = async (command, args) => {
        if (command === 'tmux' && args[0] === 'list-panes') return '%1\t100\t200\tclaude\t/repo\t1\n';
        if (command === 'git' && args.includes('symbolic-ref')) return 'main\n';
        if (command === 'tmux') sent.push(args);
        return '';
    };
    const now = 1000;

    // Act
    const publish = createStatusPublisher(runCommand, () => `${now}\nclaude\nOpus 5 · 12%\n`, async () => '87%', () => {});
    await publish(now);

    // Assert
    // Every option change goes in one invocation, as a ';'-separated sequence.
    assert.equal(sent.length, 1);

    const commands = tmuxCommands(sent[0]);

    assert.ok(commands.length > 1);

    // tmux rejects an option change that does not name the set-option command.
    for (const args of commands) {
        assert.equal(args[0], 'set-option');
    }
    const option = name => commands.find(args => args.includes(name))?.at(-1) ?? '';

    assert.match(option('@initd-battery'), /87%/);
    assert.match(option('@initd-agent-pill'), /Opus 5 · 12%/);
    assert.match(option('@initd-git-pill'), /main/);
    assert.deepEqual(commands.find(args => args.includes('@initd-agent'))?.slice(0, 4), ['set-option', '-p', '-t', '%1']);
});

test('a pane path of exactly ";" is escaped so it cannot split the command sequence', async () => {
    // Arrange
    let sent = [];
    const runCommand = async (command, args) => {
        if (command === 'tmux' && args[0] === 'list-panes') return '%1\t100\t200\tclaude\t;\t1\n';
        if (command === 'tmux') sent = args;
        return '';
    };

    // Act
    await createStatusPublisher(runCommand, () => '', async () => '', () => {})(1000);

    // Assert
    const directory = sent[sent.indexOf('@initd-directory') + 1];

    assert.equal(directory, '\\;', 'a bare ; would start a new tmux command');

    const commands = tmuxCommands(sent);

    assert.ok(commands.every(args => args[0] === 'set-option'),
        'a value must not become a separate tmux command');
    assert.deepEqual(commands.find(args => args.includes('@initd-directory')),
        ['set-option', '-p', '-t', '%1', '@initd-directory', '\\;']);
});

test('publisher skips unchanged writes, caches Git, and refreshes new directories immediately', async () => {
    // Arrange
    const calls = [];
    let directory = '/repo';
    let branch = 'main';
    const runCommand = async (command, args) => {
        calls.push([command, args[0]]);
        if (command === 'git') return branch;
        if (args[0] === 'list-panes') return `%1\t100\t200\tfish\t${directory}\t1\n%2\t100\t201\tfish\t${directory}\t0\n`;
        return '';
    };

    // Act
    const publish = createStatusPublisher(runCommand, () => '', async () => '', () => {});
    await publish(1000);

    // Arrange
    calls.length = 0;

    // Act
    await publish(1000.5);

    // Assert
    assert.deepEqual(calls, [['tmux', 'list-panes']]);

    // Arrange
    branch = 'feature';
    calls.length = 0;

    // Act
    await publish(1003);

    // Assert
    assert.equal(calls.filter(([cmd]) => cmd === 'git').length, 1, 'shared directory queried once');
    assert.ok(calls.some(([, action]) => action === 'set-option'));

    // Arrange
    directory = '/new';
    calls.length = 0;

    // Act
    await publish(1003.5);

    // Assert
    assert.equal(calls.filter(([cmd]) => cmd === 'git').length, 1);
});

test('publisher retries option changes after a failed tmux batch', async () => {
    // Arrange
    let attempts = 0;

    // Act
    const publish = createStatusPublisher(async (command, args) => {
        if (args[0] === 'list-panes') return '%1\t100\t200\tfish\t/repo\t1\n';
        if (args[0] === 'set-option' && ++attempts === 1) throw new Error('server unavailable');
        return '';
    }, () => '', async () => '', () => {});
    const operation = publish(1000);

    // Assert
    await assert.rejects(operation, /server unavailable/);

    // Act
    await publish(1000.5);

    // Assert
    assert.equal(attempts, 2);
});

// The pill text sits between tmux style directives, so assertions read the
// value out of the rendered pill rather than matching the whole escape soup.
function pillText(rendered) {
    return rendered.match(/#\[fg=#\{@c-text\}\](.*?) #\[/)?.[1] ?? null;
}

test('the Git pill falls back to a detached HEAD and renders nothing outside a repository', async () => {
    // Arrange
    const asked = [];
    const repository = async (_command, args) => {
        asked.push(args[2]);
        return args.includes('symbolic-ref') ? 'main\n' : 'abc1234\n';
    };
    const detached = async (_command, args) => (args.includes('symbolic-ref') ? '' : 'abc1234\n');
    const bare = async () => '';

    // Act
    const onBranch = await gitPill('/repo', repository);

    // Assert
    assert.equal(pillText(onBranch), 'main');
    assert.deepEqual(asked, ['symbolic-ref'], 'a named branch must not also cost a rev-parse');

    // Act
    const detachedHead = await gitPill('/repo', detached);

    // Assert
    assert.equal(pillText(detachedHead), 'abc1234');

    // Act
    const outsideRepository = await gitPill('/tmp', bare);

    // Assert
    assert.equal(outsideRepository, '', 'a directory with no HEAD gets no pill at all');
});

for (const { name, branch, expected } of [
    { name: 'a branch at the limit is untouched', branch: 'b'.repeat(28), expected: 'b'.repeat(28) },
    { name: 'a longer branch is elided', branch: 'b'.repeat(29), expected: 'b'.repeat(27) + '…' },
    // [...string] counts code points, so an astral branch name is measured in
    // characters: counting UTF-16 units would elide this one at half its length.
    { name: 'astral characters count once each', branch: '🌱'.repeat(28), expected: '🌱'.repeat(28) },
    { name: 'astral characters are elided whole', branch: '🌱'.repeat(29), expected: '🌱'.repeat(27) + '…' },
    // A '#' would open a tmux format specifier inside the status line.
    { name: 'tmux formatting is stripped before measuring', branch: '#feature/one', expected: 'feature/one' },
]) {
    test(`Git pill: ${name}`, async () => {
        // Arrange
        const runCommand = async () => `${branch}\n`;

        // Act
        const rendered = await gitPill('/repo', runCommand);

        // Assert
        assert.equal(pillText(rendered), expected);
    });
}

test('native .git/HEAD reader resolves branches, subdirs, detached HEADs, worktrees, and non-repos', async t => {
    // Arrange
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-git-head-'));
    t.after(() => fs.rmSync(root, { recursive: true, force: true }));

    const repo = path.join(root, 'repo');
    const subdir = path.join(repo, 'nested/deep');
    fs.mkdirSync(path.join(repo, '.git'), { recursive: true });
    fs.mkdirSync(subdir, { recursive: true });
    fs.writeFileSync(path.join(repo, '.git/HEAD'), 'ref: refs/heads/feat/fast-term\n');

    const detached = path.join(root, 'detached');
    fs.mkdirSync(path.join(detached, '.git'), { recursive: true });
    fs.writeFileSync(path.join(detached, '.git/HEAD'), 'a1b2c3d4e5f6789012345678901234567890abcd\n');

    const wtGitDir = path.join(repo, '.git/worktrees/wt');
    const worktree = path.join(root, 'worktree');
    fs.mkdirSync(wtGitDir, { recursive: true });
    fs.mkdirSync(worktree, { recursive: true });
    fs.writeFileSync(path.join(wtGitDir, 'HEAD'), 'ref: refs/heads/wt-branch\n');
    fs.writeFileSync(path.join(worktree, '.git'), `gitdir: ${wtGitDir}\n`);

    const nonRepo = path.join(root, 'plain');
    fs.mkdirSync(nonRepo, { recursive: true });

    // Act + Assert
    assert.equal(readGitBranch(repo), 'feat/fast-term');
    assert.equal(readGitBranch(subdir), 'feat/fast-term');
    assert.equal(pillText(await gitPill(subdir)), 'feat/fast-term');
    assert.equal(readGitBranch(detached), 'a1b2c3d');
    assert.equal(readGitBranch(worktree), 'wt-branch');
    assert.equal(readGitBranch(nonRepo), '');
    assert.equal(await gitPill(nonRepo), '');
});
