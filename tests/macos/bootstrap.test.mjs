// macOS bootstrap, hooks, and real mise configuration tests.
// Exercises:
//   1. Declarative mise config & dotfiles against the real `mise` binary in a
//      disposable $HOME (env sets, symlinks, backups, personal -> work pruning,
//      git_email template, keyboard defaults, MDM cask skips, hook ordering).
//   2. Every macOS-specific helper in macos/hooks.sh (1Password socket, local
//      fonts copy, legacy Colima handover, Docker config, ncurses terminfo,
//      Claude prescan).
//   3. The thin macos/bootstrap.sh wrapper (platform guard, ~/.config/mise
//      linking/backup, legacy git profile migration, profile selection, update).
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = path.resolve(fileURLToPath(new URL('../..', import.meta.url)));
const miseConfigSource = path.join(root, 'shared/configs/mise/.config/mise');
const hasMise = spawnSync('mise', ['--version'], { encoding: 'utf8' }).status === 0;
const noMise = !hasMise && 'mise is not installed';

// Shared stub dispatcher to avoid macOS scanning a freshly written script per
// stub executable (~250ms per unique file on Darwin).
const stubRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-macos-stubs-'));
after(() => fs.rmSync(stubRoot, { recursive: true, force: true }));
const stubScript = path.join(stubRoot, 'stub.sh');
fs.writeFileSync(stubScript, [
    '#!/bin/bash',
    'name="${0##*/}"',
    'printf \'%s\\n\' "$name $*" >> "$INITD_STUB_LOG"',
    'behavior="INITD_STUB_${name//-/_}"',
    'eval "${!behavior:-}"',
    '',
].join('\n'), { mode: 0o755 });

function scriptFixture(t, scriptRel) {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-macos-test-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    const bin = path.join(home, 'bin');
    const callLog = path.join(home, 'calls.log');
    const behaviors = {};
    fs.mkdirSync(bin, { recursive: true });
    return {
        home,
        bin,
        stub(name, body = '', directory = bin) {
            fs.mkdirSync(directory, { recursive: true });
            fs.symlinkSync(stubScript, path.join(directory, name));
            behaviors[`INITD_STUB_${name.replaceAll('-', '_')}`] = body;
        },
        calls() {
            return fs.existsSync(callLog) ? fs.readFileSync(callLog, 'utf8').trim().split('\n') : [];
        },
        run(code, env = {}) {
            return spawnSync('bash', ['-c', 'source "$1"\n' + code, 'fixture', path.join(root, scriptRel)], {
                env: {
                    ...process.env, HOME: home, BACKUP_ROOT: path.join(home, 'backup'),
                    NO_COLOR: '1', PATH: `${bin}:${process.env.PATH}`,
                    INITD_STUB_LOG: callLog, ...behaviors, ...env,
                },
                encoding: 'utf8', timeout: 10000,
            });
        },
    };
}

// Isolated HOME with ~/.config/mise linked to this repo's mise config dir so
// real `mise` commands run without touching the developer's home or state.
function miseFixture(t) {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-mise-macos-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    fs.mkdirSync(path.join(home, '.config'), { recursive: true });
    fs.symlinkSync(miseConfigSource, path.join(home, '.config/mise'));
    const env = {
        ...process.env,
        HOME: home,
        XDG_CONFIG_HOME: path.join(home, '.config'),
        XDG_DATA_HOME: path.join(home, '.local/share'),
        XDG_STATE_HOME: path.join(home, '.local/state'),
        XDG_CACHE_HOME: path.join(home, '.cache'),
        INITD_ROOT: root,
        MISE_DOTFILES_ROOT: root,
        GIT_CONFIG_GLOBAL: '/dev/null',
        GIT_CONFIG_NOSYSTEM: '1',
        NO_COLOR: '1',
    };
    for (const key of ['MISE_CONFIG_DIR', 'MISE_GLOBAL_CONFIG_FILE', 'MISE_DATA_DIR', 'MISE_STATE_DIR', 'MISE_CACHE_DIR', 'MISE_ENV']) {
        delete env[key];
    }
    const mise = (...args) => spawnSync('mise', args, { env, cwd: home, encoding: 'utf8', timeout: 15000 });
    const trusted = mise('trust', '--all', path.join(home, '.config/mise'));
    assert.equal(trusted.status, 0, trusted.stderr);
    return { home, env, mise };
}

