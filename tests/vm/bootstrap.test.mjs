// The headless VM platform: which managed links it keeps, and the apt helpers
// of vm/bootstrap.sh, exercised by sourcing the production script and
// shadowing only the commands that would touch the machine. Nothing here needs
// Ubuntu, so it runs on any host.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { managedLinks, installManagedLinks } from '../../shared/lib/link.mjs';

const root = path.resolve(fileURLToPath(new URL('../..', import.meta.url)));
const testRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-vm-'));
after(() => fs.rmSync(testRoot, { recursive: true, force: true }));

function newHome(name) {
    return fs.mkdtempSync(path.join(testRoot, `${name}-`));
}

// Every stub records its invocation; behaviour arrives as INITD_STUB_<name>.
const stubScript = path.join(testRoot, 'stub.sh');
fs.writeFileSync(stubScript, [
    '#!/bin/bash',
    'name="${0##*/}"',
    `printf '%s\\n' "$name $*" >> "$INITD_STUB_LOG"`,
    'behavior="INITD_STUB_${name//-/_}"',
    'eval "${!behavior:-}"',
    '',
].join('\n'), { mode: 0o755 });

function fixture() {
    const home = newHome('bootstrap');
    const bin = path.join(home, 'bin');
    const callLog = path.join(home, 'calls.log');
    const behaviors = {};
    fs.mkdirSync(bin);
    return {
        stub(name, body = '') {
            fs.symlinkSync(stubScript, path.join(bin, name));
            behaviors[`INITD_STUB_${name.replaceAll('-', '_')}`] = body;
        },
        calls() {
            return fs.existsSync(callLog) ? fs.readFileSync(callLog, 'utf8').trim().split('\n') : [];
        },
        run(code, env = {}) {
            return spawnSync('bash', ['-c', 'source "$1"\n' + code, 'fixture', path.join(root, 'vm/bootstrap.sh')], {
                env: {
                    ...process.env, HOME: home, BACKUP_ROOT: path.join(home, 'backup'), NO_COLOR: '1',
                    PATH: `${bin}:${process.env.PATH}`, INITD_STUB_LOG: callLog, ...behaviors, ...env,
                },
                encoding: 'utf8',
            });
        },
    };
}

