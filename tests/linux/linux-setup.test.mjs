// Fedora Workstation (Linux) bootstrap, hooks, app setup, and real mise
// configuration tests.
// Exercises:
//   1. Declarative mise config & dotfiles against the real `mise` binary in a
//      disposable $HOME (linux-personal env set, all 26 Linux +
//      shared CLI/desktop/personal symlinks, backups,
//      declarative COPRs, dnf drop-in, /etc drop-ins + reloads, Docker socket
//      activation, and hook ordering).
//   2. Linux app setup (linux/setup-apps.mjs: Firefox profile discovery, links,
//      zoom safety, default browser).
//   3. Linux hooks (linux/hooks.sh: Docker conflict guard, video
//      codecs, unused daemons, firewall, Wi-Fi power save and scan scripts, i2c access,
//      gsettings, blueman headless, local fonts, wallpapers, firmware).
//   4. Thin linux/bootstrap.sh wrapper and shared fisher hook.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { configureFirefox, findProfileDirectory, setDefaultBrowser, BROWSER } from '../../linux/setup-apps.mjs';

const root = path.resolve(fileURLToPath(new URL('../..', import.meta.url)));
const miseConfigSource = path.join(root, 'shared/configs/mise/.config/mise');
const hasMise = spawnSync('mise', ['--version'], { encoding: 'utf8' }).status === 0;
const noMise = !hasMise && 'mise is not installed';

function fixture(t) {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-linux-test-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    return {
        home,
        run(code, script = 'linux/hooks.sh') {
            return spawnSync('bash', ['-c', 'source "$1"\n' + code, 'fixture', path.join(root, script)], {
                env: {
                    ...process.env, HOME: home, BACKUP_ROOT: path.join(home, 'backup'),
                    NO_COLOR: '1', INITD_NODE: process.execPath,
                },
                encoding: 'utf8', timeout: 10000,
            });
        },
    };
}

function miseFixture(t) {
    const home = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'initd-mise-linux-')));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    fs.mkdirSync(path.join(home, '.config'), { recursive: true });
    // A copy without *.local.toml, so this machine's own overrides stay out.
    const miseConfig = path.join(home, '.config/mise');
    fs.cpSync(miseConfigSource, miseConfig, { recursive: true, filter: file => !file.endsWith('.local.toml') });
    fs.symlinkSync(root, path.join(home, '.config/initd'));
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
    const trusted = mise('trust', miseConfig);
    assert.equal(trusted.status, 0, trusted.stderr);
    return { home, env, mise };
}

// ── Real mise config & dotfiles integration ───────────────────────────────────

test('miserc.toml loads the expected layered config files for linux-personal', { skip: noMise }, t => {
    // Arrange
    const f = miseFixture(t);

    // Act
    const personal = f.mise('-E', 'linux-personal', 'config', 'ls');

    // Assert
    assert.equal(personal.status, 0, personal.stderr);
    const files = out => out.trim().split('\n').map(line => line.trim().split(/\s+/)[0]);
    assert.deepEqual(files(personal.stdout), [
        '~/.config/mise/config.toml',
        '~/.config/mise/config.linux.toml',
        '~/.config/mise/config.desktop.toml',
        '~/.config/mise/config.personal.toml',
        '~/.config/mise/config.desktop-personal.toml',
        '~/.config/mise/config.agents.toml',
    ]);
});

test('mise dotfiles deploys every Linux personal config and backs up unmanaged files', { skip: noMise }, t => {
    // Arrange
    const f = miseFixture(t);
    fs.writeFileSync(path.join(f.home, '.gtkrc-2.0'), 'user original gtkrc\n');

    // Act
    const applyPersonal = f.mise('-E', 'linux-personal', '--no-hooks', 'dot', 'apply', '--force', '--yes');

    // Assert
    assert.equal(applyPersonal.status, 0, applyPersonal.stderr);
    const expectedLinks = [
        ['.gitconfig', 'shared/configs/git/gitconfig'],
        ['.config/fish', 'shared/configs/fish/.config/fish'],
        ['.config/nvim', 'shared/configs/nvim/.config/nvim'],
        ['.config/starship.toml', 'shared/configs/starship/.config/starship.toml'],
        ['.config/tmux', 'shared/configs/tmux/.config/tmux'],
        ['.config/kitty', 'shared/configs/kitty/.config/kitty'],
        ['.ssh/config', 'shared/configs/ssh/.ssh/config'],
        ['.ssh/dev-box.sh', 'shared/configs/ssh/.ssh/dev-box.sh'],
        ['.config/hypr', 'linux/configs/hypr'],
        ['.config/hyprmoncfg', 'linux/configs/hyprmoncfg'],
        ['.config/quickshell', 'linux/configs/quickshell'],
        ['.config/rofi', 'linux/configs/rofi'],
        ['.config/dunst', 'linux/configs/dunst'],
        ['.config/fontconfig', 'linux/configs/fontconfig'],
        ['.config/gtk-3.0', 'linux/configs/gtk-3.0'],
        ['.config/gtk-4.0', 'linux/configs/gtk-4.0'],
        ['.gtkrc-2.0', 'linux/configs/gtkrc-2.0'],
        ['.icons/default/index.theme', 'linux/configs/icons-default/index.theme'],
        ['.local/share/applications/whatsapp.desktop', 'linux/configs/applications/whatsapp.desktop'],
        ['.config/systemd/user/initd-hyprland-session.service', 'linux/configs/systemd/user/initd-hyprland-session.service'],
        ['.config/systemd/user/hyprmoncfgd.service.d', 'linux/configs/systemd/user/hyprmoncfgd.service.d'],
        ['.config/systemd/user/night-light.service', 'linux/configs/systemd/user/night-light.service'],
        ['.config/systemd/user/night-light-schedule.service', 'linux/configs/systemd/user/night-light-schedule.service'],
        ['.config/systemd/user/night-light-schedule.timer', 'linux/configs/systemd/user/night-light-schedule.timer'],
        ['.config/systemd/user/initd-quickshell.service', 'linux/configs/systemd/user/initd-quickshell.service'],
        ['.config/systemd/user/initd-wallpaper-rotate.service', 'linux/configs/systemd/user/initd-wallpaper-rotate.service'],
        ['.config/systemd/user/initd-wallpaper-rotate.timer', 'linux/configs/systemd/user/initd-wallpaper-rotate.timer'],
        ['.config/night-light-toggle.mjs', 'linux/scripts/night-light-toggle.mjs'],
        ['.config/audio-ports.mjs', 'linux/scripts/audio-ports.mjs'],
        ['.config/screenshot.mjs', 'linux/scripts/screenshot.mjs'],
        ['.config/wallpaper.mjs', 'linux/scripts/wallpaper.mjs'],
        ['.config/idle.sh', 'linux/scripts/idle.sh'],
        ['.config/brightness.sh', 'linux/scripts/brightness.sh'],
    ];
    for (const [relHome, relSource] of expectedLinks) {
        assert.equal(fs.readlinkSync(path.join(f.home, relHome)), path.join(root, relSource), relHome);
    }
    const localGit = path.join(f.home, '.config/git/local.gitconfig');
    assert.equal(fs.statSync(localGit).mode & 0o777, 0o600);
    assert.equal(fs.readFileSync(localGit, 'utf8'), '[user]\n\temail = vishnukg@gmail.com\n');

    const backupRoot = path.join(f.home, '.local/state/mise/dotfiles-backups');
    const backups = fs.readdirSync(backupRoot, { recursive: true }).filter(p => p.endsWith('.gtkrc-2.0'));
    assert.equal(backups.length, 1);
    assert.equal(fs.readFileSync(path.join(backupRoot, backups[0]), 'utf8'), 'user original gtkrc\n');
});