// ── Real mise config & dotfiles integration ───────────────────────────────────

test('miserc.toml loads the expected layered config files for macos-personal and macos-work', { skip: noMise }, t => {
    const f = miseFixture(t);

    const personal = f.mise('-E', 'macos-personal', 'config', 'ls');
    const work = f.mise('-E', 'macos-work', 'config', 'ls');

    assert.equal(personal.status, 0, personal.stderr);
    assert.equal(work.status, 0, work.stderr);
    const files = out => out.trim().split('\n').map(line => line.trim().split(/\s+/)[0]);
    assert.deepEqual(files(personal.stdout), [
        '~/.config/mise/config.toml',
        '~/.config/mise/config.macos.toml',
        '~/.config/mise/config.desktop.toml',
        '~/.config/mise/config.personal.toml',
        '~/.config/mise/config.desktop-personal.toml',
        '~/.config/mise/config.macos-personal.toml',
    ]);
    assert.deepEqual(files(work.stdout), [
        '~/.config/mise/config.toml',
        '~/.config/mise/config.macos.toml',
        '~/.config/mise/config.desktop.toml',
        '~/.config/mise/config.work.toml',
    ]);
});

test('mise dotfiles deploys every macOS personal config, backs up unmanaged files, and prunes cleanly on switch to work', { skip: noMise }, t => {
    const f = miseFixture(t);
    // Pre-create an unmanaged ~/.gitconfig to verify --force backs it up.
    fs.writeFileSync(path.join(f.home, '.gitconfig'), 'user original gitconfig\n');

    // Act: apply macos-personal dotfiles (skipping hooks that touch host tools).
    const applyPersonal = f.mise('-E', 'macos-personal', '--no-hooks', 'dot', 'apply', '--force', '--yes');

    // Assert: every CLI, desktop, macOS, and personal symlink is in place.
    assert.equal(applyPersonal.status, 0, applyPersonal.stderr);
    const expectedLinks = [
        ['.gitconfig', 'shared/configs/git/gitconfig'],
        ['.config/fish', 'shared/configs/fish/.config/fish'],
        ['.config/nvim', 'shared/configs/nvim/.config/nvim'],
        ['.config/starship.toml', 'shared/configs/starship/.config/starship.toml'],
        ['.config/tmux', 'shared/configs/tmux/.config/tmux'],
        ['.config/ghostty', 'shared/configs/ghostty/.config/ghostty'],
        ['.config/kitty', 'shared/configs/kitty/.config/kitty'],
        ['.colima/_templates/default.yaml', 'shared/configs/colima/.colima/_templates/default.yaml'],
        ['.ssh/config', 'shared/configs/ssh/.ssh/config'],
        ['.config/ghostty-dev-box.conf', 'shared/configs/ghostty/dev-box.conf'],
        ['.config/git/signing.gitconfig', 'macos/configs/git/signing.gitconfig'],
    ];
    for (const [relHome, relSource] of expectedLinks) {
        assert.equal(fs.readlinkSync(path.join(f.home, relHome)), path.join(root, relSource), relHome);
    }
    assert.equal(fs.readFileSync(path.join(f.home, '.hushlogin'), 'utf8'), '');
    const localGit = path.join(f.home, '.config/git/local.gitconfig');
    assert.equal(fs.statSync(localGit).mode & 0o777, 0o600);
    assert.equal(fs.readFileSync(localGit, 'utf8'), '[user]\n\temail = vishnukg@gmail.com\n');

    // Backup of unmanaged ~/.gitconfig exists under mise state.
    const backupRoot = path.join(f.home, '.local/state/mise/dotfiles-backups');
    const backups = fs.readdirSync(backupRoot, { recursive: true }).filter(p => p.endsWith('.gitconfig'));
    assert.equal(backups.length, 1);
    assert.equal(fs.readFileSync(path.join(backupRoot, backups[0]), 'utf8'), 'user original gitconfig\n');

    // Act: switch to macos-work without a saved git_email -> prunes personal
    // links and renders an empty local.gitconfig so git refuses to commit.
    const applyWorkUnset = f.mise('-E', 'macos-work', '--no-hooks', 'dot', 'apply', '--prune', '--yes');
    assert.equal(applyWorkUnset.status, 0, applyWorkUnset.stderr);
    for (const rel of ['.ssh/config', '.config/ghostty-dev-box.conf', '.config/git/signing.gitconfig']) {
        assert.equal(fs.lstatSync(path.join(f.home, rel), { throwIfNoEntry: false }), undefined, `${rel} should be pruned on work`);
    }
    assert.equal(fs.readFileSync(localGit, 'utf8'), '');

    // Act: save work email in mise vars and create user's own ~/.ssh/config.
    assert.equal(f.mise('vars', 'git_email=me@work.example').status, 0);
    fs.mkdirSync(path.join(f.home, '.ssh'), { recursive: true });
    fs.writeFileSync(path.join(f.home, '.ssh/config'), 'Host work-bastion\n');
    const applyWorkSet = f.mise('-E', 'macos-work', '--no-hooks', 'dot', 'apply', '--prune', '--yes');
    assert.equal(applyWorkSet.status, 0, applyWorkSet.stderr);

    // Assert: work email rendered, user's own ~/.ssh/config untouched.
    assert.equal(fs.readFileSync(localGit, 'utf8'), '[user]\n\temail = me@work.example\n');
    assert.equal(fs.readFileSync(path.join(f.home, '.ssh/config'), 'utf8'), 'Host work-bastion\n');
});