function vmPackages() {
    return fs.readFileSync(path.join(root, 'vm/packages.txt'), 'utf8').split('\n')
        .map(line => line.replace(/#.*/, '').trim()).filter(Boolean);
}

test('vm links keep the shell and editor configs and drop the desktop ones even on a personal profile', () => {
    // Arrange: scratch manifest copy with explicit personal email so this test
    // catches desktop/personal leaks regardless of the checkout's local.gitconfig.
    const copy = newHome('vm-profile-root');
    for (const file of ['shared/links.json', 'vm/links.json']) {
        fs.mkdirSync(path.join(copy, path.dirname(file)), { recursive: true });
        fs.copyFileSync(path.join(root, file), path.join(copy, file));
    }
    const localConfig = path.join(copy, 'shared/configs/git/local.gitconfig');
    fs.mkdirSync(path.dirname(localConfig), { recursive: true });
    fs.writeFileSync(localConfig, '[user]\n\temail = vishnukg@gmail.com\n');
    const home = newHome('links');

    // Act
    const homes = managedLinks(copy, 'vm', home).map(entry => path.relative(home, entry.home));

    // Assert
    for (const kept of ['.gitconfig', '.config/fish', '.config/mise', '.config/nvim', '.config/starship.toml', '.config/tmux']) {
        assert.ok(homes.includes(kept), `missing ${kept}`);
    }
    for (const dropped of ['.config/kitty', '.config/ghostty', '.config/ghostty-dev-box.conf', '.colima/_templates/default.yaml', '.ssh/config']) {
        assert.equal(homes.includes(dropped), false, `desktop link leaked: ${dropped}`);
    }
});

test('vm links point only into shared configs', () => {
    // Arrange
    const shared = path.join(root, 'shared') + path.sep;

    // Act
    const entries = managedLinks(root, 'vm', newHome('scope'));

    // Assert
    for (const entry of entries) assert.ok(entry.source.startsWith(shared), `out-of-scope link: ${entry.source}`);
});

test('link.mjs vm creates exactly the vm links and retires desktop links', () => {
    // Arrange
    const home = newHome('install');
    const desktopLink = path.join(home, '.config/kitty');
    fs.mkdirSync(path.dirname(desktopLink), { recursive: true });
    fs.symlinkSync(path.join(root, 'shared/configs/kitty/.config/kitty'), desktopLink);

    // Act
    const result = spawnSync(process.execPath, [path.join(root, 'shared/lib/link.mjs'), 'vm'], {
        env: { ...process.env, HOME: home, BACKUP_ROOT: path.join(home, 'backup') }, encoding: 'utf8',
    });

    // Assert
    assert.equal(result.status, 0, result.stderr);
    for (const entry of managedLinks(root, 'vm', home)) assert.equal(fs.readlinkSync(entry.home), entry.source);
    assert.equal(fs.lstatSync(desktopLink, { throwIfNoEntry: false }), undefined);
});

test('install_packages installs only the missing packages, after one apt update', () => {
    // Arrange
    const packages = vmPackages();
    const installed = packages.filter(pkg => pkg !== 'tmux' && pkg !== 'ncurses-term');
    const env = fixture();
    env.stub('dpkg-query', `for p in ${installed.join(' ')}; do [[ "\${@: -1}" == "$p" ]] && printf 'install ok installed' && exit 0; done; exit 1`);
    env.stub('sudo', '"$@"');
    env.stub('apt-get');

    // Act
    const result = env.run('install_packages; apt_install extra');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    const apt = env.calls().filter(call => call.startsWith('apt-get '));
    assert.deepEqual(apt, [
        'apt-get -o DPkg::Lock::Timeout=300 update -q',
        'apt-get -o DPkg::Lock::Timeout=300 install -y -q --no-install-recommends tmux ncurses-term',
        'apt-get -o DPkg::Lock::Timeout=300 install -y -q --no-install-recommends extra',
    ]);
});

test('a missing packages.txt stops the VM bootstrap', () => {
    // Arrange
    const env = fixture();
    env.stub('sudo');

    // Act
    const result = env.run('PACKAGES_FILE="$HOME/absent.txt"; install_packages; echo reached-the-next-step');

    // Assert
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /Missing .*absent\.txt/);
    // bash 3.2 would stop anyway, on the empty array; bash 5 (Linux) would carry on.
    assert.doesNotMatch(result.stderr, /unbound variable/);
    assert.doesNotMatch(result.stdout, /reached-the-next-step/);
    assert.deepEqual(env.calls(), []);
});

test('install_packages makes no apt calls when everything is installed', () => {
    // Arrange
    const env = fixture();
    env.stub('dpkg-query', `printf 'install ok installed'`);
    env.stub('sudo', '"$@"');
    env.stub('apt-get');

    // Act
    const result = env.run('install_packages');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, new RegExp(`All ${vmPackages().length} apt packages already installed`));
    assert.equal(env.calls().some(call => call.startsWith('apt-get')), false);
});

function trustStoreFixture(certs) {
    const env = fixture();
    env.stub('sudo', '"$@"');
    env.stub('apt-get');
    const dir = path.join(newHome('certs'), 'certs');
    fs.mkdirSync(dir);
    for (const name of certs) fs.writeFileSync(path.join(dir, `${name}.pem`), '');
    return { env, dir };
}