test('config.linux.toml declares COPRs, repos, dnf weak-deps config, /etc drop-ins with live reloads, and Docker socket activation', () => {
    // Arrange / Act
    const toml = fs.readFileSync(path.join(miseConfigSource, 'config.linux.toml'), 'utf8');
    const dnfConf = fs.readFileSync(path.join(root, 'linux/configs/dnf/90-initd.conf'), 'utf8');
    const countme = fs.readFileSync(path.join(root, 'linux/configs/dnf/90-initd-countme.repo'), 'utf8');

    // Assert: COPRs & pre-packages dnf config (weak deps off, parallel downloads)
    assert.match(toml, /copr = "sdegler\/hyprland"/);
    assert.match(dnfConf, /^max_parallel_downloads=10$/m);
    assert.match(dnfConf, /^install_weak_deps=False$/m);
    assert.match(toml, /\[bootstrap\.files\."\/etc\/dnf\/libdnf5\.conf\.d\/90-initd\.conf"\][\s\S]*?phase\s*=\s*"pre-packages"/);
    assert.match(toml, /\[bootstrap\.files\."\/etc\/dnf\/repos\.override\.d\/90-initd-countme\.repo"\]/);
    assert.match(countme, /^\[\*\]\ncountme=0$/m);

    // Assert: third-party repos keep GPG verification enabled
    for (const repo of ['docker-ce.repo', '1password.repo', 'brave-browser.repo']) {
        assert.match(toml, new RegExp(`\\[bootstrap\\.files\\."/etc/yum\\.repos\\.d/${repo.replace('.', '\\.')}"\\][\\s\\S]*?gpgcheck=1`), repo);
    }
    assert.match(toml, /1password\.repo"[\s\S]*?repo_gpgcheck=1[\s\S]*?gpgkey=https:\/\/downloads\.1password\.com\/linux\/keys\/1password\.asc/);

    // Assert: every /etc drop-in has its matching live reload and expected mode
    assert.match(toml, /zram-generator\.conf"[\s\S]*?on_change\s*=\s*"sudo systemctl daemon-reload"/);
    assert.match(toml, /90-initd\.conf"[\s\S]*?systemd-sysctl \/etc\/sysctl\.d\/90-initd\.conf/);
    assert.match(toml, /journald\.conf\.d\/90-initd\.conf"[\s\S]*?journalctl --vacuum-size=250M --vacuum-time=2weeks/);
    assert.match(toml, /initd-lid-switch\.conf"[\s\S]*?systemctl kill -s HUP systemd-logind\.service/);
    assert.match(toml, /90-initd-wakeup\.rules"[\s\S]*?udevadm trigger --action=add --subsystem-match=usb/);
    assert.match(toml, /90-initd-wifi-powersave"[\s\S]*?mode\s*=\s*"0755"[\s\S]*?90-initd-wifi-powersave apply/);
    assert.match(toml, /90-initd-wifi-bgscan"\][\s\S]*?mode\s*=\s*"0755"[\s\S]*?90-initd-wifi-bgscan apply/);
    assert.match(toml, /initd-bluetooth\.conf"[\s\S]*?dracut -f --regenerate-all/);

    // Assert: Docker socket activation without stopping running containers
    assert.match(toml, /\[bootstrap\.services\."docker\.service"\][\s\S]*?state\s*=\s*"unchanged"[\s\S]*?enabled\s*=\s*false/);
    assert.match(toml, /\[bootstrap\.services\."docker\.socket"\][\s\S]*?state\s*=\s*"running"[\s\S]*?enabled\s*=\s*true/);
    assert.match(toml, /login_shell = "\/usr\/bin\/fish"/);
    assert.doesNotMatch(toml, /"dnf:neovim"/, 'neovim is managed by mise [tools], not dnf');
    assert.doesNotMatch(toml, /"dnf:hyprmoncfg"/, 'hyprmoncfg comes from upstream release rpm in linux/hooks.sh');
});

// mise fails the run when a file's parent directory is missing. An upgraded
// laptop has them all, so only a fresh Fedora install would ever notice.
test('every /etc drop-in lands in a directory Fedora ships or the config declares', () => {
    // Arrange: owned by the systemd, systemd-udev, dracut, NetworkManager and libdnf5 packages.
    const shipped = new Set([
        '/etc/systemd', '/etc/modules-load.d', '/etc/sysctl.d', '/etc/udev/rules.d', '/etc/dracut.conf.d',
        '/etc/NetworkManager/dispatcher.d', '/etc/dnf/libdnf5.conf.d', '/etc/dnf/repos.override.d', '/etc/yum.repos.d',
    ]);
    const toml = fs.readFileSync(path.join(miseConfigSource, 'config.linux.toml'), 'utf8');
    const declared = kind => [...toml.matchAll(new RegExp(`^\\[bootstrap\\.${kind}\\."([^"]+)"\\]`, 'gm'))].map(match => match[1]);
    const directories = new Set(declared('directories'));

    // Act
    const files = declared('files');
    const orphans = files.filter(file => !shipped.has(path.dirname(file)) && !directories.has(path.dirname(file)));

    // Assert
    assert.ok(files.length > 10, files.join('\n'));
    assert.deepEqual(orphans, []);
});

// ── Firefox & desktop app setup (linux/setup-apps.mjs) ────────────────────────

test('Firefox setup links user.js and userChrome.css, backing up an existing one, and relinks idempotently', t => {
    // Arrange
    const f = fixture(t);
    const profile = path.join(f.home, 'profile');
    fs.mkdirSync(path.join(profile, 'chrome'), { recursive: true });
    fs.writeFileSync(path.join(profile, 'user.js'), 'user settings');
    const registry = path.join(f.home, '.mozilla/firefox');
    fs.mkdirSync(registry, { recursive: true });
    fs.writeFileSync(path.join(registry, 'profiles.ini'), `[InstallTEST]\nDefault=${profile}\n`);
    const options = {
        home: f.home, configHome: path.join(f.home, '.config'), backupRoot: path.join(f.home, 'backup'),
        run: () => ({ status: 1 }), log() {}, warn() {},
    };

    // Act
    configureFirefox(options);
    configureFirefox(options);

    // Assert
    assert.equal(fs.readFileSync(path.join(f.home, 'backup/profile/user.js'), 'utf8'), 'user settings');
    assert.equal(fs.realpathSync(path.join(profile, 'user.js')), path.join(root, 'linux/configs/firefox/user.js'));
    assert.equal(fs.realpathSync(path.join(profile, 'chrome/userChrome.css')), path.join(root, 'linux/configs/firefox/chrome/userChrome.css'));
    assert.deepEqual(fs.readdirSync(path.join(profile, 'chrome')), ['userChrome.css']);
});

test('fresh Firefox profile lookup creates a profile and returns its resolved path', t => {
    // Arrange
    const { home } = fixture(t);
    const calls = [];
    const options = { home, configHome: path.join(home, '.config'), run(command, args) {
        calls.push([command, args]);
        const registry = path.join(home, '.mozilla/firefox');
        fs.mkdirSync(registry, { recursive: true });
        fs.writeFileSync(path.join(registry, 'profiles.ini'), '[InstallTEST]\nDefault=created\n');
        return { status: 0 };
    } };

    // Act
    const profile = findProfileDirectory(options);

    // Assert
    assert.equal(calls.length, 1);
    assert.deepEqual([calls[0][0], calls[0][1][0], calls[0][1][1], calls[0][1][3]], ['firefox', '--headless', '--screenshot', 'about:blank']);
    assert.equal(profile, path.join(home, '.mozilla/firefox/created'));
});

test('Firefox discovery respects legacy roots, XDG roots, and absolute paths', t => {
    // Arrange
    const { home } = fixture(t);
    const configHome = path.join(home, 'xdg');
    const legacy = path.join(home, '.mozilla/firefox');
    const xdg = path.join(configHome, 'mozilla/firefox');
    for (const directory of [legacy, xdg]) fs.mkdirSync(directory, { recursive: true });
    fs.writeFileSync(path.join(legacy, 'profiles.ini'), '[InstallTEST]\nDefault=legacy\n');
    const absolute = path.join(home, 'custom profile');
    fs.writeFileSync(path.join(xdg, 'profiles.ini'), `[InstallTEST]\nDefault=${absolute}\n`);
    const options = { home, configHome, run() { assert.fail('existing profile must not launch Firefox'); } };

    // Act
    const legacyDefault = findProfileDirectory(options);

    // Assert
    assert.equal(legacyDefault, path.join(legacy, 'legacy'));

    // Arrange
    fs.unlinkSync(path.join(legacy, 'profiles.ini'));

    // Act
    const absoluteXdgDefault = findProfileDirectory(options);

    // Assert
    assert.equal(absoluteXdgDefault, absolute);
});

test('Firefox zoom is skipped when running or process status is unavailable, and database errors are nonfatal', t => {
    // Arrange
    const { home } = fixture(t);
    const registry = path.join(home, '.mozilla/firefox');
    const profile = path.join(registry, 'profile');
    fs.mkdirSync(profile, { recursive: true });
    fs.writeFileSync(path.join(registry, 'profiles.ini'), '[InstallTEST]\nDefault=profile\n');
    const database = path.join(profile, 'content-prefs.sqlite');
    fs.writeFileSync(database, 'invalid database');
    const warnings = [];
    const options = { home, configHome: path.join(home, '.config'), log() {}, warn: message => warnings.push(message) };

    // Act
    for (const result of [{ status: 0 }, { error: new Error('pgrep missing') }, { status: 1 }]) {
        const profileDirectory = configureFirefox({ ...options, run: () => result });
        assert.equal(profileDirectory, profile);
    }

    // Assert
    assert.match(warnings[0], /Firefox is running/);
    assert.match(warnings[1], /Cannot determine/);
    assert.match(warnings[2], /Could not update/);
    assert.equal(fs.readFileSync(database, 'utf8'), 'invalid database');
});

test('an unavailable Firefox install or failed initialization leaves the profile absent', t => {
    // Arrange
    const { home } = fixture(t);
    const warnings = [];
    const options = { home, configHome: path.join(home, '.config'), warn: message => warnings.push(message) };

    // Act
    const withoutFirefoxInstalled = findProfileDirectory({ ...options, run: () => ({ error: { code: 'ENOENT' } }) });

    // Assert
    assert.equal(withoutFirefoxInstalled, null);
    assert.deepEqual(warnings, []);

    // Act
    const afterFailedInitialization = findProfileDirectory({ ...options, run: () => ({ status: 1 }) });

    // Assert
    assert.equal(afterFailedInitialization, null);
    assert.match(warnings[0], /could not initialize/);
    assert.equal(fs.existsSync(path.join(home, '.mozilla')), false);
});

function recorder(answers) {
    const calls = [];
    const run = (command, args) => {
        calls.push([command, ...args]);
        if (command === 'xdg-settings') return answers[args[0]];
        return { status: 1 };
    };
    return { calls, run };
}

function installedBrave(t) {
    const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-brave-desktop-'));
    t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
    const desktop = path.join(directory, BROWSER);
    fs.writeFileSync(desktop, '[Desktop Entry]\n');
    return desktop;
}

test('Brave becomes the default browser when something else is', t => {
    // Arrange
    const desktop = installedBrave(t);
    const { calls, run } = recorder({ get: { status: 0, stdout: 'org.mozilla.firefox.desktop\n' }, set: { status: 0 } });
    const warnings = [];

    // Act
    setDefaultBrowser({ desktop, run, log() {}, warn: message => warnings.push(message) });

    // Assert
    assert.deepEqual(calls.at(-1), ['xdg-settings', 'set', 'default-web-browser', BROWSER]);
    assert.deepEqual(warnings, []);
});

test('Default browser is left alone when Brave already holds it', t => {
    // Arrange
    const desktop = installedBrave(t);
    const { calls, run } = recorder({ get: { status: 0, stdout: `${BROWSER}\n` } });

    // Act
    setDefaultBrowser({ desktop, run, log() {}, warn() {} });

    // Assert
    assert.deepEqual(calls, [['xdg-settings', 'get', 'default-web-browser']]);
});

test('Default browser is not touched while Brave is not installed, and a failed change only warns', t => {
    // Arrange
    const desktop = installedBrave(t);
    const { calls, run } = recorder({ get: { status: 1 }, set: { status: 3, stderr: 'xdg-settings: boom\n' } });
    const warnings = [];

    // Act
    setDefaultBrowser({ desktop: path.join(path.dirname(desktop), 'missing.desktop'), run, log() {}, warn() {} });

    // Assert
    assert.deepEqual(calls, []);

    // Act
    setDefaultBrowser({ desktop, run, log() {}, warn: message => warnings.push(message) });

    // Assert
    assert.deepEqual(warnings, ['Could not make Brave the default browser: xdg-settings: boom']);
});

test('linux/hooks.sh firefox runs setup-apps.mjs firefox through mise exec node@lts', t => {
    // Arrange
    const f = fixture(t);
    const registry = path.join(f.home, '.mozilla/firefox');
    fs.mkdirSync(registry, { recursive: true });
    fs.writeFileSync(path.join(registry, 'profiles.ini'), '[InstallTEST]\nDefault=profile\n');
    const bin = path.join(f.home, 'bin');
    fs.mkdirSync(bin);
    fs.writeFileSync(path.join(bin, 'mise'), [
        '#!/bin/bash',
        '[[ "$1" == -C && "$3" == exec && "$4" == node@lts && "$5" == -- && "$6" == node ]] || exit 98',
        'shift 6',
        'exec "$INITD_NODE" "$@"',
    ].join('\n'), { mode: 0o755 });

    // Act
    const result = spawnSync('bash', [path.join(root, 'linux/hooks.sh'), 'firefox'], {
        env: { ...process.env, PATH: `${bin}:/usr/bin:/bin`, HOME: f.home, NO_COLOR: '1', INITD_NODE: process.execPath },
        encoding: 'utf8', timeout: 10000,
    });

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    assert.match(result.stderr + result.stdout, /Firefox (is running|preferences are not initialized)/);
});

// ── Linux hooks (linux/hooks.sh) ──────────────────────────────────────────────

test('check_docker_conflicts refuses conflicting packages and passes when clean', t => {
    // Arrange
    const shell = fixture(t);

    // Act
    const clean = shell.run('rpm() { return 1; }\ncheck_docker_conflicts');
    const conflict = shell.run('rpm() { [[ "$2" == podman-docker || "$2" == moby-engine ]]; }\ncheck_docker_conflicts');

    // Assert
    assert.equal(clean.status, 0, clean.stderr);
    assert.notEqual(conflict.status, 0);
    assert.match(conflict.stderr, /conflict with: moby-engine podman-docker/);
});

test('absent optional daemons do not abort Linux setup', t => {
    // Arrange
    const shell = fixture(t);
    const script = `
systemctl() {
    if [[ "$1" == show ]]; then echo not-found; return 0; fi
    if [[ "$2" == packagekit.service ]]; then echo masked; return 0; fi
    return 1
}
sudo() { echo 'unexpected sudo' >&2; return 99; }
disable_unused_daemons
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    assert.doesNotMatch(result.stderr, /unexpected sudo/);
});

const firewallMock = `
firewall-cmd() {
    case "$1" in
        --state) [[ -z "\${FW_DOWN:-}" ]]; return ;;
        --get-default-zone) echo FedoraWorkstation; return 0 ;;
    esac
    local word kind state="$FW_STATE"
    [[ " $* " == *" --permanent "* ]] && state="$FW_SAVED"
    case " $* " in
        *" --list-ports "*) kind=port ;;
        *" --list-services "*) kind=service ;;
        *) return 2 ;;
    esac
    for word in $state; do
        [[ "$word" == "$kind:"* ]] && printf '%s ' "\${word#*:}"
    done
    echo
}
covered() {
    local word range="\${2%/*}" proto="\${2#*/}"
    for word in $1; do
        [[ "$word" == port:*-*/"$proto" ]] || continue
        word="\${word#port:}"
        word="\${word%/*}"
        (( \${word%-*} <= \${range%-*} && \${range#*-} <= \${word#*-} )) && return 0
    done
    return 1
}
sudo() {
    echo "$*" >> "$HOME/calls"
    local arg kinds=" " name=FW_STATE
    for arg; do
        [[ "$arg" == --add-*=* || "$arg" == --remove-*=* ]] || continue
        [[ "$kinds" == *" \${arg%%=*} "* ]] || kinds+="\${arg%%=*} "
    done
    if (( $(wc -w <<<"$kinds") > 1 )); then echo "mixed options:$kinds" >&2; return 2; fi
    [[ " $* " == *" --permanent "* ]] && name=FW_SAVED
    local state="\${!name}"
    for arg; do
        case "$arg" in
            --add-port=*) covered "$state" "\${arg#*=}" || state+="port:\${arg#*=} " ;;
            --add-*=*) arg="\${arg#--add-}"; state+="\${arg%%=*}:\${arg#*=} " ;;
            --remove-*=*) arg="\${arg#--remove-}"; state="\${state/ \${arg%%=*}:\${arg#*=} / }" ;;
        esac
    done
    printf -v "$name" '%s' "$state"
}
`;

test('firewall closes the stock zone above 1024 in both scopes, keeps mDNS and AirPlay, then stays quiet', t => {
    // Arrange
    const shell = fixture(t);
    const script = `${firewallMock}
FW_SAVED=" service:ssh port:1025-65535/udp port:1025-65535/tcp "
FW_STATE="$FW_SAVED"
configure_firewall
configure_firewall
echo "saved:$FW_SAVED"
echo "running:$FW_STATE"
`;

    // Act
    const result = shell.run(script);
    const calls = fs.readFileSync(path.join(shell.home, 'calls'), 'utf8').trim().split('\n');
    const state = scope => result.stdout.match(new RegExp(`^${scope}:(.*)$`, 'm'))[1].trim().split(/\s+/).sort();

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    const changes = ['--remove-port=1025-65535/tcp', '--remove-port=1025-65535/udp', '--add-service=mdns', '--add-port=6001-6129/udp'];
    assert.deepEqual(calls, [
        ...changes.map(change => `firewall-cmd --zone=FedoraWorkstation --permanent ${change}`),
        ...changes.map(change => `firewall-cmd --zone=FedoraWorkstation ${change}`),
    ], 'one change per call, removals first, and the second run must not invoke sudo');
    for (const scope of ['saved', 'running']) {
        assert.deepEqual(state(scope), ['port:6001-6129/udp', 'service:mdns', 'service:ssh'], scope);
    }
});

test('firewall finishes a half-applied run: saved config closed, running firewall untouched', t => {
    // Arrange
    const shell = fixture(t);
    const script = `${firewallMock}
FW_SAVED=" service:ssh "
FW_STATE=" service:ssh port:1025-65535/udp port:1025-65535/tcp "
configure_firewall
echo "saved:$FW_SAVED"
echo "running:$FW_STATE"
`;

    // Act
    const result = shell.run(script);
    const calls = fs.readFileSync(path.join(shell.home, 'calls'), 'utf8').trim().split('\n');
    const state = scope => result.stdout.match(new RegExp(`^${scope}:(.*)$`, 'm'))[1].trim().split(/\s+/).sort();

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    assert.deepEqual(calls, [
        'firewall-cmd --zone=FedoraWorkstation --permanent --add-service=mdns',
        'firewall-cmd --zone=FedoraWorkstation --permanent --add-port=6001-6129/udp',
        'firewall-cmd --zone=FedoraWorkstation --remove-port=1025-65535/tcp',
        'firewall-cmd --zone=FedoraWorkstation --remove-port=1025-65535/udp',
        'firewall-cmd --zone=FedoraWorkstation --add-service=mdns',
        'firewall-cmd --zone=FedoraWorkstation --add-port=6001-6129/udp',
    ]);
    for (const scope of ['saved', 'running']) {
        assert.deepEqual(state(scope), ['port:6001-6129/udp', 'service:mdns', 'service:ssh'], scope);
    }
});

test('firewall step asks for nothing when the zone is already closed or firewalld is down', t => {
    // Arrange
    const shell = fixture(t);
    const script = `${firewallMock}
sudo() { echo 'unexpected sudo' >&2; return 99; }
FW_SAVED=" service:ssh service:mdns port:6001-6129/udp "
FW_STATE="$FW_SAVED"
configure_firewall
FW_DOWN=1 configure_firewall
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    assert.doesNotMatch(result.stderr, /unexpected sudo/);
    assert.match(result.stdout + result.stderr, /Firewall already closed above 1024/);
    assert.match(result.stdout + result.stderr, /firewalld is not running/);
});

test('Wi-Fi power save script turns it off on AC, on on battery, and only for wireless interfaces', t => {
    // Arrange
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-wifi-powersave-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    const sys = path.join(home, 'sys');
    const write = (file, text) => { fs.mkdirSync(path.dirname(file), { recursive: true }); fs.writeFileSync(file, text); };
    write(path.join(sys, 'class/power_supply/ADP1/type'), 'Mains\n');
    write(path.join(sys, 'class/power_supply/BAT0/type'), 'Battery\n');
    write(path.join(sys, 'class/power_supply/ucsi-source-psy-USBC000:001/type'), 'USB\n');
    write(path.join(sys, 'class/power_supply/ucsi-source-psy-USBC000:001/online'), '1\n');
    fs.mkdirSync(path.join(sys, 'class/net/wlan0/wireless'), { recursive: true });
    fs.mkdirSync(path.join(sys, 'class/net/eth0'), { recursive: true });
    const bin = path.join(home, 'bin');
    const calls = path.join(home, 'calls');
    write(path.join(bin, 'iw'), `#!/bin/sh\necho "$*" >> ${JSON.stringify(calls)}\n`);
    fs.chmodSync(path.join(bin, 'iw'), 0o755);
    const script = path.join(root, 'linux/configs/networkmanager/90-initd-wifi-powersave');
    const run = (...args) => {
        fs.rmSync(calls, { force: true });
        const result = spawnSync(script, args, {
            env: { PATH: `${bin}:/usr/bin:/bin`, INITD_SYS: sys }, encoding: 'utf8', timeout: 10000,
        });
        assert.equal(result.status, 0, result.stderr);
        return fs.existsSync(calls) ? fs.readFileSync(calls, 'utf8').trim().split('\n') : [];
    };

    // Act / Assert: on AC
    write(path.join(sys, 'class/power_supply/ADP1/online'), '1\n');
    assert.deepEqual(run('apply'), ['dev wlan0 set power_save off']);
    assert.deepEqual(run('wlan0', 'up'), ['dev wlan0 set power_save off']);

    // Act / Assert: on battery - a UCSI supply still reading online=1 must not count as AC
    write(path.join(sys, 'class/power_supply/ADP1/online'), '0\n');
    assert.deepEqual(run('apply'), ['dev wlan0 set power_save on']);

    // Act / Assert: other dispatcher events and wired interfaces change nothing
    assert.deepEqual(run('wlan0', 'down'), []);
    assert.deepEqual(run('eth0', 'up'), []);
});

test('Wi-Fi scan script stops background scanning on the network in use, and only there', t => {
    // Arrange: a busctl that answers like wpa_supplicant and records what gets set
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-wifi-bgscan-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    const sys = path.join(home, 'sys');
    fs.mkdirSync(path.join(sys, 'class/net/wlan0/wireless'), { recursive: true });
    fs.mkdirSync(path.join(sys, 'class/net/eth0'), { recursive: true });
    const bin = path.join(home, 'bin');
    fs.mkdirSync(bin);
    const log = path.join(home, 'log');
    fs.writeFileSync(path.join(bin, 'busctl'), `#!/bin/bash
printf '<%s>' "$@" >> "$BUSCTL_LOG"; echo >> "$BUSCTL_LOG"
case "$*" in
  *GetInterface*) [ -n "$SUPPLICANT" ] || exit 1; echo 'o "/fi/w1/wpa_supplicant1/Interfaces/3"' ;;
  *CurrentNetwork) echo "o \\"$NETWORK\\"" ;;
esac
`, { mode: 0o755 });
    const script = path.join(root, 'linux/configs/networkmanager/90-initd-wifi-bgscan');
    const network = '/fi/w1/wpa_supplicant1/Interfaces/3/Networks/7';
    const run = (args, env = {}) => {
        fs.rmSync(log, { force: true });
        const result = spawnSync(script, args, {
            env: { PATH: `${bin}:/usr/bin:/bin`, INITD_SYS: sys, BUSCTL_LOG: log, SUPPLICANT: '1', NETWORK: network, ...env },
            encoding: 'utf8', timeout: 10000,
        });
        assert.equal(result.status, 0, result.stderr);
        const calls = fs.existsSync(log) ? fs.readFileSync(log, 'utf8').trim().split('\n') : [];
        return { calls, set: calls.filter(call => call.startsWith('<set-property>')) };
    };
    const cleared = [
        `<set-property><fi.w1.wpa_supplicant1><${network}><fi.w1.wpa_supplicant1.Network><Properties><a{sv}><1><bgscan><s><>`,
    ];

    // Act / Assert: a new connection, and the one already up at install time
    const up = run(['wlan0', 'up']);
    assert.deepEqual(up.set, cleared);
    assert.match(up.calls[0], /^<--auto-start=no>.*<GetInterface><s><wlan0>$/);
    assert.deepEqual(run(['apply']).set, cleared);

    // Act / Assert: not connected, or no wpa_supplicant - nothing to change
    assert.deepEqual(run(['wlan0', 'up'], { NETWORK: '/' }).set, []);
    assert.deepEqual(run(['wlan0', 'up'], { SUPPLICANT: '' }).set, []);

    // Act / Assert: other dispatcher events and wired interfaces never reach D-Bus
    assert.deepEqual(run(['wlan0', 'down']).calls, []);
    assert.deepEqual(run(['eth0', 'up']).calls, []);
});

const rpmMock = installed => `
rpm() {
    if [[ "$1" == -E ]]; then echo 44; return; fi
    [[ "$1" == -q ]] && shift
    local name status=0
    for name in "$@"; do
        if ${installed}; then echo "\${name}-1.0-1.fc44.x86_64"; else echo "package \${name} is not installed"; status=1; fi
    done
    return "\${status}"
}`;

for (const state of ['fresh', 'restricted', 'configured', 'non-intel']) {
    test(`video codecs handle a ${state} Fedora install`, t => {
        // Arrange
        const f = fixture(t);
        const installed = state === 'configured';

        // Act
        const result = f.run(`
${rpmMock(`case "\${name}" in
            rpmfusion-*-release) [[ '${state}' != fresh ]] ;;
            libva-intel-media-driver) [[ '${state}' == restricted ]] ;;
            intel-media-driver) ${installed} ;;
            *) false ;;
        esac`)}
dnf() {
    ${installed} && printf '%s\\n' rpmfusion-free rpmfusion-free-updates rpmfusion-nonfree rpmfusion-nonfree-updates \\
        | sed 's/$/ RPM Fusion/'
}
has_intel_gpu() { [[ '${state}' != non-intel ]]; }
sudo() { printf '%s\\n' "$*" >> "$HOME/codec-calls"; }
touch "$HOME/codec-calls"
ensure_video_codecs
`);

        // Assert
        assert.equal(result.status, 0, result.stderr || result.stdout);
        const calls = fs.readFileSync(path.join(f.home, 'codec-calls'), 'utf8').trim().split('\n').filter(Boolean);
        if (installed) {
            assert.deepEqual(calls, []);
            assert.match(result.stdout, /already configured/);
            return;
        }
        const releases = calls.filter(call => call.includes('rpmfusion-'));
        if (state === 'fresh') {
            assert.equal(releases.filter(call => call.startsWith('dnf install')).length, 1, 'both release RPMs in one call');
            assert.match(releases[0], /rpmfusion-free-release-44\.noarch\.rpm .*rpmfusion-nonfree-release-44\.noarch\.rpm/);
        } else {
            assert.equal(calls.some(call => call.includes('-release-44.noarch.rpm')), false);
        }
        assert.ok(calls.some(call => /config-manager setopt rpmfusion-free.enabled=1/.test(call)));
        assert.equal(calls.includes('dnf swap -y libva-intel-media-driver intel-media-driver'), state === 'restricted');
        assert.equal(calls.includes('dnf install -y --setopt=install_weak_deps=False intel-media-driver'), state === 'fresh');
        assert.ok(calls.every(call => !call.includes('--allowerasing')));
    });
}