test('mise macos-personal declares keyboard defaults and hooks in the right order, and macos-work skips MDM casks', { skip: noMise }, t => {
    const f = miseFixture(t);

    const defaultsStatus = f.mise('-E', 'macos-personal', 'bootstrap', 'macos', 'defaults', 'status');
    assert.equal(defaultsStatus.status, 0, defaultsStatus.stderr);
    assert.match(defaultsStatus.stdout, /NSGlobalDomain\s+ApplePressAndHoldEnabled\s+false\b/);
    assert.match(defaultsStatus.stdout, /NSGlobalDomain\s+InitialKeyRepeat\s+15\b/);
    assert.match(defaultsStatus.stdout, /NSGlobalDomain\s+KeyRepeat\s+2\b/);

    const personalPlan = f.mise('-E', 'macos-personal', 'bootstrap', 'plan');
    assert.equal(personalPlan.status, 0, personalPlan.stderr);
    const hookLines = personalPlan.stdout.split('\n').filter(line => line.includes('hook:'));
    const hookOrder = hookLines.map(line => {
        const match = line.match(/hook:([^:\s]+):\d+.*?\s(\S+)\s*$/);
        return match ? `${match[1]}:${match[2]}` : line;
    });
    assert.deepEqual(hookOrder, [
        'post-packages:gh-auth',
        'post-packages:fonts',
        'post-dotfiles:1password-agent',
        'post-dotfiles:local-fonts',
        'post-dotfiles:ssh-keys',
        'pre-defaults:stop-legacy-colima',
        'post-tools:agent-statuslines',
        'post-tools:dotnet-prune',
        'post-tools:fisher',
        'post-tools:docker-config',
        'post-tools:tmux-terminfo',
        'post-tools:prescan-claude',
    ]);

    const workPlan = f.mise('-E', 'macos-work', 'bootstrap', 'plan');
    assert.equal(workPlan.status, 0, workPlan.stderr);
    for (const skipped of ['brew-cask:1password', 'brew-cask:google-chrome', 'brew-cask:firefox']) {
        assert.doesNotMatch(workPlan.stdout, new RegExp(`package:${skipped}\\b`), `${skipped} must be skipped on macos-work`);
    }
    assert.match(workPlan.stdout, /package:brew:fish\b/);
    assert.doesNotMatch(workPlan.stdout, /ssh-keys/, 'work machines must not schedule the personal ssh-keys hook');
});

