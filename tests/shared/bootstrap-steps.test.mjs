// Every platform's main, and linux/setup.sh's, runs all of its steps in order.
// Each step has its own tests, but those call it directly: a step dropped from
// main, or moved ahead of what it depends on, would pass every one of them.
// Here the real main runs with each function it can call replaced by a recorder.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = path.resolve(fileURLToPath(new URL('../..', import.meta.url)));

function runMain(t, script, setupStatus = 0) {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-steps-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    // linux/bootstrap.sh runs setup.sh as a program, not a function.
    fs.writeFileSync(path.join(home, 'setup.sh'), `#!/bin/bash\necho "step setup.sh"\nexit ${setupStatus}\n`, { mode: 0o755 });
    return spawnSync('bash', ['-c', `
source "$1"
for fn in $(compgen -A function); do
  case "$fn" in main|log|log_*|initd_*) continue ;; esac
  eval "$fn() { echo \\"step $fn\\\${*:+ \\$*}\\"; }"
done
brew() { echo "step brew $1"; }
[[ "$1" == */linux/bootstrap.sh ]] && LINUX_DIR="$HOME"
main
`, 'steps', path.join(root, script)], {
        encoding: 'utf8', env: { PATH: '/usr/bin:/bin', HOME: home, TMPDIR: home, NO_COLOR: '1' },
    });
}

function stepsOf(t, script) {
    const result = runMain(t, script);
    assert.equal(result.status, 0, result.stderr);
    return result.stdout.split('\n').filter(line => line.startsWith('step '))
        .map(line => line.slice(5).replace(`${root}/`, ''))
        .filter(line => !line.startsWith('require_command'));
}

test('macOS bootstrap runs its wrapper steps in order', t => {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-mac-steps-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    const logFile = path.join(home, 'steps.log');
    const result = spawnSync('bash', ['-c', `
source "$1"
for fn in $(compgen -A function); do
  case "$fn" in main|bootstrap_macos|log|log_*|initd_*) continue ;; esac
  eval "$fn() { echo \\"step $fn\\\${*:+ \\$*}\\" >> \\"$STEPS_LOG\\"; }"
done
resolve_env_set() { echo "step resolve_env_set\${*:+ \$*}" >> "$STEPS_LOG"; echo "macos-personal"; }
mise() { echo "step mise $*" >> "$STEPS_LOG"; }
bootstrap_macos personal
`, 'steps', path.join(root, 'macos/bootstrap.sh')], {
        encoding: 'utf8', env: { PATH: '/usr/bin:/bin', HOME: home, TMPDIR: home, NO_COLOR: '1', STEPS_LOG: logFile },
    });
    assert.equal(result.status, 0, result.stderr);
    const steps = fs.readFileSync(logFile, 'utf8').trim().split('\n').map(line => line.slice(5));
    assert.deepEqual(steps, [
        'ensure_user_context',
        'ensure_supported_platform',
        'ensure_mise',
        'ensure_mise_config_link',
        'resolve_env_set personal',
        'mise -E macos-personal bootstrap --upgrade --force-dotfiles --prune-dotfiles --prompt-vars --yes --raw --save-env',
    ]);
});

test('Linux bootstrap runs every step, in order', t => {
    assert.deepEqual(stepsOf(t, 'linux/bootstrap.sh'), [
        'ensure_user_context', 'ensure_fedora', 'queue_listed_packages', 'ensure_video_codecs', 'ensure_gh',
        'ensure_1password', 'ensure_brave', 'queue_docker', 'install_queued_packages', 'ensure_hyprmoncfg',
        'ensure_docker', 'ensure_mise_local', 'ensure_gh_auth', 'sync_fonts', 'setup_git_profile',
        'link_managed_configs linux', 'sync_wallpapers', 'sync_ssh_keys', 'ensure_mise_tools',
        'configure_agent_statuslines', 'setup.sh', 'ensure_fish', 'run_update linux',
    ]);
});

test('a failing setup.sh stops the Linux bootstrap instead of finishing as if it worked', t => {
    const result = runMain(t, 'linux/bootstrap.sh', 7);
    assert.equal(result.status, 7, result.stderr);
    assert.match(result.stdout, /^step setup\.sh$/m);
    assert.doesNotMatch(result.stdout, /step ensure_fish|initd finished/);
});

test('VM bootstrap runs every step, in order', t => {
    assert.deepEqual(stepsOf(t, 'vm/bootstrap.sh'), [
        'ensure_user_context', 'ensure_ubuntu', 'install_packages', 'ensure_trust_store',
        'ensure_security_updates', 'ensure_fish_ppa', 'ensure_docker', 'ensure_gh', 'ensure_mise_local',
        'ensure_gh_auth vm/bootstrap.sh', 'ensure_github_ssh', 'setup_git_profile', 'link_managed_configs vm',
        'ensure_mise_tools', 'configure_agent_statuslines', 'ensure_tmux', 'ensure_fish', 'run_update vm',
    ]);
});

test('Linux setup.sh runs every step, in order', t => {
    assert.deepEqual(stepsOf(t, 'linux/setup.sh'), [
        'install_nerd_font FiraCode Nerd Font FiraCode FiraCode.zip',
        'install_nerd_font Symbols Nerd Font SymbolsNerdFont NerdFontsSymbolsOnly.zip',
        'install_morewaita_icon_theme', 'disable_unused_daemons', 'configure_zram', 'configure_sysctl',
        'configure_journald', 'configure_dnf', 'configure_lid_switch', 'configure_wakeup_sources',
        'configure_wifi_powersave', 'configure_initramfs_bluetooth', 'configure_firewall',
        'check_hyprland_session', 'mask_desktop_user_units', 'configure_user_units', 'apply_gsettings_theme',
        'apply_gsettings_keyboard', 'configure_blueman_headless', 'run_node linux/setup-apps.mjs all',
        'add_user_to_video_group', 'grant_i2c_access',
    ]);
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

test('a mise tool that fails to install warns and lets bootstrap carry on', () => {
    // Act
    const result = spawnSync('bash', ['-c', `set -euo pipefail
source "$1"
ROOT_DIR=/initd
mise() { [[ "$3" != install ]]; }
ensure_mise_tools
echo continued`, 'mise', path.join(root, 'shared/lib/bootstrap.sh')], { encoding: 'utf8' });

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stderr, /mise install did not finish/);
    assert.match(result.stdout, /continued/);
});

// The link tests read their expectations from links.json and mise configs, so
// an entry dropped by accident would leave them green. Start from the files instead.
test('every config and session script in the repo is linked or installed by something', () => {
    // Arrange
    const read = file => fs.readFileSync(path.join(root, file), 'utf8');
    const miseDir = 'shared/configs/mise/.config/mise';
    const miseConfigs = fs.readdirSync(path.join(root, miseDir))
        .filter(name => name.endsWith('.toml') && !name.endsWith('.local.toml'))
        .map(name => `${miseDir}/${name}`);
    const users = ['shared/links.json', 'linux/links.json', 'vm/links.json', ...miseConfigs,
        'macos/bootstrap.sh', 'macos/hooks.sh', 'linux/setup.sh', 'linux/setup-apps.mjs',
        'shared/lib/bootstrap.sh'].map(read).join('\n')
        .replaceAll('${CONFIGS_DIR}', 'linux/configs');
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