test('unused daemon cleanup disables loaded Fedora Workstation units in one call and masks static ones', t => {
    // Arrange
    const shell = fixture(t);
    const calls = path.join(shell.home, 'calls');
    const script = `
systemctl() {
    case "$1" in
        show)
            case "$5" in
                NetworkManager-wait-online.service|stratisd.service|switcheroo-control.service|mdmonitor.service|raid-check.timer|atd.service) echo loaded ;;
                *) echo not-found ;;
            esac ;;
        is-enabled)
            case "$2" in
                packagekit.service) echo masked ;;
                mdmonitor.service|switcheroo-control.service) echo static ;;
                *) echo enabled ;;
            esac ;;
        is-active) return 0 ;;
    esac
}
sudo() { echo "$*" >> ${JSON.stringify(calls)}; }
disable_unused_daemons
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    const sudoCalls = fs.readFileSync(calls, 'utf8').trim().split('\n');
    assert.deepEqual(sudoCalls, [
        'systemctl --quiet disable --now NetworkManager-wait-online.service stratisd.service raid-check.timer atd.service',
        'systemctl --quiet mask --now switcheroo-control.service mdmonitor.service',
    ]);
});

test('gsettings steps warn and continue when no D-Bus session is available (SSH/TTY)', t => {
    // Arrange
    const shell = fixture(t);
    const script = `
gsettings() {
    case "$1" in
        list-schemas) echo org.blueman.general ;;
        get) echo "@as []" ;;
        set) echo "Cannot autolaunch D-Bus without X11" >&2; return 1 ;;
    esac
}
apply_gsettings_theme
apply_gsettings_keyboard
configure_blueman_headless
printf 'continued\\n'
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    assert.match(result.stdout, /^continued$/m);
    assert.match(result.stderr, /could not write theme settings/);
    assert.match(result.stderr, /could not write keyboard settings/);
    assert.match(result.stderr, /could not update blueman settings/);
});