// ── macos/hooks.sh helpers ────────────────────────────────────────────────────

function hooksFixture(t) {
    return scriptFixture(t, 'macos/hooks.sh');
}

function fontsRepo(f, files) {
    const shared = path.join(f.home, 'repo/shared');
    const source = path.join(shared, 'fonts/berkeley-mono');
    fs.mkdirSync(source, { recursive: true });
    for (const [name, contents] of Object.entries(files)) fs.writeFileSync(path.join(source, name), contents);
    return { shared, source, installed: path.join(f.home, 'Library/Fonts') };
}
const installFonts = shared => `SHARED_DIR=${JSON.stringify(shared)}\nensure_local_fonts`;

test('licensed fonts are copied into ~/Library/Fonts as real files and second run is a no-op', t => {
    const f = hooksFixture(t);
    const fonts = fontsRepo(f, { 'BerkeleyMono-Regular.otf': 'regular-bytes', 'BerkeleyMono-Bold.otf': 'bold-bytes' });

    const first = f.run(installFonts(fonts.shared));
    assert.equal(first.status, 0, first.stderr);
    assert.match(first.stdout, /Installed 2 font file\(s\)/);
    const regular = path.join(fonts.installed, 'BerkeleyMono-Regular.otf');
    assert.equal(fs.lstatSync(regular).isFile(), true);
    assert.equal(fs.readFileSync(regular, 'utf8'), 'regular-bytes');
    const mtime = fs.statSync(regular).mtimeMs;

    const second = f.run(installFonts(fonts.shared));
    assert.equal(second.status, 0, second.stderr);
    assert.match(second.stdout, /already installed/);
    assert.equal(fs.statSync(regular).mtimeMs, mtime);
});

test('a missing fonts repo skips without creating ~/Library/Fonts, and broken symlinks are replaced by real copies', t => {
    const f = hooksFixture(t);
    const absent = f.run(installFonts(path.join(f.home, 'repo/shared')));
    assert.equal(absent.status, 0, absent.stderr);
    assert.equal(fs.existsSync(path.join(f.home, 'Library/Fonts')), false);

    const fonts = fontsRepo(f, { 'BerkeleyMono-Regular.otf': 'font bytes', 'README.txt': 'ignored' });
    fs.mkdirSync(fonts.installed, { recursive: true });
    const installed = path.join(fonts.installed, 'BerkeleyMono-Regular.otf');
    fs.symlinkSync(path.join(f.home, 'missing.otf'), installed);

    const replaced = f.run(installFonts(fonts.shared));
    assert.equal(replaced.status, 0, replaced.stderr);
    assert.equal(fs.lstatSync(installed).isFile(), true);
    assert.equal(fs.readFileSync(installed, 'utf8'), 'font bytes');
    assert.deepEqual(fs.readdirSync(fonts.installed), ['BerkeleyMono-Regular.otf']);
});

test('ensure_tmux_terminfo resolves ncurses via mise bootstrap packages where and compiles Smulx', t => {
    const f = hooksFixture(t);
    const prefix = path.join(f.home, 'ncurses');
    const ncursesBin = path.join(prefix, 'bin');
    f.stub('mise', `[[ "$*" == *"where brew:ncurses"* ]] && printf '%s\\n' ${JSON.stringify(prefix)}`);
    f.stub('infocmp', `
if [[ "$2" == "-A" && "$3" == "$HOME/.terminfo" ]]; then exit 1
elif [[ "$2" == "-A" && "$3" == "${prefix}/share/terminfo" ]]; then printf 'HOMEBREW-ENTRY\\n'
else exit 1; fi`, ncursesBin);
    f.stub('tic', `mkdir -p "$HOME/.terminfo"\ncat > "$HOME/.terminfo/compiled"`, ncursesBin);

    const result = f.run('ensure_tmux_terminfo');

    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /Compiled Homebrew ncurses's tmux-256color terminfo/);
    assert.equal(fs.readFileSync(path.join(f.home, '.terminfo/compiled'), 'utf8'), 'HOMEBREW-ENTRY\n');
});

