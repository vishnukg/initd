// start-tmux.sh is what every kitty window runs. These use the real tmux and
// fish, with a temporary HOME and socket directory.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../..', import.meta.url));
const script = path.join(root, 'shared/configs/kitty/.config/kitty/start-tmux.sh');
const missing = command => spawnSync(command, ['--version']).error && `${command} is not installed`;
const noFish = missing('fish');
const noTmux = missing('tmux') || (process.env.INITD_TEST_TMUX !== '1' && 'set INITD_TEST_TMUX=1');

function sandbox(t) {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-kitty-'));
    fs.mkdirSync(path.join(home, '.config/fish'), { recursive: true });
    const env = { ...process.env, HOME: home, TMUX_TMPDIR: home, XDG_CONFIG_HOME: path.join(home, '.config'), SHELL: '/bin/sh' };
    for (const name of ['TMUX', 'TMUX_PANE', 'INITD_TMUX_AUTO_ATTACH']) delete env[name];
    const outer = path.join(home, 'outer');
    t.after(() => {
        for (const args of [['-S', outer], []]) spawnSync('tmux', [...args, 'kill-server'], { env, stdio: 'ignore' });
        fs.rmSync(home, { recursive: true, force: true, maxRetries: 10, retryDelay: 50 });
    });
    return {
        home, env,
        // A pane of an outer server stands in for a kitty window: a real terminal.
        openWindow() {
            const running = spawnSync('tmux', ['-S', outer, 'has-session'], { env }).status === 0;
            execFileSync('tmux', ['-S', outer, '-f', '/dev/null', ...(running ? ['new-window'] : ['new-session', '-d']),
                `env -u TMUX -u TMUX_PANE /bin/sh '${script}'`], { env });
        },
        showing: () => spawnSync('tmux', ['-S', outer, 'display-message', '-p', '#{pane_current_command}'], { env, encoding: 'utf8' }).stdout.trim(),
    };
}
async function until(check, ms = 8000) {
    const end = Date.now() + ms;
    while (!check() && Date.now() < end) await new Promise(resolve => setTimeout(resolve, 50));
}
const sessions = env => spawnSync('tmux', ['list-sessions', '-F', '#{session_name}:#{session_attached}'], { env, encoding: 'utf8' }).stdout.trim();

for (const { name, prepare } of [
    { name: 'the environment', prepare: ({ env }) => { env.INITD_TMUX_AUTO_ATTACH = '0'; } },
    { name: 'local.env.fish', prepare: ({ home }) => fs.writeFileSync(
        path.join(home, '.config/fish/local.env.fish'), 'set -gx INITD_TMUX_AUTO_ATTACH 0 # no tmux here\n') },
]) {
    test(`turned off in ${name}, kitty opens fish and starts no tmux`, { skip: noFish || noTmux, timeout: 20000 }, async t => {
        // Arrange: a session is waiting, which kitty would otherwise take over.
        const box = sandbox(t);
        execFileSync('tmux', ['new-session', '-d', '-s', 'waiting', 'sleep 60'], { env: box.env });
        prepare(box);

        // Act
        box.openWindow();
        await until(() => box.showing() === 'fish');

        // Assert
        assert.equal(box.showing(), 'fish');
        assert.equal(sessions(box.env), 'waiting:0');
    });
}

test('a tmux that cannot attach leaves a usable fish', { skip: noFish || noTmux }, t => {
    // Arrange: with no terminal, tmux refuses to attach. Fish then reads stdin,
    // so its version in the output shows the script fell back to it.
    const { env } = sandbox(t);

    // Act
    const result = spawnSync('/bin/sh', [script], { env, input: 'echo fish $FISH_VERSION\n', encoding: 'utf8', timeout: 15000 });

    // Assert
    assert.match(result.stdout, /^fish \d/m);
});

test('kitty takes over an unattached session and otherwise makes a new one', { skip: noTmux, timeout: 20000 }, async t => {
    // Arrange
    const { env, openWindow } = sandbox(t);
    execFileSync('tmux', ['new-session', '-d', '-s', 'waiting', 'sleep 60'], { env });

    // Act
    openWindow();
    await until(() => sessions(env) === 'waiting:1');
    const afterFirst = sessions(env);
    openWindow();
    await until(() => /^\d+:1$/m.test(sessions(env)));
    const afterSecond = sessions(env);

    // Assert
    assert.equal(afterFirst, 'waiting:1');
    assert.match(afterSecond, /^\d+:1\nwaiting:1$/);
});

test('fish and kitty choose the session the same way', () => {
    // Arrange
    const choice = file => fs.readFileSync(path.join(root, file), 'utf8')
        .match(/tmux start-server \\; if-shell -F '([^']+)' '?attach-session'? '?new-session'?/)?.[1];

    // Act
    const [kitty, fish] = [choice('shared/configs/kitty/.config/kitty/start-tmux.sh'), choice('shared/configs/fish/.config/fish/config.fish')];

    // Assert
    assert.ok(kitty);
    assert.equal(kitty, fish);
});
