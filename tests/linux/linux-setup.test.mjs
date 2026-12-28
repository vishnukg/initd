import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { configureFirefox, findProfileDirectory, setDefaultBrowser, BROWSER } from '../../linux/setup-apps.mjs';
import { installManagedLinks } from '../../shared/lib/link.mjs';

const root = fileURLToPath(new URL('../..', import.meta.url));
// setup.sh installs its system files with `install -D`, which on GNU creates
// the target's parent directories. BSD install (macOS) reads -D differently
// and fails, and setup.sh only ever runs on Fedora.
const noGnuInstall = process.platform !== 'linux' && 'needs GNU install -D (Linux only)';
function fixture(t) {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-linux-review-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    return {
        home,
        run(code, script = 'setup.sh') {
            const result = spawnSync('bash', ['-c', 'source "$1"\n' + code, 'fixture', path.join(root, 'linux', script)], {
                env: { ...process.env, HOME: home, BACKUP_ROOT: path.join(home, 'backup'), INITD_NODE: process.execPath },
                encoding: 'utf8', timeout: 10000,
            });
            return result;
        },
    };
}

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

test('Linux managed links install session scripts and Ghostty/GTK links, clean retired helpers, and preserve user files', t => {
    // Arrange
    const f = fixture(t);
    const old = path.join(f.home, '.config/audio-ports.sh');
    const oldDocker = path.join(f.home, '.config/docker-menu.mjs');
    const oldWeather = path.join(f.home, '.config/weather-popup.mjs');
    const oldTheme = path.join(f.home, '.config/theme.mjs');
    fs.mkdirSync(path.dirname(old), { recursive: true });
    fs.symlinkSync(path.join(root, 'linux/scripts/audio-ports.sh'), old);
    fs.symlinkSync(path.join(root, 'linux/scripts/docker-menu.mjs'), oldDocker);
    fs.symlinkSync(path.join(root, 'linux/scripts/weather-popup.mjs'), oldWeather);
    fs.symlinkSync(path.join(root, 'linux/scripts/theme.mjs'), oldTheme);
    const options = { root, home: f.home, backupRoot: path.join(f.home, 'backup'), log() {} };

    // Act
    installManagedLinks('linux', options);
    installManagedLinks('linux', options);

    // Assert: dangling retired links into initd are cleaned automatically.
    assert.equal(fs.lstatSync(old, { throwIfNoEntry: false }), undefined);
    assert.equal(fs.lstatSync(oldDocker, { throwIfNoEntry: false }), undefined);
    assert.equal(fs.lstatSync(oldWeather, { throwIfNoEntry: false }), undefined);
    assert.equal(fs.lstatSync(oldTheme, { throwIfNoEntry: false }), undefined);
    assert.equal(fs.realpathSync(path.join(f.home, '.config/ghostty-linux.conf')), path.join(root, 'linux/configs/ghostty/linux.conf'));
    assert.equal(fs.realpathSync(path.join(f.home, '.gtkrc-2.0')), path.join(root, 'linux/configs/gtkrc-2.0'));
    assert.equal(fs.realpathSync(path.join(f.home, '.icons/default/index.theme')), path.join(root, 'linux/configs/icons-default/index.theme'));
    for (const name of ['night-light-toggle.mjs', 'audio-ports.mjs', 'screenshot.mjs', 'wallpaper.mjs', 'idle.sh', 'brightness.sh']) {
        assert.equal(fs.realpathSync(path.join(f.home, '.config', name)), path.join(root, 'linux/scripts', name));
    }

    // Arrange: unrelated user files at retired names are left alone.
    fs.writeFileSync(old, 'user helper');
    fs.writeFileSync(oldDocker, 'user docker helper');

    // Act
    installManagedLinks('linux', options);

    // Assert
    assert.equal(fs.readFileSync(old, 'utf8'), 'user helper');
    assert.equal(fs.readFileSync(oldDocker, 'utf8'), 'user docker helper');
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
        // Act
        const profileDirectory = configureFirefox({ ...options, run: () => result });

        // Assert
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

function installedFirefox(t) {
    const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-firefox-desktop-'));
    t.after(() => fs.rmSync(directory, { recursive: true, force: true }));
    const desktop = path.join(directory, BROWSER);
    fs.writeFileSync(desktop, '[Desktop Entry]\n');
    return desktop;
}

test('Firefox becomes the default browser when something else is', t => {
    // Arrange
    const desktop = installedFirefox(t);
    const { calls, run } = recorder({ get: { status: 0, stdout: 'brave-browser.desktop\n' }, set: { status: 0 } });
    const warnings = [];

    // Act
    setDefaultBrowser({ desktop, run, log() {}, warn: message => warnings.push(message) });

    // Assert
    assert.deepEqual(calls.at(-1), ['xdg-settings', 'set', 'default-web-browser', BROWSER]);
    assert.deepEqual(warnings, []);
});

test('Default browser is left alone when Firefox already holds it', t => {
    // Arrange
    const desktop = installedFirefox(t);
    const { calls, run } = recorder({ get: { status: 0, stdout: `${BROWSER}\n` } });

    // Act
    setDefaultBrowser({ desktop, run, log() {}, warn() {} });

    // Assert
    assert.deepEqual(calls, [['xdg-settings', 'get', 'default-web-browser']]);
});

test('Default browser is not touched while Firefox is not installed, and a failed change only warns', t => {
    // Arrange
    const desktop = installedFirefox(t);
    const { calls, run } = recorder({ get: { status: 1 }, set: { status: 3, stderr: 'xdg-settings: boom\n' } });
    const warnings = [];

    // Act
    setDefaultBrowser({ desktop: path.join(path.dirname(desktop), 'missing.desktop'), run, log() {}, warn() {} });

    // Assert
    assert.deepEqual(calls, []);

    // Act
    setDefaultBrowser({ desktop, run, log() {}, warn: message => warnings.push(message) });

    // Assert
    assert.deepEqual(warnings, ['Could not make Firefox the default browser: xdg-settings: boom']);
});

test('Firefox-only setup calls the JavaScript setup workflow through mise', t => {
    // Arrange
    const f = fixture(t);
    const registry = path.join(f.home, '.mozilla/firefox');
    fs.mkdirSync(registry, { recursive: true });
    fs.writeFileSync(path.join(registry, 'profiles.ini'), '[InstallTEST]\nDefault=profile\n');

    const bin = path.join(f.home, 'bin');
    fs.mkdirSync(bin);
    fs.writeFileSync(path.join(bin, 'xdg-settings'), '#!/bin/sh\nexit 0\n', { mode: 0o755 });

    // Act
    const result = f.run(`
export PATH="$HOME/bin:$PATH"
mise() {
  [[ "$1" == -C && "$2" == "$ROOT_DIR" && "$3" == exec && "$4" == node@lts && "$5" == -- && "$6" == node ]] || return 98
  shift 6
  "$INITD_NODE" "$@"
}
main --firefox-only
`);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    // Which zoom warning appears depends on whether this host has Firefox open.
    assert.match(result.stderr + result.stdout, /Firefox (is running|preferences are not initialized)/);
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

// A firewall-cmd that lists ports and services from " kind:value " words:
// FW_SAVED for --permanent, FW_STATE for the running firewall (firewalld keeps
// the two apart). sudo records each call and applies it to the matching state,
// refusing an add that an open range already covers, as firewalld's add_port
// does (ALREADY_ENABLED), and failing a call that mixes option kinds (say
// --add-service with --add-port), which firewall-cmd's --permanent zone path
// cannot do: it failed that way on the real machine and applied neither.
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

test('lid switch drop-in installs once, reloads logind without a restart, and is idempotent', { skip: noGnuInstall }, t => {
    // Arrange
    const shell = fixture(t);
    const dropins = path.join(shell.home, 'logind.conf.d');
    const calls = path.join(shell.home, 'calls');
    const script = `
export LOGIND_DROPIN_DIR=${JSON.stringify(dropins)}
sudo() {
    echo "$*" >> ${JSON.stringify(calls)}
    if [[ "$1" == install ]]; then "$@"; fi
}
configure_lid_switch
configure_lid_switch
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    assert.equal(
        fs.readFileSync(path.join(dropins, 'initd-lid-switch.conf'), 'utf8'),
        fs.readFileSync(path.join(root, 'linux/configs/logind/initd-lid-switch.conf'), 'utf8'),
    );
    assert.match(fs.readFileSync(path.join(dropins, 'initd-lid-switch.conf'), 'utf8'), /^HandleLidSwitchExternalPower=ignore$/m);
    const sudoCalls = fs.readFileSync(calls, 'utf8').trim().split('\n');
    assert.equal(sudoCalls.length, 2, 'the second run must not invoke sudo');
    assert.match(sudoCalls[1], /^systemctl kill -s HUP systemd-logind\.service$/);
    assert.ok(sudoCalls.every(call => !/restart/.test(call)));
});

test('wakeup udev rule installs once, applies to the USB root hubs now, and is idempotent', { skip: noGnuInstall }, t => {
    // Arrange
    const shell = fixture(t);
    const rules = path.join(shell.home, 'rules.d');
    const calls = path.join(shell.home, 'calls');
    const script = `
export UDEV_RULES_DIR=${JSON.stringify(rules)}
sudo() {
    echo "$*" >> ${JSON.stringify(calls)}
    if [[ "$1" == install ]]; then "$@"; fi
}
configure_wakeup_sources
configure_wakeup_sources
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    const installed = fs.readFileSync(path.join(rules, '90-initd-wakeup.rules'), 'utf8');
    assert.equal(installed, fs.readFileSync(path.join(root, 'linux/configs/udev/90-initd-wakeup.rules'), 'utf8'));
    assert.match(installed, /SUBSYSTEM=="usb".*ATTR\{bDeviceClass\}=="09".*ATTR\{power\/wakeup\}="enabled"/);
    assert.doesNotMatch(installed, /^ACTION.*SUBSYSTEM=="pci"/m, 'the Bluetooth controller never woke the machine');
    const sudoCalls = fs.readFileSync(calls, 'utf8').trim().split('\n');
    assert.equal(sudoCalls.length, 3, 'the second run must not invoke sudo');
    assert.equal(sudoCalls[1], 'udevadm control --reload');
    assert.match(sudoCalls[2], /^udevadm trigger --action=add --subsystem-match=usb /);
});

test('Wi-Fi power save switch installs both files once, applies now, and is idempotent', { skip: noGnuInstall }, t => {
    // Arrange
    const shell = fixture(t);
    const dispatcher = path.join(shell.home, 'dispatcher.d');
    const rules = path.join(shell.home, 'rules.d');
    const calls = path.join(shell.home, 'calls');
    const script = `
export NM_DISPATCHER_DIR=${JSON.stringify(dispatcher)} UDEV_RULES_DIR=${JSON.stringify(rules)}
sudo() {
    echo "$*" >> ${JSON.stringify(calls)}
    if [[ "$1" == install ]]; then "$@"; fi
}
configure_wifi_powersave
configure_wifi_powersave
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    const installedScript = path.join(dispatcher, '90-initd-wifi-powersave');
    assert.equal(fs.readFileSync(installedScript, 'utf8'),
        fs.readFileSync(path.join(root, 'linux/configs/networkmanager/90-initd-wifi-powersave'), 'utf8'));
    assert.equal(fs.statSync(installedScript).mode & 0o777, 0o755, 'NetworkManager runs only root-owned, non-writable scripts');
    const rule = fs.readFileSync(path.join(rules, '90-initd-wifi-powersave.rules'), 'utf8');
    assert.match(rule, /SUBSYSTEM=="power_supply", ATTR\{type\}=="Mains", RUN\+="\/etc\/NetworkManager\/dispatcher\.d\/90-initd-wifi-powersave apply"/);
    const sudoCalls = fs.readFileSync(calls, 'utf8').trim().split('\n');
    assert.equal(sudoCalls.length, 4, 'the second run must not invoke sudo');
    assert.equal(sudoCalls[2], 'udevadm control --reload');
    assert.equal(sudoCalls[3], `${installedScript} apply`);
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

test('initramfs Bluetooth drop-in installs once, rebuilds every kernel, and is idempotent', { skip: noGnuInstall }, t => {
    // Arrange
    const shell = fixture(t);
    const dropins = path.join(shell.home, 'dracut.conf.d');
    const calls = path.join(shell.home, 'calls');
    const script = `
export DRACUT_DROPIN_DIR=${JSON.stringify(dropins)}
sudo() {
    echo "$*" >> ${JSON.stringify(calls)}
    if [[ "$1" == install ]]; then "$@"; fi
}
configure_initramfs_bluetooth
configure_initramfs_bluetooth
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    const installed = fs.readFileSync(path.join(dropins, 'initd-bluetooth.conf'), 'utf8');
    assert.equal(installed, fs.readFileSync(path.join(root, 'linux/configs/dracut/initd-bluetooth.conf'), 'utf8'));
    assert.match(installed, /^add_dracutmodules\+=" bluetooth "$/m);
    assert.match(installed, /^add_drivers\+=" btintel_pcie "$/m);
    const sudoCalls = fs.readFileSync(calls, 'utf8').trim().split('\n');
    assert.equal(sudoCalls.length, 2, 'the second run must not invoke sudo');
    assert.equal(sudoCalls[1], 'dracut -f --regenerate-all');
});

test('Docker bootstrap enables socket activation without stopping running containers', t => {
    // Arrange
    const shell = fixture(t);
    // systemctl is mocked as a machine where Docker was just installed: without
    // it the real systemd answers, and on a host that already runs Docker
    // socket-activated ensure_docker correctly takes its no-sudo shortcut.
    const script = `
rpm() { [[ "$2" == docker-ce ]]; }
id() { echo docker; }
systemctl() {
    case "$1" in
        is-enabled) [[ "$2" == docker.service ]] && echo enabled || echo disabled ;;
        is-active) return 3 ;;
    esac
}
sudo() {
    printf '%s\\n' "$*" >> "$HOME/docker-calls"
    if [[ "$*" == *'--now docker.service'* ]]; then touch "$HOME/stopped"; fi
}
queue_docker
install_queued_packages
ensure_docker
`;

    // Act
    const result = shell.run(script, 'bootstrap.sh');

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    assert.match(result.stdout, /Docker Engine already installed/);
    assert.deepEqual(fs.readFileSync(path.join(shell.home, 'docker-calls'), 'utf8').trim().split('\n'), [
        'systemctl disable docker.service',
        'systemctl enable --now docker.socket',
    ]);
    assert.equal(fs.existsSync(path.join(shell.home, 'stopped')), false);
});

test('a Docker already socket-activated is left alone without sudo', t => {
    // Arrange
    const shell = fixture(t);
    const script = `
id() { echo docker; }
systemctl() {
    case "$1" in
        is-enabled) [[ "$2" == docker.socket ]] && echo enabled || echo disabled ;;
        is-active) return 0 ;;
    esac
}
sudo() { echo 'unexpected sudo' >&2; return 99; }
ensure_docker
`;

    // Act
    const result = shell.run(script, 'bootstrap.sh');

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    assert.doesNotMatch(result.stderr, /unexpected sudo/);
    assert.match(result.stdout, /docker\.socket already enabled/);
});

// rpm -q mock for the batched missing_rpms call: `installed` decides each name,
// absent names are reported the way rpm does, on stdout.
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
            intel-media-driver|ffmpeg-free|libavcodec-freeworld|libva-utils) ${installed} ;;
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
install_queued_packages
`, 'bootstrap.sh');

        // Assert
        assert.equal(result.status, 0, result.stderr || result.stdout);
        const calls = fs.readFileSync(path.join(f.home, 'codec-calls'), 'utf8').trim().split('\n').filter(Boolean);
        if (installed) {
            assert.deepEqual(calls, []);
            assert.match(result.stdout, /Video codecs already installed/);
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
        const driver = state === 'fresh' ? 'intel-media-driver ' : '';
        assert.deepEqual(calls.filter(call => call.startsWith('dnf install -y --setopt')),
            [`dnf install -y --setopt=install_weak_deps=False ${driver}ffmpeg-free libavcodec-freeworld libva-utils`]);
        assert.ok(calls.every(call => !call.includes('--allowerasing')));
    });
}

test('a fresh Fedora machine installs every queued package in one dnf transaction', t => {
    // Arrange
    const f = fixture(t);

    // Act
    const result = f.run(`
${rpmMock('false')}
dnf() { return 0; }
has_intel_gpu() { false; }
command() { [[ "$1" == -v ]] && return 1; builtin command "$@"; }
require_command() { :; }
sudo() { printf '%s\\n' "$*" >> "$HOME/dnf-calls"; [[ "$1 $2" == "tee "* ]] && cat >/dev/null; return 0; }
queue_listed_packages
ensure_video_codecs
ensure_gh
ensure_1password
ensure_brave
queue_docker
install_queued_packages
install_queued_packages
`, 'bootstrap.sh');

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    const calls = fs.readFileSync(path.join(f.home, 'dnf-calls'), 'utf8').trim().split('\n');
    const installs = calls.filter(call => call.startsWith('dnf install -y --setopt'));
    assert.equal(installs.length, 1, calls.join('\n'));
    for (const pkg of ['hyprland', 'kitty', 'playerctl', 'fish', '@c-development', 'ffmpeg-free', 'gh', '1password',
        'brave-browser', 'docker-ce', 'docker-compose-plugin']) {
        assert.ok(installs[0].split(' ').includes(pkg), `${pkg} missing from: ${installs[0]}`);
    }
    assert.ok(calls.every(call => !/^dnf (group )?install -y (gh|1password|brave-browser|docker-ce|c-development)\b/.test(call)));
    assert.match(result.stdout, /No dnf packages to install/, 'the queue is emptied after installing');
});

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
        'systemctl disable --now NetworkManager-wait-online.service stratisd.service raid-check.timer atd.service',
        'systemctl mask --now switcheroo-control.service mdmonitor.service',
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

test('ensure_1password writes an unquoted gpgkey URL without requiring curl', t => {
    // Arrange
    const shell = fixture(t);
    const repoFile = path.join(shell.home, '1password.repo');
    const script = `
command() { [[ "$1" == -v && "$2" == 1password ]] && return 1; builtin command "$@"; }
sudo() {
    if [[ "$1" == tee ]]; then cat > ${JSON.stringify(repoFile)}; return 0; fi
    return 0
}
ensure_1password
printf 'queued=%s\\n' "\${DNF_QUEUE[*]}"
`;

    // Act
    const result = shell.run(script, 'bootstrap.sh');

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    assert.match(result.stdout, /queued=1password/);
    const written = fs.readFileSync(repoFile, 'utf8');
    assert.match(written, /^gpgkey=https:\/\/downloads\.1password\.com\/linux\/keys\/1password\.asc$/m);
    // Without these dnf installs unsigned packages from the repo.
    assert.match(written, /^gpgcheck=1$/m);
    assert.match(written, /^repo_gpgcheck=1$/m);
});

test('ZRAM config installs once, reloads systemd, and is idempotent', { skip: noGnuInstall }, t => {
    // Arrange
    const shell = fixture(t);
    const target = path.join(shell.home, 'systemd/zram-generator.conf');
    const calls = path.join(shell.home, 'calls');
    const script = `
export ZRAM_CONF_TARGET=${JSON.stringify(target)}
sudo() {
    echo "$*" >> ${JSON.stringify(calls)}
    if [[ "$1" == install ]]; then "$@"; fi
}
configure_zram
configure_zram
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    const installed = fs.readFileSync(target, 'utf8');
    assert.equal(installed, fs.readFileSync(path.join(root, 'linux/configs/zram/zram-generator.conf'), 'utf8'));
    assert.match(installed, /^zram-size = ram$/m);
    assert.match(installed, /^compression-algorithm = zstd$/m);
    const sudoCalls = fs.readFileSync(calls, 'utf8').trim().split('\n');
    assert.equal(sudoCalls.length, 2, 'the second run must not invoke sudo');
    assert.equal(sudoCalls[1], 'systemctl daemon-reload');
});

test('sysctl and BBR module drop-ins install once, load modules, apply live, and are idempotent', { skip: noGnuInstall }, t => {
    // Arrange
    const shell = fixture(t);
    const sysctlDir = path.join(shell.home, 'sysctl.d');
    const modulesDir = path.join(shell.home, 'modules-load.d');
    const calls = path.join(shell.home, 'calls');
    const script = `
export SYSCTL_DROPIN_DIR=${JSON.stringify(sysctlDir)} MODULES_LOAD_DIR=${JSON.stringify(modulesDir)}
sudo() {
    echo "$*" >> ${JSON.stringify(calls)}
    if [[ "$1" == install ]]; then "$@"; fi
}
configure_sysctl
configure_sysctl
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    const installedSysctl = fs.readFileSync(path.join(sysctlDir, '90-initd.conf'), 'utf8');
    const installedModules = fs.readFileSync(path.join(modulesDir, '90-initd-bbr.conf'), 'utf8');
    assert.equal(installedSysctl, fs.readFileSync(path.join(root, 'linux/configs/sysctl/90-initd.conf'), 'utf8'));
    assert.equal(installedModules, fs.readFileSync(path.join(root, 'linux/configs/modules-load/90-initd-bbr.conf'), 'utf8'));
    assert.match(installedSysctl, /^vm\.dirty_bytes = 268435456$/m);
    assert.match(installedSysctl, /^fs\.inotify\.max_user_instances = 1024$/m);
    assert.match(installedSysctl, /^net\.ipv4\.tcp_congestion_control = bbr$/m);
    const sudoCalls = fs.readFileSync(calls, 'utf8').trim().split('\n');
    assert.equal(sudoCalls.length, 5, 'the second run must not invoke sudo');
    assert.equal(sudoCalls[2], 'modprobe sch_fq');
    assert.equal(sudoCalls[3], 'modprobe tcp_bbr');
    assert.equal(sudoCalls[4], `/usr/lib/systemd/systemd-sysctl ${path.join(sysctlDir, '90-initd.conf')}`);
});

test('journald drop-in installs once, restarts journald, vacuums, and is idempotent', { skip: noGnuInstall }, t => {
    // Arrange
    const shell = fixture(t);
    const dropins = path.join(shell.home, 'journald.conf.d');
    const calls = path.join(shell.home, 'calls');
    const script = `
export JOURNALD_DROPIN_DIR=${JSON.stringify(dropins)}
sudo() {
    echo "$*" >> ${JSON.stringify(calls)}
    if [[ "$1" == install ]]; then "$@"; fi
}
configure_journald
configure_journald
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    const installed = fs.readFileSync(path.join(dropins, '90-initd.conf'), 'utf8');
    assert.equal(installed, fs.readFileSync(path.join(root, 'linux/configs/journald/90-initd.conf'), 'utf8'));
    assert.match(installed, /^SystemMaxUse=250M$/m);
    assert.match(installed, /^MaxRetentionSec=2week$/m);
    const sudoCalls = fs.readFileSync(calls, 'utf8').trim().split('\n');
    assert.equal(sudoCalls.length, 3, 'the second run must not invoke sudo');
    assert.equal(sudoCalls[1], 'systemctl restart systemd-journald.service');
    assert.equal(sudoCalls[2], 'journalctl --vacuum-size=250M --vacuum-time=2weeks');
});

test('DNF5 drop-in installs once and is idempotent', { skip: noGnuInstall }, t => {
    // Arrange
    const shell = fixture(t);
    const dropins = path.join(shell.home, 'libdnf5.conf.d');
    const calls = path.join(shell.home, 'calls');
    const script = `
export DNF_DROPIN_DIR=${JSON.stringify(dropins)}
sudo() {
    echo "$*" >> ${JSON.stringify(calls)}
    if [[ "$1" == install ]]; then "$@"; fi
}
configure_dnf
configure_dnf
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    const installed = fs.readFileSync(path.join(dropins, '90-initd.conf'), 'utf8');
    assert.equal(installed, fs.readFileSync(path.join(root, 'linux/configs/dnf/90-initd.conf'), 'utf8'));
    assert.match(installed, /^max_parallel_downloads=10$/m);
    const sudoCalls = fs.readFileSync(calls, 'utf8').trim().split('\n');
    assert.equal(sudoCalls.length, 1, 'the second run must not invoke sudo');
});

test('fisher is not left waiting on a scripted bootstrap stdin that never closes', t => {
    // Arrange
    // fisher reads plugin names from any non-tty stdin until EOF. The stub fish
    // reads stdin the same way, and the fifo keeps a writer open, so without
    // the redirect this run would block until the spawn timeout. The stub sudo
    // drains what is piped to tee: exiting first would kill printf with SIGPIPE
    // now and then, which pipefail turns into a failed bootstrap.
    const f = fixture(t);

    // Act
    const result = f.run(`
fish() { cat > /dev/null; printf 'fisher-synced\\n'; }
getent() { printf '%s:x:1000:1000::/home/u:fish\\n' "$2"; }
sudo() { [[ "$1" != tee ]] || cat > /dev/null; }
gh() { return 1; }
mkfifo "$HOME/stdin"
exec 3<> "$HOME/stdin" 0< "$HOME/stdin"
ensure_fish
`, 'bootstrap.sh');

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

test('linux setup_git_profile ignores a malformed ~/.gitconfig', t => {
    // Arrange
    const f = fixture(t);
    const shared = path.join(f.home, 'repo/shared');
    fs.mkdirSync(path.join(shared, 'configs/git'), { recursive: true });
    fs.writeFileSync(path.join(shared, 'configs/git/local.gitconfig'), '[user]\n\temail = me@work.example\n');
    fs.writeFileSync(path.join(f.home, '.gitconfig'), '[broken\n');

    // Act
    const result = f.run(`SHARED_DIR=${JSON.stringify(shared)}\nsetup_git_profile`, 'bootstrap.sh');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /already configured \(email: me@work\.example\)/);
});

test('linux/bootstrap.sh --update converges links, mise tools, hooks, and launchers, and --from-bootstrap skips duplicates', t => {
    // Arrange
    const f = fixture(t);
    const localBin = path.join(f.home, '.local/bin');
    const stubBin = path.join(f.home, 'bin');
    const calls = path.join(f.home, 'calls.log');
    fs.mkdirSync(localBin, { recursive: true });
    fs.mkdirSync(stubBin, { recursive: true });
    const stub = (dir, name, body = '') => fs.writeFileSync(
        path.join(dir, name),
        `#!/bin/bash\nprintf '%s\\n' "${name} $*" >> ${JSON.stringify(calls)}\n${body}\n`,
        { mode: 0o755 },
    );
    stub(stubBin, 'sudo', '"$@"');
    stub(stubBin, 'dnf');
    stub(stubBin, 'curl', 'exit 22');
    stub(stubBin, 'git');
    // Pre-populate wallpapers clone so sync_wallpapers exercises the pull path.
    fs.mkdirSync(path.join(f.home, '.local/share/wallpapers/.git'), { recursive: true });
    // Fail self-update to verify it warns rather than aborting the rest of update.
    stub(localBin, 'mise', '[[ "$3" == self-update ]] && exit 1; exit 0');
    const fakeRoot = path.join(f.home, 'repo');
    fs.mkdirSync(path.join(fakeRoot, 'linux'), { recursive: true });
    fs.mkdirSync(path.join(fakeRoot, 'shared/lib'), { recursive: true });
    fs.copyFileSync(path.join(root, 'linux/bootstrap.sh'), path.join(fakeRoot, 'linux/bootstrap.sh'));
    fs.copyFileSync(path.join(root, 'shared/lib/bootstrap.sh'), path.join(fakeRoot, 'shared/lib/bootstrap.sh'));

    // Act: PATH deliberately omits ~/.local/bin (as non-fish shells / SSH do).
    const result = spawnSync('bash', [path.join(fakeRoot, 'linux/bootstrap.sh'), '--update'], {
        env: { PATH: `${stubBin}:/usr/bin:/bin`, HOME: f.home, NO_COLOR: '1' },
        encoding: 'utf8',
    });

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stderr, /mise self-update failed/);
    const log = fs.readFileSync(calls, 'utf8').trim().split('\n');
    assert.ok(log.includes('dnf upgrade --refresh --setopt=install_weak_deps=False -y'), log.join('\n'));
    assert.ok(log.some(line => line.startsWith('curl ') && line.includes('packaging-checksums.txt')), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} exec node@lts -- node ${fakeRoot}/shared/lib/link.mjs linux`), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} self-update --yes`), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} trust ${fakeRoot}/shared/configs/mise/.config/mise/config.toml`), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} install --yes`), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} upgrade --yes`), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} exec node@lts -- node ${fakeRoot}/shared/lib/dotnet-prune.mjs`), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} exec node@lts -- node ${fakeRoot}/shared/lib/agent-statuslines.mjs`), log.join('\n'));
    assert.ok(log.includes(`git -C ${f.home}/.local/share/wallpapers pull --ff-only --quiet`), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} exec node@lts -- node ${fakeRoot}/linux/setup-apps.mjs update`), log.join('\n'));

    // Act: --from-bootstrap skips hyprmoncfg, link.mjs, mise trust/install, hooks, wallpapers, and setup-apps.
    fs.rmSync(calls, { force: true });
    const fb = spawnSync('bash', [path.join(fakeRoot, 'linux/bootstrap.sh'), '--update', '--from-bootstrap'], {
        env: { PATH: `${stubBin}:/usr/bin:/bin`, HOME: f.home, NO_COLOR: '1' },
        encoding: 'utf8',
    });

    // Assert
    assert.equal(fb.status, 0, fb.stderr);
    const fbLog = fs.readFileSync(calls, 'utf8').trim().split('\n');
    assert.equal(fbLog.some(line => /^(curl|git) /.test(line)), false, fbLog.join('\n'));
    assert.equal(fbLog.some(line => line.includes('link.mjs') || line.includes(' trust ') || line.includes(' install --yes') || line.includes('agent-statuslines.mjs') || line.includes('setup-apps.mjs')), false, fbLog.join('\n'));
    assert.ok(fbLog.includes(`mise -C ${fakeRoot} upgrade --yes`), fbLog.join('\n'));
    assert.ok(fbLog.includes(`mise -C ${fakeRoot} exec node@lts -- node ${fakeRoot}/shared/lib/dotnet-prune.mjs`), fbLog.join('\n'));
});

