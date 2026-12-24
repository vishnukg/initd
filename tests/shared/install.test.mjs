// Behavior tests for the Bash install helpers. Node owns isolation, assertions
// and reporting; the scripts under test remain the production implementation.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { managedLinks } from '../../shared/lib/managed-links.mjs';
import { installManagedLinks } from '../../shared/lib/link.mjs';
import { configureProfile } from '../../shared/lib/git-profile.mjs';
import { backupPath, installLink } from '../../shared/lib/fs.mjs';
const __dirname = path.dirname(fileURLToPath(import.meta.url));

const root = path.resolve(__dirname, '../..');
const platform = process.platform === 'darwin' ? 'macos' : process.platform === 'linux' ? 'linux' : null;
if (!platform) throw new Error(`Unsupported platform: ${process.platform}`);
const testRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-install-'));
after(() => fs.rmSync(testRoot, { recursive: true, force: true }));

function run(command, args, options = {}) {
    const result = spawnSync(command, args, { encoding: 'utf8', ...options });
    if (result.error) throw result.error;
    if (result.status !== 0) throw new Error(`${command} exited ${result.status}: ${result.stderr}`);
    return result.stdout + result.stderr;
}
function newHome(name) {
    return fs.mkdtempSync(path.join(testRoot, `${name}-`));
}
function links() {
    return testLinks(path.join(testRoot, 'inspect-home'));
}
function testLinks(home) {
    return managedLinks(root, platform, home);
}
function link(home, backupRoot) {
    return run(process.execPath, [path.join(root, 'shared/lib/link.mjs'), platform], {
        env: { ...process.env, HOME: home, BACKUP_ROOT: backupRoot },
    });
}
function cleanup(home) {
    return run(process.execPath, [path.join(root, 'shared/lib/cleanup.mjs'), platform], { env: { ...process.env, HOME: home } });
}
function assertLink(file, expected) {
    assert.equal(fs.readlinkSync(file), expected, `${file} should point at ${expected}`);
}

test('clean install creates every managed symlink', () => {
    // Arrange
    const home = newHome('clean');

    // Act
    const output = link(home, path.join(home, '.config/initd-backups'));

    // Assert
    assert.match(output, /Managed symlinks verified\./);

    for (const entry of testLinks(home)) {
        assertLink(entry.home, entry.source);
    }
});

test('managed links stay within the current platform and shared roots', () => {
    // Arrange
    const allowed = [path.join(root, 'shared') + path.sep, path.join(root, platform) + path.sep];
    const forbidden = path.join(root, platform === 'macos' ? 'linux' : 'macos') + path.sep;

    // Act
    const entries = links();

    // Assert
    for (const entry of entries) {
        assert.equal(entry.source.startsWith(forbidden), false, `cross-platform link: ${entry.source}`);
        assert.ok(allowed.some(prefix => entry.source.startsWith(prefix)), `out-of-scope link: ${entry.source}`);
    }
});

test('install backs up unmanaged configs before linking', () => {
    // Arrange
    const home = newHome('backup');
    const backupRoot = path.join(home, '.config/initd-backups');
    const files = [
        ['.config/mise/config.toml', 'user mise config'],
        ['.config/nvim/init.lua', 'user nvim config'],
        ['.config/fish/config.fish', 'user fish config'],
        ['.config/ghostty/config', 'user ghostty config'],
        ['.config/kitty/kitty.conf', 'user kitty config'],
        ['.gitconfig', 'user git config'],
    ];
    for (const [relative, value] of files) {
        const file = path.join(home, relative);
        fs.mkdirSync(path.dirname(file), { recursive: true });
        fs.writeFileSync(file, value);
    }

    // Act
    const output = link(home, backupRoot);

    // Assert
    assert.match(output, /Backing up unmanaged/);

    for (const entry of testLinks(home)) {
        assertLink(entry.home, entry.source);
    }

    for (const [relative, value] of files) {
        assert.equal(fs.readFileSync(path.join(backupRoot, relative), 'utf8'), value);
    }
});

test('personal Git profile writes the personal email into local.gitconfig', async () => {
    // Arrange
    // The shared gitconfig carries no email, so personal machines read theirs
    // from local.gitconfig exactly as work machines do.
    const override = path.join(newHome('personal'), 'local.gitconfig');
    const output = [];

    // Act
    await configureProfile(['personal'], { override, interactive: false, log: line => output.push(line) });
    await configureProfile(['personal'], { override, interactive: false, log: line => output.push(line) });

    // Assert
    assert.equal(run('git', ['config', '--file', override, 'user.email']).trim(), 'vishnukg@gmail.com');
    assert.match(output[0], /Personal git email set to/);
    assert.match(output[1], /Personal git email already set/);
});

