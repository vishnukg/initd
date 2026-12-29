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
  case "$fn" in dispatch_mise_bootstrap_cli|run_mise_bootstrap|run_mise_update|has_saved_env|log|log_*|initd_*|usage) continue ;; esac
  eval "$fn() { echo \\"step $fn\\\${*:+ \\$*}\\" >> \\"$STEPS_LOG\\"; }"
done
resolve_env_set() { echo "step resolve_env_set\${*:+ \$*}" >> "$STEPS_LOG"; echo "${platform}-personal"; }
mise() { echo "step mise $*" >> "$STEPS_LOG"; }
dispatch_mise_bootstrap_cli "${platform}" ${args}
`, 'steps', path.join(root, `${platform}/bootstrap.sh`)], {
        encoding: 'utf8',
        env: { PATH: '/usr/bin:/bin', HOME: home, TMPDIR: home, NO_COLOR: '1', STEPS_LOG: logFile },
    });
    assert.equal(result.status, 0, result.stderr);
    return fs.readFileSync(logFile, 'utf8').trim().split('\n').map(line => line.slice(5));
}

for (const [platform, arg, hasPrepare] of [['macos', 'personal', true], ['linux', '', false], ['vm', '', false]]) {
    test(`${platform} bootstrap runs its wrapper steps in order`, t => {
        // Act
        const steps = runWrapperSteps(t, platform, arg);

        // Assert
        assert.deepEqual(steps, [
            'ensure_user_context',
            'ensure_supported_platform',
            ...(hasPrepare ? ['prepare_platform_env'] : []),
            'ensure_mise_local',
            'ensure_mise_config_link',
            arg ? `resolve_env_set ${platform} ${arg}` : `resolve_env_set ${platform}`,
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

// The runners are stubbed, so a parser bug cannot start a real bootstrap here.
function parse(platform, ...args) {
    return spawnSync('bash', ['-c', `source "$1"; shift
run_mise_bootstrap() { echo "bootstrap $*"; }
run_mise_update() { echo "update $*"; }
dispatch_mise_bootstrap_cli "$@"`, 'parse', path.join(root, `${platform}/bootstrap.sh`), platform, ...args], {
        encoding: 'utf8', env: { PATH: '/usr/bin:/bin', HOME: os.tmpdir(), NO_COLOR: '1' },
    });
}

for (const [platform, args, expected] of [
    ['macos', [], 'bootstrap macos'],
    ['macos', ['personal'], 'bootstrap macos personal'],
    ['macos', ['work'], 'bootstrap macos work'],
    ['macos', ['--update'], 'update macos'],
    ['linux', [], 'bootstrap linux'],
    ['vm', ['--update'], 'update vm'],
]) {
    test(`${platform}/bootstrap.sh ${args.join(' ')} runs "${expected}"`, () => {
        // Act
        const result = parse(platform, ...args);

        // Assert
        assert.equal(result.status, 0, result.stderr);
        assert.equal(result.stdout.trim(), expected);
    });
}

for (const [platform, args, named] of [
    ['macos', ['windows'], 'windows'],
    ['macos', ['personal', 'extra'], 'personal extra'],
    ['macos', ['--update', 'work'], 'work'],
    ['linux', ['personal'], 'personal'],
    ['vm', ['work'], 'work'],
    ['vm', [''], ''],
]) {
    test(`${platform}/bootstrap.sh refuses "${args.join(' ')}" and runs nothing`, () => {
        // Act
        const result = parse(platform, ...args);

        // Assert
        assert.equal(result.status, 1);
        assert.equal(result.stdout, '');
        assert.match(result.stderr, new RegExp(`Unknown argument: ${named}\n`));
        assert.match(result.stderr, /Usage: bootstrap\.sh/);
    });
}

test('--help prints one usage for bootstrap.sh and update.sh, offering a profile only to bootstrap.sh', () => {
    // Act
    const [bootstrap, update] = [parse('macos', '--help'), parse('vm', '--update', '-h')];

    // Assert
    assert.equal(bootstrap.status, 0);
    assert.match(bootstrap.stdout, /^Usage: bootstrap\.sh \[macos\|linux\|vm\] \[personal\|work\]$/m);
    assert.match(bootstrap.stdout, /^ +update\.sh \[macos\|linux\|vm\]$/m);
    assert.equal(update.stdout, bootstrap.stdout);
});

// Naming a platform skips detection, so each wrapper's own guard is what stops
// the wrong bootstrap from installing anything.
for (const platform of process.platform === 'darwin' ? ['linux', 'vm'] : ['macos']) {
    test(`the ${platform} bootstrap refuses this ${process.platform} host`, () => {
        // Act
        const result = spawnSync('bash', ['-c', 'source "$1"\nensure_supported_platform\necho continued', 'guard', path.join(root, `${platform}/bootstrap.sh`)], { encoding: 'utf8' });

        // Assert
        assert.equal(result.status, 1);
        assert.equal(result.stdout, '');
        assert.match(result.stderr, /only supports|requires Apple Silicon/);
    });
}

// Runs ensure_mise_local with fake mise binaries. `local` and `other` are the
// versions in ~/.local/bin and in a package manager's directory ahead of it on
// PATH. The fake curl prints an installer that writes a current mise.
function ensureMise(t, { local, other, selfUpdate = 0 }) {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-mise-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    const [localBin, otherBin, tools] = ['.local/bin', 'brew/bin', 'tools'].map(dir => path.join(home, dir));
    const log = path.join(home, 'calls.log');
    for (const dir of [localBin, otherBin, tools]) fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(log, '');
    const fake = (dir, version) => fs.writeFileSync(path.join(dir, 'mise'), [
        '#!/bin/bash',
        `[[ "$1" == --version ]] && { echo "${version} test-arch (2026-12-01)"; exit 0; }`,
        `echo "$0 $*" >> "$CALLS_LOG"`,
        `exit ${selfUpdate}`,
    ].join('\n'), { mode: 0o755 });
    if (local) fake(localBin, local);
    if (other) fake(otherBin, other);
    fs.writeFileSync(path.join(tools, 'curl'), `#!/bin/bash