test('ensure_tmux_terminfo skips recompiling when Smulx is present and warns on pipeline failure', t => {
    const f = hooksFixture(t);
    const prefix = path.join(f.home, 'ncurses');
    const ncursesBin = path.join(prefix, 'bin');
    f.stub('mise', `printf '%s\\n' ${JSON.stringify(prefix)}`);
    f.stub('infocmp', `printf 'tmux-256color,\\n\\tSmulx=set,\\n'`, ncursesBin);
    f.stub('tic', 'exit 1', ncursesBin);

    const already = f.run('ensure_tmux_terminfo');
    assert.equal(already.status, 0, already.stderr);
    assert.match(already.stdout, /already carries Smulx/);
    assert.deepEqual(f.calls().filter(call => call.startsWith('tic')), []);

    const failFixture = hooksFixture(t);
    const failPrefix = path.join(failFixture.home, 'ncurses');
    failFixture.stub('mise', `printf '%s\\n' ${JSON.stringify(failPrefix)}`);
    failFixture.stub('infocmp', 'exit 1', path.join(failPrefix, 'bin'));
    failFixture.stub('tic', 'cat > /dev/null', path.join(failPrefix, 'bin'));

    const failed = failFixture.run('ensure_tmux_terminfo');
    assert.equal(failed.status, 0, failed.stderr);
    assert.match(failed.stderr, /Failed to compile tmux-256color terminfo/);
});

test('stop_legacy_colima is a no-op once dev.mise.colima is loaded alone, and hands off legacy brew/manual colima cleanly', t => {
    const already = hooksFixture(t);
    already.stub('launchctl', '[[ "$1" == print && "$2" == */dev.mise.colima ]]');
    already.stub('colima');
    const r1 = already.run('stop_legacy_colima');
    assert.equal(r1.status, 0, r1.stderr);
    assert.match(r1.stdout, /already loaded/);
    assert.equal(already.calls().some(call => call.startsWith('colima')), false);

    for (const label of ['sh.brew.colima', 'homebrew.mxcl.colima']) {
        const handoff = hooksFixture(t);
        const legacyPlist = path.join(handoff.home, `Library/LaunchAgents/${label}.plist`);
        fs.mkdirSync(path.dirname(legacyPlist), { recursive: true });
        fs.writeFileSync(legacyPlist, '<plist/>');
        handoff.stub('launchctl', `[[ "$1" == print && "$2" == */${label} ]]`);
        handoff.stub('brew', 'printf "TMUX=%s\\n" "${TMUX-unset}" >> "$INITD_STUB_LOG"');
        handoff.stub('colima', 'exit 0');

        const r2 = handoff.run('stop_legacy_colima', { TMUX: '/tmp/tmux-501/default,1,0' });
        assert.equal(r2.status, 0, `${label}: ${r2.stderr}`);
        assert.equal(fs.existsSync(legacyPlist), false, `${label}: plist should be removed`);
        assert.ok(handoff.calls().includes('TMUX=unset'));
        assert.ok(handoff.calls().includes('brew services stop colima'));
        assert.ok(handoff.calls().includes('colima stop'));
    }

    // Both dev.mise.colima and sh.brew.colima loaded at once: boot out legacy and kickstart mise's agent.
    const both = hooksFixture(t);
    const legacyPlist = path.join(both.home, 'Library/LaunchAgents/sh.brew.colima.plist');
    fs.mkdirSync(path.dirname(legacyPlist), { recursive: true });
    fs.writeFileSync(legacyPlist, '<plist/>');
    both.stub('launchctl', '[[ "$1" == print && ( "$2" == */dev.mise.colima || "$2" == */sh.brew.colima ) ]] || [[ "$1" == bootout || "$1" == kickstart ]]');
    both.stub('colima');

    const r3 = both.run('stop_legacy_colima');
    assert.equal(r3.status, 0, r3.stderr);
    assert.equal(fs.existsSync(legacyPlist), false);
    assert.ok(both.calls().some(call => call.startsWith('launchctl bootout ') && call.endsWith('/sh.brew.colima')));
    assert.ok(both.calls().some(call => call.startsWith('launchctl kickstart -k ') && call.endsWith('/dev.mise.colima')));
    assert.equal(both.calls().some(call => call.startsWith('colima')), false);
});