test('the shared gitconfig names no email and refuses to guess one', () => {
    // Arrange
    const config = path.join(root, 'shared/configs/git/gitconfig');

    // Act
    const email = spawnSync('git', ['config', '--file', config, '--get', 'user.email']);
    const configOnly = run('git', ['config', '--file', config, '--bool', 'user.useConfigOnly']).trim();

    // Assert
    assert.equal(email.status, 1, 'a machine without local.gitconfig must not inherit an identity');
    assert.equal(configOnly, 'true');
});

test('reusing a backup directory preserves older files, directories and broken symlinks', () => {
    // Arrange
    const home = newHome('backup-collision');
    const backups = path.join(home, 'backups');
    fs.mkdirSync(backups);
    fs.writeFileSync(path.join(backups, 'settings'), 'first');
    fs.mkdirSync(path.join(backups, 'settings.1'));
    fs.writeFileSync(path.join(backups, 'settings.1', 'kept'), 'directory');
    fs.symlinkSync('missing', path.join(backups, 'settings.2'));
    fs.writeFileSync(path.join(home, 'settings'), 'latest');

    // Act
    backupPath(path.join(home, 'settings'), { home, backupRoot: backups, log() {} });

    // Assert
    assert.equal(fs.readFileSync(path.join(backups, 'settings'), 'utf8'), 'first');
    assert.equal(fs.readFileSync(path.join(backups, 'settings.1', 'kept'), 'utf8'), 'directory');
    assert.equal(fs.readlinkSync(path.join(backups, 'settings.2')), 'missing');
    assert.equal(fs.readFileSync(path.join(backups, 'settings.3'), 'utf8'), 'latest');
    assert.equal(fs.existsSync(path.join(home, 'settings')), false);
});

test('a broken managed symlink is backed up and repaired', () => {
    // Arrange
    const home = newHome('broken');
    const backupRoot = path.join(home, '.config/initd-backups');
    fs.symlinkSync(path.join(root, 'shared/configs/git/missing.gitconfig'), path.join(home, '.gitconfig'));

    // Act
    link(home, backupRoot);

    // Arrange
    const gitconfig = path.join(root, 'shared/configs/git/gitconfig');

    // Assert
    assertLink(path.join(home, '.gitconfig'), gitconfig);
    const backups = fs.readdirSync(backupRoot, { recursive: true }).filter(file => path.basename(file) === '.gitconfig');
    assert.equal(backups.length, 1);
    assert.ok(fs.lstatSync(path.join(backupRoot, backups[0])).isSymbolicLink());
});

test('cleanup removes only owned managed links', () => {
    // Arrange
    const home = newHome('cleanup');

    // Act
    for (const entry of testLinks(home)) {
        fs.mkdirSync(path.dirname(entry.home), { recursive: true });
        fs.symlinkSync(entry.source, entry.home);
    }

    // Arrange
    fs.mkdirSync(path.join(home, 'outside'));
    fs.symlinkSync(path.join(home, 'outside/keep'), path.join(home, '.unrelated'));
    fs.writeFileSync(path.join(home, 'real-file'), 'real file');

    // Act
    const output = cleanup(home);

    // Assert
    assert.match(output, /Cleanup complete\./);

    for (const entry of testLinks(home)) {
        assert.throws(() => fs.lstatSync(entry.home), { code: 'ENOENT' });
    }

    assert.ok(fs.lstatSync(path.join(home, '.unrelated')).isSymbolicLink());
    assert.equal(fs.readFileSync(path.join(home, 'real-file'), 'utf8'), 'real file');
});

test('manifest paths are literal, including shell syntax and newlines', () => {
    // Arrange
    const unusual = path.join(newHome('literal'), 'repo $(printf changed) `printf changed`\n');
    fs.symlinkSync(root, unusual);
    const home = path.join(testRoot, 'home $(printf changed)\n');

    // Act
    const entries = managedLinks(unusual, platform, home);

    // Assert
    for (const entry of entries) {
        assert.ok(entry.home.startsWith(home + '/'));
        assert.ok(entry.source.startsWith(unusual + '/'));
    }
});