test('fisher is not left waiting on a scripted bootstrap stdin that never closes', t => {
    // Arrange: fisher reads plugin names from any non-tty stdin until EOF.
    const f = fixture(t);

    // Act
    const result = f.run(`
fish() { cat > /dev/null; printf 'fisher-synced\\n'; }
mkfifo "$HOME/stdin"
exec 3<> "$HOME/stdin" 0< "$HOME/stdin"
sync_fisher_plugins
`, 'shared/lib/bootstrap.sh');

    // Assert
    assert.equal(result.status, 0, result.error?.message ?? result.stderr);
    assert.match(result.stdout, /fisher-synced/);
});

for (const { name, writable, ruleInstalled, expectedSudo } of [
    { name: 'already accessible i2c devices need nothing', writable: true, ruleInstalled: true, expectedSudo: [] },
    { name: 'root-only i2c devices get the udev add re-triggered once', writable: false, ruleInstalled: true, expectedSudo: ['udevadm trigger --subsystem-match=i2c-dev --action=add'] },
    { name: 'root-only i2c devices without ddcutil are left alone', writable: false, ruleInstalled: false, expectedSudo: [] },
]) {
    test(`i2c access: ${name}`, t => {
        // Arrange
        const shell = fixture(t);
        const devices = path.join(shell.home, 'dev');
        const rules = path.join(shell.home, 'rules.d');
        const calls = path.join(shell.home, 'calls');
        fs.mkdirSync(devices);
        fs.mkdirSync(rules);
        for (const n of [13, 14])
            fs.writeFileSync(path.join(devices, `i2c-${n}`), '', { mode: writable ? 0o600 : 0o000 });
        if (ruleInstalled)
            fs.writeFileSync(path.join(rules, '60-ddcutil-i2c.rules'), 'SUBSYSTEM=="i2c-dev", TAG+="uaccess"\n');
        const script = `
export I2C_DEV_GLOB=${JSON.stringify(path.join(devices, 'i2c-*'))}
export UDEV_SYSTEM_RULES_DIR=${JSON.stringify(rules)}
sudo() { echo "$*" >> ${JSON.stringify(calls)}; }
grant_i2c_access
`;

        // Act
        const result = shell.run(script);

        // Assert
        assert.equal(result.status, 0, result.stderr || result.stdout);
        const sudoCalls = fs.existsSync(calls) ? fs.readFileSync(calls, 'utf8').trim().split('\n') : [];
        assert.deepEqual(sudoCalls, expectedSudo);
    });
}