test('a failed /etc install stops setup instead of reporting the drop-in as already configured', t => {
    // Arrange
    const shell = fixture(t);
    const script = `
export ZRAM_CONF_TARGET=${JSON.stringify(path.join(shell.home, 'zram-generator.conf'))}
sudo() { return 1; }
configure_zram
echo reached-the-next-step
`;

    // Act
    const result = shell.run(script);

    // Assert
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /Could not install .*zram-generator\.conf/);
    assert.doesNotMatch(result.stdout, /already configured|reached-the-next-step/);
});

test('a missing packages.txt stops the Linux bootstrap', t => {
    // Arrange
    const shell = fixture(t);
    const script = `
PACKAGES_FILE="$HOME/absent.txt"
ensure_coprs() { :; }
queue_listed_packages
echo reached-the-next-step
`;

    // Act
    const result = shell.run(script, 'bootstrap.sh');

    // Assert
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /Missing .*absent\.txt/);
    // bash 3.2 would stop anyway, on the empty array; bash 5 (Linux) would carry on.
    assert.doesNotMatch(result.stderr, /unbound variable/);
    assert.doesNotMatch(result.stdout, /already installed|reached-the-next-step/);
});

test('a failed dnf upgrade at the end of bootstrap stops the update there and warns', t => {
    // Arrange
    const f = fixture(t);
    const bin = path.join(f.home, 'bin');
    const calls = path.join(f.home, 'calls.log');
    fs.mkdirSync(bin);
    const stub = (name, body) => fs.writeFileSync(path.join(bin, name),
        `#!/bin/bash\nprintf '%s\\n' "${name} $*" >> ${JSON.stringify(calls)}\n${body}\n`, { mode: 0o755 });
    stub('sudo', '"$@"');
    stub('dnf', 'exit 1');
    stub('mise', 'exit 0');

    // Act
    const result = spawnSync('bash', ['-c', 'source "$1"\nrun_update linux', 'run-update', path.join(root, 'linux/bootstrap.sh')], {
        env: { PATH: `${bin}:/usr/bin:/bin`, HOME: f.home, NO_COLOR: '1' }, encoding: 'utf8',
    });

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stderr, /Platform update failed; re-run update\.sh linux/);
    assert.doesNotMatch(result.stdout, /Machine update complete/);
    const log = fs.readFileSync(calls, 'utf8');
    assert.match(log, /^dnf upgrade /m);
    assert.doesNotMatch(log, /autoremove|^mise /m);
});

for (const [status, message] of [[0, /Firmware updated/], [2, /already up to date/], [1, /Firmware update failed \(exit 1\)/]]) {
    test(`fwupdmgr exiting ${status} is reported, never reboots mid-run, and lets the update carry on`, t => {
        // Arrange
        const shell = fixture(t);
        const script = `
fwupdmgr() { :; }
sudo() { echo "$*" >> "$HOME/calls"; [[ "$2" == refresh ]] || return ${status}; }
update_firmware
echo continued
`;

        // Act
        const result = shell.run(script, 'bootstrap.sh');

        // Assert
        assert.equal(result.status, 0, result.stderr);
        assert.match(result.stdout + result.stderr, message);
        assert.match(result.stdout, /continued/);
        assert.match(fs.readFileSync(path.join(shell.home, 'calls'), 'utf8'), /^fwupdmgr update .*--no-reboot-check/m);
    });
}