echo "curl $*" >> "$CALLS_LOG"
echo 'printf "#!/bin/sh\\necho 2026.12.99\\n" > "$MISE_INSTALL_PATH"; chmod +x "$MISE_INSTALL_PATH"'
`, { mode: 0o755 });
    const result = spawnSync('bash', ['-c', 'set -euo pipefail\nsource "$1"\nensure_mise_local\necho "using $(command -v mise)"', 'mise', path.join(root, 'shared/lib/bootstrap.sh')], {
        encoding: 'utf8',
        env: { PATH: `${tools}:${otherBin}:${localBin}:/usr/bin:/bin`, HOME: home, NO_COLOR: '1', CALLS_LOG: log },
    });
    const calls = fs.readFileSync(log, 'utf8');
    return { ...result, calls, localMise: path.join(localBin, 'mise'), otherMise: path.join(otherBin, 'mise') };
}

test('ensure_mise_local keeps a current standalone mise', t => {
    // Act
    const result = ensureMise(t, { local: '2026.12.16' });

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.calls, '');
    assert.equal(result.stderr, '');
    assert.match(result.stdout, /already installed/);
});

test('ensure_mise_local self-updates a standalone mise too old for the config', t => {
    // Act: 9 sorts after 16 as text, so this also checks the version ordering.
    const result = ensureMise(t, { local: '2026.12.9' });

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.calls, `${result.localMise} self-update --yes\n`);
    assert.match(result.stdout, /2026\.12\.9 is older than 2026\.12\.16/);
});

test('ensure_mise_local reinstalls when the self-update fails', t => {
    // Act
    const result = ensureMise(t, { local: '2026.12.9', selfUpdate: 1 });

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.calls, /self-update --yes\ncurl .*https:\/\/mise\.run\n$/);
});

test('ensure_mise_local installs the standalone mise beside a package-managed one and uses it', t => {
    // Act: even a current version, since that copy cannot update itself.
    const result = ensureMise(t, { other: '2026.12.20' });

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.calls, /^curl .*https:\/\/mise\.run\n$/);
    assert.ok(result.stdout.includes(`${result.otherMise} is not the standalone mise`), result.stdout);
    assert.ok(result.stdout.endsWith(`using ${result.localMise}\n`), result.stdout);
    assert.ok(result.stderr.includes(`Another mise is installed: ${result.otherMise}.`), result.stderr);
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