test('i2c access: no devices at all is nothing to do', t => {
    // Arrange
    const shell = fixture(t);
    const script = `
export I2C_DEV_GLOB=${JSON.stringify(path.join(shell.home, 'none/i2c-*'))}
sudo() { echo "unexpected sudo $*" >&2; exit 1; }
grant_i2c_access
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    assert.match(result.stdout, /nothing to do/i);
});

for (const { name, current, expectedSet } of [
    { name: 'an empty plugin list gets all three tray plugins disabled', current: '@as []', expectedSet: "['!StatusIcon', '!ShowConnected', '!StatusNotifierItem']" },
    { name: 'a list with only StatusIcon off (the old step) gains the other two', current: "['!StatusIcon']", expectedSet: "['!StatusIcon', '!ShowConnected', '!StatusNotifierItem']" },
    { name: 'a list with all three off is left alone', current: "['!StatusIcon', '!ShowConnected', '!StatusNotifierItem']", expectedSet: null },
]) {
    test(`blueman headless: ${name}`, t => {
        // Arrange
        const shell = fixture(t);
        const calls = path.join(shell.home, 'calls');
        const script = `
gsettings() {
    echo "$*" >> ${JSON.stringify(calls)}
    case "$1" in
        list-schemas) echo org.blueman.general ;;
        get) echo ${JSON.stringify(current)} ;;
    esac
}
pgrep() { return 1; }
configure_blueman_headless
`;

        // Act
        const result = shell.run(script);

        // Assert
        assert.equal(result.status, 0, result.stderr || result.stdout);
        const sets = fs.readFileSync(calls, 'utf8').trim().split('\n').filter(c => c.startsWith('set '));
        assert.deepEqual(sets, expectedSet === null ? [] : [`set org.blueman.general plugin-list ${expectedSet}`]);
    });
}

test('blueman is configured even when gsettings keeps listing schemas after the match', t => {
    // Arrange: grep -q exits at the match, so under pipefail the producer's
    // SIGPIPE used to read as "schema not available".
    const shell = fixture(t);
    const calls = path.join(shell.home, 'calls');
    const script = `