test('ensure_trust_store upgrades an already-installed ca-certificates', () => {
    // Arrange
    const { env, dir } = trustStoreFixture(['emSign_ECC_Root_CA_-_C3']);

    // Act
    const result = env.run(`CERTS_DIR='${dir}'; ensure_trust_store`);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(env.calls().filter(call => call.startsWith('apt-get ')), [
        'apt-get -o DPkg::Lock::Timeout=300 update -q',
        'apt-get -o DPkg::Lock::Timeout=300 install -y -q --only-upgrade ca-certificates',
    ]);
});

test('ensure_trust_store stops bootstrap while a compromised root is still trusted', () => {
    // Arrange
    const { env, dir } = trustStoreFixture(['emSign_ECC_Root_CA_-_G3']);

    // Act
    const result = env.run(`CERTS_DIR='${dir}'; ensure_trust_store; echo reached`);

    // Assert
    assert.notEqual(result.status, 0);
    assert.match(result.stdout + result.stderr, /still trusts compromised root\(s\): emSign_ECC_Root_CA_-_G3/);
    assert.doesNotMatch(result.stdout, /reached/);
});

test('ensure_trust_store also refuses the Sectigo cross-sign root', () => {
    // Arrange
    const { env, dir } = trustStoreFixture(['Comodo_AAA_Services_root', 'COMODO_RSA_Certification_Authority']);

    // Act
    const result = env.run(`CERTS_DIR='${dir}'; ensure_trust_store; echo reached`);

    // Assert
    assert.notEqual(result.status, 0);
    assert.match(result.stdout + result.stderr, /still trusts compromised root\(s\): Comodo_AAA_Services_root$/m);
    assert.doesNotMatch(result.stdout, /reached/);
});

test('ensure_fish_ppa keeps an installed fish 4 and replaces fish 3', () => {
    // Arrange
    const modern = fixture();
    modern.stub('fish', `echo 'fish, version 4.6.0'`);
    modern.stub('add-apt-repository');
    const legacy = fixture();
    legacy.stub('fish', `echo 'fish, version 3.7.0'`);
    legacy.stub('add-apt-repository');
    legacy.stub('sudo', '"$@"');
    legacy.stub('apt-get');

    // Act
    const kept = modern.run('ensure_fish_ppa');
    const replaced = legacy.run('ensure_fish_ppa');

    // Assert
    assert.equal(kept.status, 0, kept.stderr);
    assert.equal(modern.calls().some(call => call.startsWith('add-apt-repository')), false);
    assert.equal(replaced.status, 0, replaced.stderr);
    assert.ok(legacy.calls().includes('add-apt-repository -y -n ppa:fish-shell/release-4'));
    assert.ok(legacy.calls().includes('apt-get -o DPkg::Lock::Timeout=300 install -y -q --no-install-recommends fish'));
});

function githubFixture({ fingerprint = 'SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU', greeting = '' } = {}) {
    const env = fixture();
    env.stub('ssh-keygen', [
        'case "$1" in',
        '  -F) exit 1 ;;',
        `  -lf) echo "256 ${fingerprint} github.com (ED25519)" ;;`,
        '  -q) touch "${@: -1}" "${@: -1}.pub" ;;',
        'esac',
    ].join('\n'));
    env.stub('ssh-keyscan', `echo 'github.com ssh-ed25519 AAAAscanned'`);
    env.stub('ssh', `echo '${greeting}'; exit 1`);
    env.stub('gh');
    env.stub('git', `if [[ "$*" == *'get-url origin' ]]; then echo https://github.com/vishnukg/initd; fi`);
    return env;
}