test('ensure_1password_agent_link manages personal links, cleans up on work, and preserves custom sockets', t => {
    const f = hooksFixture(t);
    const sshConfig = path.join(f.home, '.ssh/config');
    const socket = path.join(f.home, '.1password/agent.sock');
    const target = path.join(f.home, 'Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock');
    fs.mkdirSync(path.dirname(sshConfig), { recursive: true });
    fs.symlinkSync(path.join(root, 'shared/configs/ssh/.ssh/config'), sshConfig);

    assert.equal(f.run('ensure_1password_agent_link').status, 0);
    assert.equal(fs.readlinkSync(socket), target);
    assert.equal(fs.statSync(path.dirname(socket)).mode & 0o777, 0o700);

    // Switch off personal: removes initd's link.
    fs.unlinkSync(sshConfig);
    assert.equal(f.run('ensure_1password_agent_link').status, 0);
    assert.equal(fs.lstatSync(socket, { throwIfNoEntry: false }), undefined);

    // Custom work socket is untouched.
    fs.symlinkSync('/tmp/custom-agent.sock', socket);
    assert.equal(f.run('ensure_1password_agent_link').status, 0);
    assert.equal(fs.readlinkSync(socket), '/tmp/custom-agent.sock');
});

test('ensure_docker_config invokes docker-config.mjs via mise exec node@lts and prescan_claude survives missing claude', t => {
    const f = hooksFixture(t);
    f.stub('mise', '[[ "$3 $4" == "which claude" ]] && exit 1; exit 0');
    f.stub('docker-credential-osxkeychain');

    const docker = f.run('ensure_docker_config');
    assert.equal(docker.status, 0, docker.stderr);
    assert.ok(f.calls().includes(`mise -C ${root} exec node@lts -- node ${path.join(root, 'macos/docker-config.mjs')}`));

    const prescan = f.run('prescan_claude');
    assert.equal(prescan.status, 0, prescan.stderr);
    assert.match(prescan.stderr, /Could not run Claude Code/);
});

// ── Thin macos/bootstrap.sh wrapper ───────────────────────────────────────────

function wrapperFixture(t) {
    return scriptFixture(t, 'macos/bootstrap.sh');
}

for (const arch of ['arm64', 'x86_64']) {
    test(`macOS bootstrap validates ${arch} before running`, t => {
        const f = wrapperFixture(t);
        const result = f.run(`
uname() { if [[ "$1" == -s ]]; then echo Darwin; else echo ${arch}; fi; }
ensure_supported_platform
printf 'supported\\n'
`);
        assert.equal(result.status, arch === 'arm64' ? 0 : 1, result.stderr);
        if (arch === 'arm64') assert.equal(result.stdout, 'supported\n');
        else assert.match(result.stderr, /requires Apple Silicon/);
    });
}

test('ensure_mise_config_link backs up an existing unmanaged ~/.config/mise and links this checkout', t => {
    const f = wrapperFixture(t);
    f.stub('mise');
    const existing = path.join(f.home, '.config/mise/config.toml');
    fs.mkdirSync(path.dirname(existing), { recursive: true });
    fs.writeFileSync(existing, 'old config\n');

    const result = f.run('ensure_mise_config_link');

    assert.equal(result.status, 0, result.stderr);
    assert.equal(fs.readlinkSync(path.join(f.home, '.config/mise')), miseConfigSource);
    assert.equal(fs.readFileSync(path.join(f.home, 'backup/.config/mise/config.toml'), 'utf8'), 'old config\n');
    assert.ok(f.calls().includes(`mise trust --all ${path.join(f.home, '.config/mise')}`));
});