test('interactive profile selection preserves unrelated config and quotes email', async () => {
    // Arrange
    const override = path.join(newHome('profile'), 'local.gitconfig');
    fs.writeFileSync(override, '[other]\n email = unrelated\n[core]\n editor = nvim\n');
    const answers = ['work', 'someone#work@example.com'];
    let repeatPrompts = 0;

    // Act
    await configureProfile([], { override, interactive: true, ask: async () => answers.shift(), log() {} });
    const email = run('git', ['config', '--file', override, 'user.email']).trim();
    const editor = run('git', ['config', '--file', override, 'core.editor']).trim();
    await configureProfile(['work'], { override, interactive: true, ask() { repeatPrompts++; throw new Error('Should not prompt'); }, log() {} });

    // Assert
    assert.equal(answers.length, 0);
    assert.equal(email, 'someone#work@example.com');
    assert.equal(editor, 'nvim');
    assert.deepEqual(fs.readdirSync(path.dirname(override)), ['local.gitconfig']);
    assert.equal(repeatPrompts, 0);
});

for (const args of [[], ['work'], ['--help']]) {
    test(`noninteractive Git profile ${args.join(' ') || '(default)'} does not create an override`, async () => {
        // Arrange
        const override = path.join(newHome('no-profile'), 'local.gitconfig');

        // Act
        await configureProfile(args, { override, interactive: false, log() {} });

        // Assert
        assert.throws(() => fs.lstatSync(override), { code: 'ENOENT' });
    });
}

test('switching back to personal replaces only the email', async () => {
    // Arrange
    const override = path.join(newHome('switch-profile'), 'local.gitconfig');
    fs.writeFileSync(override, '[user]\nemail = work@example.com\n[core]\neditor = nvim\n');

    // Act
    await configureProfile([], { override, interactive: false, log() {} });
    const workEmail = run('git', ['config', '--file', override, 'user.email']).trim();

    // Assert
    assert.equal(workEmail, 'work@example.com');

    // Act
    await configureProfile(['personal'], { override, interactive: false, log() {} });
    const personalEmail = run('git', ['config', '--file', override, 'user.email']).trim();

    // Assert
    assert.equal(personalEmail, 'vishnukg@gmail.com');

    // Act
    const editor = run('git', ['config', '--file', override, 'core.editor']).trim();

    // Assert
    assert.equal(editor, 'nvim');
});

test('pressing Enter at the machine-type prompt picks no identity', async () => {
    // Arrange
    // No default: a work machine answered with Enter must not become personal.
    const override = path.join(newHome('no-answer'), 'local.gitconfig');
    const output = [];

    // Act
    await configureProfile([], { override, interactive: true, ask: async () => '', log: line => output.push(line) });

    // Assert
    assert.throws(() => fs.lstatSync(override), { code: 'ENOENT' });
    assert.match(output.join('\n'), /No Git email set/);
});

test('choosing work on a machine set to personal asks for the work email', async () => {
    // Arrange
    const override = path.join(newHome('personal-to-work'), 'local.gitconfig');
    fs.writeFileSync(override, '[user]\nemail = vishnukg@gmail.com\n');

    // Act
    await configureProfile(['work'], { override, interactive: true, ask: async () => 'me@work.example', log() {} });

    // Assert
    assert.equal(run('git', ['config', '--file', override, 'user.email']).trim(), 'me@work.example');
});

test('Linux manifest installs and cleans up in an isolated home on either host', () => {
    // Arrange
    const home = newHome('linux-links');
    const env = { ...process.env, HOME: home };
    const entries = managedLinks(root, 'linux', home);

    // Act
    run(process.execPath, [path.join(root, 'shared/lib/link.mjs'), 'linux'], { env });
    const installed = entries.map(entry => ({
        target: fs.readlinkSync(entry.home), exists: fs.existsSync(entry.home),
    }));
    run(process.execPath, [path.join(root, 'shared/lib/cleanup.mjs'), 'linux'], { env });

    // Assert
    for (const [index, entry] of entries.entries()) {
        assert.equal(installed[index].target, entry.source);
        assert.equal(installed[index].exists, true, `broken source: ${entry.source}`);
        assert.equal(fs.existsSync(entry.home), false);
    }
});

