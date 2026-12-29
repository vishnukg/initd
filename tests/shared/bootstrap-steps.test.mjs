// Every platform wrapper runs its mise bootstrap & update lifecycle in order,
// refuses to run as root, and accounts for every config and session script in
// the repository.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = path.resolve(fileURLToPath(new URL('../..', import.meta.url)));

function runWrapperSteps(t, platform, args, { savedEnv = false } = {}) {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), `initd-${platform}-steps-`));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    const logFile = path.join(home, 'steps.log');
    if (savedEnv) {
        fs.mkdirSync(path.join(home, '.config/mise'), { recursive: true });
        fs.writeFileSync(path.join(home, '.config/mise/miserc.local.toml'), `env = ["${platform}-personal"]\n`);
    }
    const result = spawnSync('bash', ['-c', `
source "$1"
for fn in $(compgen -A function); do
  case "$fn" in dispatch_mise_bootstrap_cli|run_mise_bootstrap|run_mise_update|has_saved_env|mise_can_self_update|log|log_*|initd_*|usage) continue ;; esac
  eval "$fn() { echo \\"step $fn\\\${*:+ \\$*}\\" >> \\"$STEPS_LOG\\"; }"
done
resolve_env_set() { echo "step resolve_env_set\${*:+ \$*}" >> "$STEPS_LOG"; echo "${platform}-personal"; }
mise_can_self_update() { return 0; }
mise() { echo "step mise $*" >> "$STEPS_LOG"; }
dispatch_mise_bootstrap_cli "${platform}" ${args}
`, 'steps', path.join(root, `${platform}/bootstrap.sh`)], {
        encoding: 'utf8',
        env: { PATH: '/usr/bin:/bin', HOME: home, TMPDIR: home, NO_COLOR: '1', STEPS_LOG: logFile },
    });
    assert.equal(result.status, 0, result.stderr);
    return fs.readFileSync(logFile, 'utf8').trim().split('\n').map(line => line.slice(5));
}

for (const [platform, hasPrepare] of [['macos', true], ['linux', false], ['vm', false]]) {
    test(`${platform} bootstrap runs its wrapper steps in order`, t => {
        // Act
        const steps = runWrapperSteps(t, platform, 'personal');

        // Assert
        assert.deepEqual(steps, [
            'ensure_user_context',
            'ensure_supported_platform',
            ...(hasPrepare ? ['prepare_platform_env'] : []),
            'ensure_mise_local',
            'ensure_mise_config_link',
            `resolve_env_set ${platform} personal`,
            `mise -E ${platform}-personal bootstrap --upgrade --force-dotfiles --prune-dotfiles --prompt-vars --yes --raw --save-env`,
        ]);
    });
}

for (const [platform, hasPrepare, hasPre] of [['macos', true, false], ['linux', false, false], ['vm', false, true]]) {
    test(`${platform} --update runs its wrapper steps in order`, t => {
        // Act
        const steps = runWrapperSteps(t, platform, '--update', { savedEnv: true });

        // Assert
        assert.deepEqual(steps, [
            'ensure_user_context',
            'ensure_supported_platform',
            ...(hasPrepare ? ['prepare_platform_env'] : []),
            'ensure_mise_local',
            'ensure_mise_config_link',
            ...(hasPre ? ['pre_update_platform'] : []),
            'mise bootstrap --self-update --upgrade --force-dotfiles --prune-dotfiles --yes --raw',
            'post_update_platform',
        ]);
    });
}

test('ensure_mise_local upgrades an older mise that lacks mise bootstrap subcommands', t => {
    // Arrange
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-old-mise-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    const bin = path.join(home, 'bin');
    const log = path.join(home, 'calls.log');
    fs.mkdirSync(bin);
    fs.writeFileSync(path.join(bin, 'mise'), [
        '#!/bin/bash',
        'echo "mise $*" >> "$CALLS_LOG"',
        '[[ "$1" == bootstrap ]] && exit 2',
        'exit 0',
    ].join('\n'), { mode: 0o755 });

    // Act
    const result = spawnSync('bash', ['-c', 'source "$1"\nensure_mise_local', 'upgrade', path.join(root, 'shared/lib/bootstrap.sh')], {
        encoding: 'utf8',
        env: { PATH: `${bin}:/usr/bin:/bin`, HOME: home, NO_COLOR: '1', CALLS_LOG: log },
    });

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.ok(fs.readFileSync(log, 'utf8').includes('mise self-update --yes'));
});

test('bootstrap refuses to run as root', () => {
    // Arrange: EUID is read-only in bash, so the check runs with it renamed.
    const script = `source "$1"
eval "$(declare -f ensure_user_context | sed 's/EUID/FAKE_EUID/')"
FAKE_EUID="$2"
ensure_user_context
echo continued`;
    const run = uid => spawnSync('bash', ['-c', script, 'root', path.join(root, 'shared/lib/bootstrap.sh'), uid], { encoding: 'utf8' });

    // Act
    const [asRoot, asUser] = [run('0'), run('1000')];

    // Assert
    assert.equal(asRoot.status, 1);
    assert.match(asRoot.stderr, /Do not run bootstrap with sudo/);
    assert.equal(asRoot.stdout, '');
    assert.equal(asUser.stdout, 'continued\n', asUser.stderr);
});

// Start from every config and session script on disk so an entry dropped from
// the mise configs or hooks cannot slip past tests that only read the configs.
test('every config and session script in the repo is linked or installed by something', () => {
    // Arrange
    const read = file => fs.readFileSync(path.join(root, file), 'utf8');
    const miseDir = 'shared/configs/mise/.config/mise';
    const miseConfigs = fs.readdirSync(path.join(root, miseDir))
        .filter(name => name.endsWith('.toml') && !name.endsWith('.local.toml'))
        .map(name => `${miseDir}/${name}`);
    const users = [
        ...miseConfigs,
        'macos/bootstrap.sh', 'macos/hooks.sh',
        'linux/bootstrap.sh', 'linux/hooks.sh', 'linux/setup-apps.mjs',
        'vm/bootstrap.sh', 'vm/hooks.sh',
        'shared/lib/bootstrap.sh',
    ].map(read).join('\n');
    const children = dir => fs.readdirSync(path.join(root, dir)).filter(name => !name.startsWith('.'));
    const paths = [
        ...children('shared/configs').map(name => `configs/${name}`),
        ...children('linux/configs').filter(name => name !== 'systemd').map(name => `configs/${name}`),
        ...children('linux/configs/systemd/user').map(name => `configs/systemd/user/${name}`),
        ...children('linux/scripts').map(name => `scripts/${name}`),
    ];

    // Act
    const unused = paths.filter(item => !new RegExp(`${item.replace(/[.]/g, '\\.')}["'/\`]`).test(users));

    // Assert
    assert.ok(paths.length > 30, paths.join('\n'));
    assert.deepEqual(unused, []);
});