test('migrate_legacy_git_profile migrates work emails into mise vars and deletes the stale in-repo file', t => {
    const f = wrapperFixture(t);
    const shared = path.join(f.home, 'repo/shared');
    const legacy = path.join(shared, 'configs/git/local.gitconfig');
    fs.mkdirSync(path.dirname(legacy), { recursive: true });
    fs.writeFileSync(legacy, '[user]\n\temail = me@work.example\n');
    f.stub('mise');

    const result = f.run(`SHARED_DIR=${JSON.stringify(shared)}\nresolve_env_set macos`);

    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.stdout.trim(), 'macos-work');
    assert.equal(fs.existsSync(legacy), false);
    assert.ok(f.calls().includes('mise vars git_email=me@work.example'));
});

test('run_mise_update skips --self-update for Homebrew mise and enables it for mise.run', t => {
    for (const [label, binDir, expectSelfUpdate] of [
        ['mise.run install', 'local/bin', true],
        ['Homebrew install', 'opt/homebrew/bin', false],
    ]) {
        const f = wrapperFixture(t);
        const miseDir = path.join(f.home, binDir);
        f.stub('mise', '', miseDir);
        fs.mkdirSync(path.join(f.home, '.config/mise'), { recursive: true });
        fs.writeFileSync(path.join(f.home, '.config/mise/miserc.local.toml'), 'env = ["macos-personal"]\n');

        const result = f.run(`
ensure_user_context() { :; }
ensure_supported_platform() { :; }
ensure_mise_local() { :; }
ensure_mise_config_link() { :; }
${expectSelfUpdate ? '' : 'mise_can_self_update() { return 1; }'}
run_mise_update macos
`, { PATH: `${miseDir}:/usr/bin:/bin` });

        assert.equal(result.status, 0, `${label}: ${result.stderr}`);
        const bootstrapCall = f.calls().find(call => call.startsWith('mise bootstrap '));
        assert.ok(bootstrapCall, `${label}: expected mise bootstrap call`);
        assert.equal(bootstrapCall.includes('--self-update'), expectSelfUpdate, `${label}: ${bootstrapCall}`);
        assert.equal(bootstrapCall.includes('--update'), false, 'must use --upgrade without git-pulling checkout');
        assert.ok(f.calls().includes('mise bootstrap packages prune --dry-run'));
    }
});

test('prepare_platform_env puts /opt/homebrew/bin on PATH and keeps ~/.local/bin ahead of it', t => {
    const f = wrapperFixture(t);
    const result = f.run('prepare_platform_env\nprintf "%s\\n" "$PATH"', { PATH: '/usr/bin:/bin' });

    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout.trim(), /^\/opt\/homebrew\/bin:\/opt\/homebrew\/sbin:/);

    fs.mkdirSync(path.join(f.home, '.local/bin'), { recursive: true });
    const withLocal = f.run('prepare_platform_env\nprintf "%s\\n" "$PATH"', { PATH: '/usr/bin:/bin' });
    assert.equal(withLocal.status, 0, withLocal.stderr);
    assert.equal(withLocal.stdout.trim(), `${path.join(f.home, '.local/bin')}:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin`);
});

test('macos/bootstrap.sh CLI rejects unknown arguments without running bootstrap', () => {
    const help = spawnSync('bash', [path.join(root, 'macos/bootstrap.sh'), '--help'], { encoding: 'utf8' });
    const bad = spawnSync('bash', [path.join(root, 'macos/bootstrap.sh'), '--update', 'extra'], { encoding: 'utf8' });

    assert.equal(help.status, 0);
    assert.match(help.stdout, /Usage: bootstrap\.sh/);
    assert.equal(bad.status, 1);
    assert.match(bad.stderr, /Unknown argument: extra/);
});