test('cleanup dry run preserves links and unmanaged replacements stay untouched', () => {
    // Arrange
    const home = newHome('cleanup-safe');

    const entries = testLinks(home);
    for (const entry of entries) {
        fs.mkdirSync(path.dirname(entry.home), { recursive: true });
        fs.symlinkSync(entry.source, entry.home);
    }

    // Act
    run(process.execPath, [path.join(root, 'shared/lib/cleanup.mjs'), platform, '--dry-run'], { env: { ...process.env, HOME: home } });

    // Assert
    for (const entry of entries) {
        assertLink(entry.home, entry.source);
    }

    // Arrange: replace two owned links with user files before cleanup.
    fs.unlinkSync(entries[0].home);
    fs.symlinkSync('/missing/user-owned', entries[0].home);
    fs.unlinkSync(entries[1].home);
    fs.writeFileSync(entries[1].home, 'keep');

    // Act
    cleanup(home);

    // Assert
    assertLink(entries[0].home, '/missing/user-owned');
    assert.equal(fs.readFileSync(entries[1].home, 'utf8'), 'keep');
});

test('cleanup reports filesystem errors instead of claiming paths are absent', () => {
    // Arrange
    const home = newHome('cleanup-error');
    fs.symlinkSync(path.join(home, '.config'), path.join(home, '.config'));

    // Act: define the operation whose error behavior is checked below
    const act = () => cleanup(home);

    // Assert
    assert.throws(act, /ELOOP/);
});

test('link launcher requests Node explicitly before any managed mise config exists', () => {
    // Arrange
    const home = newHome('fresh-launcher');
    const bin = path.join(home, 'bin');
    fs.mkdirSync(bin);
    fs.writeFileSync(path.join(bin, 'mise'), [
        '#!/bin/sh',
        '[ "$1" = -C ] && [ "$2" = "$INITD_ROOT" ] && [ "$3" = exec ] || exit 90',
        '[ "$4" = node@lts ] && [ "$5" = -- ] && [ "$6" = node ] || exit 91',
        '[ ! -e "$HOME/.config/mise/config.toml" ] || exit 92',
        'shift 6',
        'exec "$INITD_NODE" "$@"',
        '',
    ].join('\n'), { mode: 0o755 });

    // Act
    run(path.join(root, 'shared/lib/link.sh'), [platform], {
        env: { ...process.env, HOME: home, PATH: `${bin}:/usr/bin:/bin`, INITD_ROOT: root, INITD_NODE: process.execPath },
    });
    // Assert
    for (const entry of testLinks(home)) {
        assertLink(entry.home, entry.source);
    }
});

test('a missing link source never moves an unmanaged destination', () => {
    // Arrange
    const home = newHome('missing-source');
    const file = path.join(home, 'config');
    fs.writeFileSync(file, 'keep');

    // Act: define the operation whose error behavior is checked below
    const act = () => installLink(file, path.join(home, 'missing'), { home, backupRoot: path.join(home, 'backup') });

    // Assert
    assert.throws(act, /source path/);
    assert.equal(fs.readFileSync(file, 'utf8'), 'keep');
    assert.equal(fs.existsSync(path.join(home, 'backup')), false);
});

test('backups outside HOME stay beneath backupRoot', () => {
    // Arrange
    const home = newHome('outside-home');
    const source = path.join(newHome('checkout'), 'config');
    fs.writeFileSync(source, 'keep');
    const backupRoot = path.join(home, 'backup');

    // Act
    const backup = backupPath(source, { home, backupRoot, log() {} });

    // Assert
    assert.ok(backup.startsWith(backupRoot + path.sep));
    assert.equal(fs.readFileSync(backup, 'utf8'), 'keep');
});

test('personal links (SSH config, Ghostty dev box, commit signing) are made on a personal profile only', () => {
    // Arrange: a copy of the link manifests whose local.gitconfig we control.
    const copy = newHome('profile-root');
    for (const file of ['shared/managed-links.sh', 'shared/desktop-managed-links.sh', 'shared/lib/profile.sh', `${platform}/managed-links.sh`]) {
        fs.mkdirSync(path.join(copy, path.dirname(file)), { recursive: true });
        fs.copyFileSync(path.join(root, file), path.join(copy, file));
    }
    const localConfig = path.join(copy, 'shared/configs/git/local.gitconfig');
    fs.mkdirSync(path.dirname(localConfig), { recursive: true });
    const home = path.join(testRoot, 'profile-home');
    // macOS also signs commits through 1Password, behind the same gate.
    const devBox = ['.ssh/config', '.config/ghostty-dev-box.conf',
        ...(platform === 'macos' ? ['.config/git/signing.gitconfig'] : [])].map(file => path.join(home, file));
    const devBoxLinks = email => {
        if (email) fs.writeFileSync(localConfig, `[user]\n\temail = ${email}\n`);
        else fs.rmSync(localConfig, { force: true });
        return managedLinks(copy, platform, home).map(entry => entry.home).filter(file => devBox.includes(file));
    };

    // Act
    const personal = devBoxLinks('vishnukg@gmail.com');
    const work = devBoxLinks('vishnu@work.example');
    const unset = devBoxLinks(null);

    // Assert
    assert.deepEqual(personal, devBox);
    assert.deepEqual(work, [], 'a work machine gets nothing personal');
    assert.deepEqual(unset, []);
});