gsettings() {
    case "$1" in
        list-schemas) echo org.blueman.general; for i in $(seq 3000); do echo "org.gnome.schema.number$i"; done ;;
        get) echo '@as []' ;;
        set) echo "$*" >> ${JSON.stringify(calls)} ;;
    esac
}
pgrep() { return 1; }
configure_blueman_headless
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.doesNotMatch(result.stderr, /schema not available/);
    assert.match(fs.readFileSync(calls, 'utf8'), /^set org\.blueman\.general plugin-list /);
});

const downloadSteps = `
for step in ensure_local_fonts sync_wallpapers disable_unused_daemons configure_firewall check_hyprland_session \\
    mask_desktop_user_units configure_user_units apply_gsettings_theme apply_gsettings_keyboard configure_blueman_headless; do
  eval "$step() { :; }"
done
fc-cache() { :; }
`;

test('a font or icon download that fails warns and lets the rest of the run carry on', t => {
    // Arrange
    const shell = fixture(t);

    // Act
    const result = shell.run(`${downloadSteps}
curl() { return 22; }
run_post_dotfiles
echo reached-the-end
`);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /reached-the-end/);
    for (const name of ['FiraCode Nerd Font', 'Symbols Nerd Font', 'MoreWaita']) assert.match(result.stderr, new RegExp(`${name}.*failed`));
});