test('ensure_github_ssh refuses a github.com host key with the wrong fingerprint', () => {
    // Arrange
    const env = githubFixture({ fingerprint: 'SHA256:attacker' });

    // Act
    const result = env.run('ensure_github_ssh');

    // Assert
    assert.notEqual(result.status, 0);
    assert.match(result.stderr + result.stdout, /does not match GitHub's published one/);
    assert.equal(env.calls().some(call => call.startsWith('ssh ')), false, 'must not connect to an unverified host');
    assert.equal(env.calls().some(call => call.startsWith('gh ')), false);
});

test('ensure_github_ssh trusts the verified key, keeps a working key, and moves origin to SSH', () => {
    // Arrange
    const env = githubFixture({ greeting: 'Hi vishnukg! You have successfully authenticated' });

    // Act
    const result = env.run('ensure_github_ssh; cat "$HOME/.ssh/known_hosts"');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /github\.com ssh-ed25519 AAAAscanned/);
    assert.ok(env.calls().some(call => /^ssh -T -i \S+\/\.ssh\/id_ed25519 -o IdentitiesOnly=yes -o BatchMode=yes git@github\.com$/.test(call)),
        `ssh -T must test the VM key with IdentitiesOnly=yes: ${env.calls().join(', ')}`);
    assert.equal(env.calls().some(call => call.startsWith('gh ssh-key add')), false);
    assert.ok(env.calls().includes('gh config set git_protocol ssh'));
    assert.ok(env.calls().some(call => /^git -C \S+ remote set-url origin git@github\.com:vishnukg\/initd\.git$/.test(call)));
});

test('ensure_github_ssh only warns about an unregistered key when nobody is at the keyboard', () => {
    // Arrange
    const env = githubFixture({ greeting: 'Permission denied (publickey).' });

    // Act
    const result = env.run('ensure_github_ssh');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout + result.stderr, /not on GitHub/);
    assert.equal(env.calls().some(call => call.startsWith('gh auth refresh') || call.startsWith('gh ssh-key')), false);
});

test('ensure_github_ssh drops admin:public_key even when gh ssh-key add fails', () => {
    // Arrange
    const env = fixture();
    env.stub('ssh-keygen', 'case "$1" in -F) exit 0 ;; -q) touch "${@: -1}" "${@: -1}.pub" ;; esac');
    env.stub('ssh', `echo 'Permission denied (publickey).'; exit 1`);
    env.stub('gh', [
        'case "$1 $2" in',
        '  "auth refresh") exit 0 ;;',
        '  "ssh-key add") exit 1 ;;',
        '  "auth status") echo "  - Token scopes: \x27admin:public_key\x27, \x27repo\x27"; exit 0 ;;',
        'esac',
    ].join('\n'));

    // Act
    const result = env.run('is_interactive() { return 0; }\nensure_github_ssh');

    // Assert
    assert.equal(result.status, 0, result.stderr || result.stdout);
    const calls = env.calls();
    assert.ok(calls.includes('gh auth refresh -h github.com -s admin:public_key'), calls.join('\n'));
    assert.ok(calls.some(call => call.startsWith('gh ssh-key add ')), calls.join('\n'));
    assert.ok(calls.includes('gh auth refresh -h github.com -r admin:public_key'),
        `must drop admin:public_key even after ssh-key add failure: ${calls.join('\n')}`);
});

function securityUpdatesFixture({ installed = true, unitState = 'masked', active = false } = {}) {
    const env = fixture();
    env.stub('sudo', '"$@"');
    env.stub('apt-get');
    env.stub('systemctl', [
        'case "$1" in',
        `  is-enabled) echo '${unitState}'; exit ${unitState === 'enabled' ? 0 : 1} ;;`,
        `  is-active) exit ${active ? 0 : 3} ;;`,
        'esac',
    ].join('\n'));
    env.stub('dpkg-query', installed ? `echo 'install ok installed'` : '');
    const conf = path.join(newHome('apt'), 'zz-initd-security-updates');
    return { env, conf };
}