test('switching from personal to work removes initd personal links without touching user files', () => {
    // Arrange: a scratch repo copy with real source stubs so installManagedLinks
    // can run full personal -> work transitions against a disposable HOME.
    const copy = newHome('switch-links-root');
    const home = newHome('switch-links-home');
    for (const file of ['shared/managed-links.sh', 'shared/desktop-managed-links.sh', 'shared/lib/profile.sh', `${platform}/managed-links.sh`]) {
        fs.mkdirSync(path.join(copy, path.dirname(file)), { recursive: true });
        fs.copyFileSync(path.join(root, file), path.join(copy, file));
    }
    const localConfig = path.join(copy, 'shared/configs/git/local.gitconfig');
    fs.mkdirSync(path.dirname(localConfig), { recursive: true });
    fs.writeFileSync(localConfig, '[user]\n\temail = vishnukg@gmail.com\n');
    for (const entry of managedLinks(copy, platform, home)) {
        fs.mkdirSync(path.dirname(entry.source), { recursive: true });
        if (!fs.existsSync(entry.source)) fs.writeFileSync(entry.source, 'stub');
    }
    const personalPaths = ['.ssh/config', '.config/ghostty-dev-box.conf',
        ...(platform === 'macos' ? ['.config/git/signing.gitconfig'] : [])].map(file => path.join(home, file));

    // Act: link as personal, then switch to work and re-link.
    installManagedLinks(platform, { root: copy, home, backupRoot: path.join(home, 'backups'), log() {} });
    for (const file of personalPaths) assert.equal(fs.lstatSync(file).isSymbolicLink(), true);
    const macSocket = path.join(home, '.1password/agent.sock');
    if (platform === 'macos') {
        fs.mkdirSync(path.dirname(macSocket), { recursive: true });
        fs.symlinkSync(path.join(home, 'Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock'), macSocket);
    }

    fs.writeFileSync(localConfig, '[user]\n\temail = vishnu@work.example\n');
    const logs = [];
    installManagedLinks(platform, { root: copy, home, backupRoot: path.join(home, 'backups'), log: line => logs.push(line) });

    // Assert: every initd personal link was removed (including macOS 1Password socket).
    for (const file of [...personalPaths, ...(platform === 'macos' ? [macSocket] : [])]) {
        assert.equal(fs.lstatSync(file, { throwIfNoEntry: false }), undefined, `${file} should be removed on work profile`);
    }
    assert.match(logs.join('\n'), /Removed inactive profile link/);

    // Arrange: user's own work SSH config at ~/.ssh/config must never be touched.
    fs.mkdirSync(path.join(home, '.ssh'), { recursive: true });
    fs.writeFileSync(path.join(home, '.ssh/config'), 'Host work-bastion\n');
    if (platform === 'macos') fs.symlinkSync('/tmp/custom-work-agent.sock', macSocket);
    const secondLogs = [];

    // Act
    installManagedLinks(platform, { root: copy, home, backupRoot: path.join(home, 'backups'), log: line => secondLogs.push(line) });

    // Assert
    assert.equal(fs.readFileSync(path.join(home, '.ssh/config'), 'utf8'), 'Host work-bastion\n');
    if (platform === 'macos') assert.equal(fs.readlinkSync(macSocket), '/tmp/custom-work-agent.sock');
    assert.doesNotMatch(secondLogs.join('\n'), /Removed inactive profile link/);
});