// A truncated archive used to leave some .ttf files behind, and the next run
// took any .ttf as "already installed".
test('a truncated font archive leaves nothing that would pass as installed', t => {
    // Arrange
    const shell = fixture(t);
    const script = `${downloadSteps}
curl() { :; }
unzip() { local dir="\${!#}"; mkdir -p "$dir"; : > "$dir/half.ttf"; return 3; }
tar() { return 2; }
run_post_dotfiles
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    const fonts = path.join(shell.home, '.local/share/fonts');
    const left = fs.existsSync(fonts) ? fs.readdirSync(fonts, { recursive: true }).filter(file => file.endsWith('.ttf')) : [];
    assert.deepEqual(left, []);
    assert.equal(fs.existsSync(path.join(shell.home, '.local/share/icons/MoreWaita')), false);
});

test('downloaded fonts are installed once and left alone on the next run', t => {
    // Arrange
    const shell = fixture(t);
    const script = `${downloadSteps}
curl() { echo download >> "$HOME/calls"; }
unzip() { local dir="\${!#}"; mkdir -p "$dir"; : > "$dir/Font.ttf"; }
tar() { local dir="\${!#}"; mkdir -p "$dir/MoreWaita-main"; : > "$dir/MoreWaita-main/index.theme"; }
run_post_dotfiles
run_post_dotfiles
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.equal(fs.readFileSync(path.join(shell.home, 'calls'), 'utf8'), 'download\n'.repeat(3));
    for (const file of ['fonts/FiraCode/Font.ttf', 'fonts/SymbolsNerdFont/Font.ttf', 'icons/MoreWaita/index.theme']) {
        assert.ok(fs.existsSync(path.join(shell.home, '.local/share', file)), file);
    }
});