test('ensure_security_updates turns the masked apt timers back on for security fixes only', () => {
    // Arrange
    const { env, conf } = securityUpdatesFixture();

    // Act
    const result = env.run(`SECURITY_UPDATES_CONF='${conf}'; ensure_security_updates`);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    const written = fs.readFileSync(conf, 'utf8');
    assert.match(written, /APT::Periodic::Enable "1";/);
    assert.match(written, /APT::Periodic::Unattended-Upgrade "1";/);
    assert.match(written, /#clear Unattended-Upgrade::Allowed-Origins;/);
    const origins = [...written.matchAll(/^\s+"([^"]+)";$/gm)].map(match => match[1]);
    assert.ok(origins.length > 0 && origins.every(origin => origin.endsWith('-security')), origins.join(', '));
    const units = 'apt-daily.timer apt-daily-upgrade.timer unattended-upgrades.service';
    assert.deepEqual(env.calls().filter(call => call.startsWith('systemctl unmask') || call.startsWith('systemctl enable')), [
        `systemctl unmask ${units}`,
        `systemctl enable --now ${units}`,
    ]);
    assert.equal(env.calls().some(call => call.startsWith('apt-get')), false);

    // Act: a second run when the file matches and units are enabled + active needs no sudo.
    const clean = securityUpdatesFixture({ installed: true, unitState: 'enabled', active: true });
    fs.copyFileSync(conf, clean.conf);
    const second = clean.env.run(`SECURITY_UPDATES_CONF='${clean.conf}'; ensure_security_updates`);

    // Assert
    assert.equal(second.status, 0, second.stderr);
    assert.match(second.stdout, /already enabled/);
    assert.equal(clean.env.calls().some(call => call.startsWith('sudo ')), false,
        `idempotent re-run must not invoke sudo: ${clean.env.calls().join(', ')}`);
});

test('ensure_security_updates installs unattended-upgrades when the image lacks it', () => {
    // Arrange
    const { env, conf } = securityUpdatesFixture({ installed: false });

    // Act
    const result = env.run(`SECURITY_UPDATES_CONF='${conf}'; ensure_security_updates`);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.ok(env.calls().some(call => /^apt-get .* install .*unattended-upgrades$/.test(call)));
});

test('drop_key_scope leaves a token without admin:public_key alone', () => {
    // Arrange
    const env = fixture();
    env.stub('gh', `[ "$1 $2" = 'auth status' ] && echo "  - Token scopes: 'gist', 'read:org', 'repo'"`);

    // Act
    const result = env.run('drop_key_scope </dev/null');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.equal(env.calls().some(call => call.startsWith('gh auth refresh')), false);
});

test('drop_key_scope only warns about a leftover admin:public_key when nobody is at the keyboard', () => {
    // Arrange
    const env = fixture();
    env.stub('gh', `[ "$1 $2" = 'auth status' ] && echo "  - Token scopes: 'admin:public_key', 'repo'"`);

    // Act
    const result = env.run('drop_key_scope </dev/null');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout + result.stderr, /gh auth refresh -h github\.com -r admin:public_key/);
    assert.equal(env.calls().some(call => call.startsWith('gh auth refresh')), false);
});

test('the security-updates apt file loads after the image file that switches the timers off', () => {
    // Arrange
    const env = fixture();

    // Act
    const result = env.run('basename "$SECURITY_UPDATES_CONF"');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    const name = result.stdout.trim();
    // apt's own order: byte-wise, so digits (99-...) sort BEFORE letters.
    assert.ok(Buffer.compare(Buffer.from(name), Buffer.from('docker-disable-periodic-update')) > 0, name);
});

test('vm setup_git_profile ignores a malformed ~/.gitconfig', () => {
    // Arrange
    const env = fixture();
    const shared = path.join(newHome('vm-git-profile'), 'shared');
    fs.mkdirSync(path.join(shared, 'configs/git'), { recursive: true });
    fs.writeFileSync(path.join(shared, 'configs/git/local.gitconfig'), '[user]\n\temail = me@work.example\n');

    // Act
    const result = env.run(`
printf '[broken\\n' > "$HOME/.gitconfig"
SHARED_DIR=${JSON.stringify(shared)}
setup_git_profile
`);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /already configured \(email: me@work\.example\)/);
});