test('Colima template is macOS-only and retired from Linux without touching user files', () => {
    // Arrange
    const home = newHome('colima-scope');
    const colimaRel = '.colima/_templates/default.yaml';
    const colimaHome = path.join(home, colimaRel);
    const colimaSource = path.join(root, 'shared/configs/colima/.colima/_templates/default.yaml');

    // Act / Assert: manifest membership
    assert.ok(managedLinks(root, 'macos', home).some(entry => entry.home === colimaHome), 'macOS keeps Colima');
    assert.equal(managedLinks(root, 'linux', home).some(entry => entry.home === colimaHome), false, 'Linux drops Colima');

    // Arrange: simulate an existing Linux machine that received the old link.
    fs.mkdirSync(path.dirname(colimaHome), { recursive: true });
    fs.symlinkSync(colimaSource, colimaHome);

    // Act
    installManagedLinks('linux', { root, home, backupRoot: path.join(home, 'backups'), log() {} });

    // Assert: initd's old Colima link is retired on Linux.
    assert.equal(fs.lstatSync(colimaHome, { throwIfNoEntry: false }), undefined);

    // Arrange: a user's own Colima template on Linux is never removed.
    fs.writeFileSync(colimaHome, 'cpu: 4\n');
    installManagedLinks('linux', { root, home, backupRoot: path.join(home, 'backups'), log() {} });
    assert.equal(fs.readFileSync(colimaHome, 'utf8'), 'cpu: 4\n');
});

test('each platform manifest works with the other platform directories removed', () => {
    for (const target of ['macos', 'linux', 'vm']) {
        const copy = newHome(`isolated-${target}`);
        const files = [
            'shared/managed-links.sh',
            'shared/lib/profile.sh',
            `${target}/managed-links.sh`,
            ...(target === 'vm' ? [] : ['shared/desktop-managed-links.sh']),
        ];
        for (const file of files) {
            fs.mkdirSync(path.join(copy, path.dirname(file)), { recursive: true });
            fs.copyFileSync(path.join(root, file), path.join(copy, file));
        }
        const entries = managedLinks(copy, target, path.join(copy, 'home'));
        assert.ok(entries.length >= 6, `${target} should still resolve universal links`);
    }
});

test('git-profile ignores a malformed ~/.gitconfig when reading or writing local.gitconfig', async () => {
    // Arrange
    const home = newHome('broken-global-gitconfig');
    fs.writeFileSync(path.join(home, '.gitconfig'), '[broken\n');
    const override = path.join(home, 'local.gitconfig');
    const originalHome = process.env.HOME;
    process.env.HOME = home;
    try {
        // Act
        await configureProfile(['work'], { override, interactive: true, ask: async () => 'me@work.example', log() {} });
    } finally {
        process.env.HOME = originalHome;
    }

    // Assert
    assert.equal(
        run('git', ['config', '--file', override, 'user.email'], {
            env: { ...process.env, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1' },
        }).trim(),
        'me@work.example',
    );
});

test('linking removes stale links into the checkout and leaves everything else alone', () => {
    // Arrange
    // The shape a dropped MANAGED_LINKS entry leaves behind: the old
    // ~/.local/share/wallpapers -> <repo>/shared/wallpaper after it was deleted.
    const home = newHome('stale');
    const share = path.join(home, '.local/share');
    fs.mkdirSync(share, { recursive: true });
    const stale = path.join(share, 'wallpapers');
    fs.symlinkSync(path.join(root, 'shared/wallpaper'), stale);
    const relativeStale = path.join(home, '.config/old-tool');
    fs.mkdirSync(path.dirname(relativeStale), { recursive: true });
    fs.symlinkSync(path.relative(path.dirname(relativeStale), path.join(root, 'gone/old-tool')), relativeStale);
    const working = path.join(home, '.config/readme-link');
    fs.symlinkSync(path.join(root, 'README.md'), working);
    const elsewhere = path.join(share, 'not-ours');
    fs.symlinkSync(path.join(testRoot, 'missing-outside-the-checkout'), elsewhere);
    const nested = path.join(share, 'deep/stale');
    fs.mkdirSync(path.dirname(nested), { recursive: true });
    fs.symlinkSync(path.join(root, 'gone/deep'), nested);
    const file = path.join(share, 'real-file');
    fs.writeFileSync(file, 'mine');

    // Act
    const output = link(home, path.join(home, 'backups'));

    // Assert
    assert.equal(fs.lstatSync(stale, { throwIfNoEntry: false }), undefined, 'a dangling link into initd is removed');
    assert.equal(fs.lstatSync(relativeStale, { throwIfNoEntry: false }), undefined, 'relative targets are resolved too');
    assert.match(output, /Removed stale link .*wallpapers/);
    assertLink(working, path.join(root, 'README.md'));
    assert.ok(fs.lstatSync(elsewhere).isSymbolicLink(), 'a dangling link outside initd is not ours');
    assert.ok(fs.lstatSync(nested).isSymbolicLink(), 'subdirectories are not scanned');
    assert.equal(fs.readFileSync(file, 'utf8'), 'mine');
    assert.equal(fs.existsSync(path.join(home, 'backups')), false, 'nothing stale is worth a backup');
});