test('ensure_local_fonts links shared/fonts/berkeley-mono idempotently and skips when absent', t => {
    // Arrange
    const shell = fixture(t);
    const absent = shell.run(`SHARED_DIR=${JSON.stringify(path.join(shell.home, 'empty'))}\nensure_local_fonts`);
    assert.equal(absent.status, 0, absent.stderr);
    assert.equal(fs.existsSync(path.join(shell.home, '.local/share/fonts/berkeley-mono')), false);

    const shared = path.join(shell.home, 'shared');
    const src = path.join(shared, 'fonts/berkeley-mono');
    fs.mkdirSync(src, { recursive: true });

    // Act
    const linked = shell.run(`fc-cache() { :; }\nSHARED_DIR=${JSON.stringify(shared)}\nensure_local_fonts\nensure_local_fonts`);

    // Assert
    assert.equal(linked.status, 0, linked.stderr);
    assert.equal(fs.readlinkSync(path.join(shell.home, '.local/share/fonts/berkeley-mono')), src);
    assert.match(linked.stdout, /already linked/);
});

// `fwupdmgr update` exits 0 even with nothing to install; only `get-updates` says so, with a 2.
for (const [available, updated, message] of [
    [0, 0, /Firmware updated/],
    [0, 1, /Firmware update failed \(exit 1\)/],
    [2, 0, /already up to date/],
    [1, 0, /Firmware check failed \(exit 1\)/],
]) {
    test(`fwupdmgr get-updates exiting ${available} and update exiting ${updated} is reported, never reboots mid-run, and lets the update carry on`, t => {
        // Arrange
        const shell = fixture(t);
        const script = `
fwupdmgr() { :; }
sudo() {
  echo "$*" >> "$HOME/calls"
  case "$2" in
    get-updates) return ${available} ;;
    update) return ${updated} ;;
  esac
}
update_firmware
echo continued
`;

        // Act
        const result = shell.run(script);

        // Assert
        assert.equal(result.status, 0, result.stderr);
        assert.match(result.stdout + result.stderr, message);
        assert.match(result.stdout, /continued/);
        const calls = fs.readFileSync(path.join(shell.home, 'calls'), 'utf8');
        if (available === 0) assert.match(calls, /^fwupdmgr update .*--no-reboot-check/m);
        else {
            assert.doesNotMatch(calls, /^fwupdmgr update /m);
            assert.doesNotMatch(result.stdout, /Firmware updated/);
        }
    });
}

// ── Thin linux/bootstrap.sh wrapper ───────────────────────────────────────────

test('linux/bootstrap.sh post_update_platform runs full dnf upgrade, dnf autoremove, and firmware hook', t => {
    // Arrange
    const shell = fixture(t);
    const fakeLinux = path.join(shell.home, 'linux');
    fs.mkdirSync(fakeLinux, { recursive: true });
    fs.writeFileSync(path.join(fakeLinux, 'hooks.sh'), '#!/bin/bash\necho "hooks $*" >> "$HOME/calls"\n', { mode: 0o755 });

    // Act
    const result = shell.run(`
LINUX_DIR=${JSON.stringify(fakeLinux)}
sudo() { echo "sudo $*" >> "$HOME/calls"; }
post_update_platform
`, 'linux/bootstrap.sh');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(fs.readFileSync(path.join(shell.home, 'calls'), 'utf8').trim().split('\n'), [
        'sudo dnf upgrade --refresh -y',
        'sudo dnf autoremove -y',
        'hooks firmware',
    ]);
});

test('linux/bootstrap.sh CLI prints usage, resolves linux-personal without prompting, and rejects work/unknown arguments', t => {
    // Act
    const help = spawnSync('bash', [path.join(root, 'linux/bootstrap.sh'), '--help'], { encoding: 'utf8' });
    const bad = spawnSync('bash', [path.join(root, 'linux/bootstrap.sh'), '--update', 'extra'], { encoding: 'utf8' });
    const work = spawnSync('bash', [path.join(root, 'linux/bootstrap.sh'), 'work'], { encoding: 'utf8' });
    const shell = fixture(t);
    const resolved = shell.run('resolve_env_set linux </dev/null', 'linux/bootstrap.sh');

    // Assert
    assert.equal(help.status, 0);
    assert.match(help.stdout, /Usage: bootstrap\.sh/);
    assert.equal(bad.status, 1);
    assert.match(bad.stderr, /Unknown argument: extra/);
    assert.equal(work.status, 1);
    assert.match(work.stderr, /Unknown argument: work/);
    assert.equal(resolved.status, 0, resolved.stderr);
    assert.equal(resolved.stdout.trim(), 'linux-personal');
});