test('vm/bootstrap.sh --update converges links, mise tools, and hooks, and --from-bootstrap skips duplicates', () => {
    // Arrange
    const home = newHome('vm-update');
    const localBin = path.join(home, '.local/bin');
    const stubBin = path.join(home, 'bin');
    const calls = path.join(home, 'calls.log');
    fs.mkdirSync(localBin, { recursive: true });
    fs.mkdirSync(stubBin, { recursive: true });
    const stub = (dir, name, body = '') => fs.writeFileSync(
        path.join(dir, name),
        `#!/bin/bash\nprintf '%s\\n' "${name} $*" >> ${JSON.stringify(calls)}\n${body}\n`,
        { mode: 0o755 },
    );
    stub(stubBin, 'sudo', '"$@"');
    stub(stubBin, 'apt-get');
    stub(stubBin, 'curl');
    stub(stubBin, 'gh', 'exit 1');
    // Fail self-update to verify it warns rather than aborting the rest of update.
    stub(localBin, 'mise', '[[ "$3" == self-update ]] && exit 1; exit 0');
    const fakeRoot = path.join(home, 'repo');
    fs.mkdirSync(path.join(fakeRoot, 'vm'), { recursive: true });
    fs.mkdirSync(path.join(fakeRoot, 'shared/lib'), { recursive: true });
    fs.copyFileSync(path.join(root, 'vm/bootstrap.sh'), path.join(fakeRoot, 'vm/bootstrap.sh'));
    fs.copyFileSync(path.join(root, 'shared/lib/bootstrap.sh'), path.join(fakeRoot, 'shared/lib/bootstrap.sh'));

    // Act: PATH deliberately omits ~/.local/bin (as non-interactive SSH does).
    const result = spawnSync('bash', [path.join(fakeRoot, 'vm/bootstrap.sh'), '--update'], {
        env: { PATH: `${stubBin}:/usr/bin:/bin`, HOME: home, NO_COLOR: '1' },
        encoding: 'utf8',
    });

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stderr, /mise self-update failed/);
    const log = fs.readFileSync(calls, 'utf8').trim().split('\n');
    assert.ok(log.some(line => line.startsWith('gh api repos/tmux/tmux-builds/releases/latest')), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} exec node@lts -- node ${fakeRoot}/shared/lib/link.mjs vm`), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} self-update --yes`), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} trust ${fakeRoot}/shared/configs/mise/.config/mise/config.toml`), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} install --yes`), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} upgrade --yes`), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} exec node@lts -- node ${fakeRoot}/shared/lib/dotnet-prune.mjs`), log.join('\n'));
    assert.ok(log.includes(`mise -C ${fakeRoot} exec node@lts -- node ${fakeRoot}/shared/lib/agent-statuslines.mjs`), log.join('\n'));

    // Act: --from-bootstrap skips tmux install, link.mjs, mise trust/install, and hooks.
    fs.rmSync(calls, { force: true });
    const fb = spawnSync('bash', [path.join(fakeRoot, 'vm/bootstrap.sh'), '--update', '--from-bootstrap'], {
        env: { PATH: `${stubBin}:/usr/bin:/bin`, HOME: home, NO_COLOR: '1' },
        encoding: 'utf8',
    });

    // Assert
    assert.equal(fb.status, 0, fb.stderr);
    const fbLog = fs.readFileSync(calls, 'utf8').trim().split('\n');
    assert.equal(fbLog.some(line => line.startsWith('gh ') || line.includes('link.mjs')), false, fbLog.join('\n'));
    assert.equal(fbLog.some(line => line.includes(' trust ') || line.includes(' install --yes') || line.includes('agent-statuslines.mjs')), false, fbLog.join('\n'));
    assert.ok(fbLog.includes(`mise -C ${fakeRoot} upgrade --yes`), fbLog.join('\n'));
    assert.ok(fbLog.includes(`mise -C ${fakeRoot} exec node@lts -- node ${fakeRoot}/shared/lib/dotnet-prune.mjs`), fbLog.join('\n'));
});
