// Headless Ubuntu VM bootstrap, hooks, and real mise configuration tests.
// Exercises:
//   1. Declarative mise config & dotfiles against the real `mise` binary in a
//      disposable $HOME (vm-personal env set, universal CLI links
//      only with zero desktop/SSH leaks even on vm-personal, apt config, fish
//      PPA, github-cli deb822 source, unattended security updates, and hooks).
//   2. VM hooks (vm/hooks.sh: CA trust store guard, conditional Docker install,
//      GitHub SSH host key verification, admin:public_key scope cleanup).
//   3. Thin vm/bootstrap.sh wrapper (pre/post update hooks, CLI validation).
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

// A Lima VM exports these in every shell; tests that need them set them.
delete process.env.INITD_LIMA;
delete process.env.INITD_SKIP_GH_AUTH;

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
    'printf \'%s\\n\' "$name $*" >> "$INITD_STUB_LOG"',
    'behavior="INITD_STUB_${name//-/_}"',
    'eval "${!behavior:-}"',
    '',
].join('\n'), { mode: 0o755 });

function fixture(scriptRel = 'vm/hooks.sh') {
    const home = newHome('vm');
    const bin = path.join(home, 'bin');
    const callLog = path.join(home, 'calls.log');
    const behaviors = {};
    fs.mkdirSync(bin);
    return {
        home,
        stub(name, body = '') {
            fs.symlinkSync(stubScript, path.join(bin, name));
            behaviors[`INITD_STUB_${name.replaceAll('-', '_')}`] = body;
        },
        calls() {
            return fs.existsSync(callLog) ? fs.readFileSync(callLog, 'utf8').trim().split('\n') : [];
        },
        run(code, env = {}) {
            return spawnSync('bash', ['-c', 'source "$1"\n' + code, 'fixture', path.join(root, scriptRel)], {
                env: {
                    ...process.env, HOME: home, BACKUP_ROOT: path.join(home, 'backup'), NO_COLOR: '1',
                    PATH: `${bin}:${process.env.PATH}`, INITD_STUB_LOG: callLog, ...behaviors, ...env,
                },
                encoding: 'utf8',
            });
        },
    };
}

function miseFixture(t) {
    const home = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'initd-mise-vm-')));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    fs.mkdirSync(path.join(home, '.config'), { recursive: true });
    // A copy without *.local.toml, so this machine's own overrides stay out.
    const miseConfig = path.join(home, '.config/mise');
    fs.cpSync(miseConfigSource, miseConfig, { recursive: true, filter: file => !file.endsWith('.local.toml') });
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

test('miserc.toml loads only CLI and personal layers for vm-personal', { skip: noMise }, t => {
    // Arrange
    const f = miseFixture(t);

    // Act
    const personal = f.mise('-E', 'vm-personal', 'config', 'ls');

    // Assert
    assert.equal(personal.status, 0, personal.stderr);
    const files = out => out.trim().split('\n').map(line => line.trim().split(/\s+/)[0]);
    assert.deepEqual(files(personal.stdout), [
        '~/.config/mise/config.toml',
        '~/.config/mise/config.vm.toml',
        '~/.config/mise/config.personal.toml',
        '~/.config/mise/config.agents.toml',
    ]);
});

test('vm-lima adds the lima layer, keeps the agents, and turns off the GitHub sign-in', { skip: noMise }, t => {
    // Arrange
    const f = miseFixture(t);

    // Act
    const config = f.mise('-E', 'vm-lima', 'config', 'ls');
    const tools = f.mise('-E', 'vm-lima', 'ls', '--current', '--json');
    const env = f.mise('-E', 'vm-lima', 'env', '--json');

    // Assert
    assert.equal(config.status, 0, config.stderr);
    assert.deepEqual(config.stdout.trim().split('\n').map(line => line.trim().split(/\s+/)[0]), [
        '~/.config/mise/config.toml',
        '~/.config/mise/config.vm.toml',
        '~/.config/mise/config.personal.toml',
        '~/.config/mise/config.agents.toml',
        '~/.config/mise/config.lima.toml',
    ]);
    assert.equal(tools.status, 0, tools.stderr);
    for (const agent of ['claude-code', 'codex', 'agy']) assert.ok(JSON.parse(tools.stdout)[agent], agent);
    assert.equal(env.status, 0, env.stderr);
    assert.equal(JSON.parse(env.stdout).INITD_LIMA, '1');
    assert.equal(JSON.parse(env.stdout).INITD_SKIP_GH_AUTH, '1');
});

test('mise dotfiles deploys only universal CLI configs on vm-personal and never leaks desktop links', { skip: noMise }, t => {
    // Arrange
    const f = miseFixture(t);

    // Act
    const apply = f.mise('-E', 'vm-personal', '--no-hooks', 'dot', 'apply', '--force', '--yes');

    // Assert
    assert.equal(apply.status, 0, apply.stderr);
    const expectedLinks = [
        ['.gitconfig', 'shared/configs/git/gitconfig'],
        ['.config/fish', 'shared/configs/fish/.config/fish'],
        ['.config/nvim', 'shared/configs/nvim/.config/nvim'],
        ['.config/starship.toml', 'shared/configs/starship/.config/starship.toml'],
        ['.config/tmux', 'shared/configs/tmux/.config/tmux'],
    ];
    for (const [relHome, relSource] of expectedLinks) {
        assert.equal(fs.readlinkSync(path.join(f.home, relHome)), path.join(root, relSource), relHome);
    }
    assert.equal(fs.readFileSync(path.join(f.home, '.config/git/local.gitconfig'), 'utf8'), '[user]\n\temail = vishnukg@gmail.com\n');

    for (const dropped of [
        '.config/kitty',
        '.config/ghostty',
        '.colima/_templates/default.yaml',
        '.ssh/config',
        '.ssh/dev-box.sh',
    ]) {
        assert.equal(fs.lstatSync(path.join(f.home, dropped), { throwIfNoEntry: false }), undefined, `desktop link leaked: ${dropped}`);
    }
});

test('config.vm.toml declares apt config, fish 4 PPA, github-cli deb822 source, security updates, and hooks', () => {
    // Arrange / Act
    const toml = fs.readFileSync(path.join(miseConfigSource, 'config.vm.toml'), 'utf8');

    // Assert: apt defaults run pre-packages
    assert.match(toml, /\[bootstrap\.files\."\/etc\/apt\/apt\.conf\.d\/90-initd\.conf"\][\s\S]*?phase\s*=\s*"pre-packages"/);
    assert.match(toml, /APT::Install-Recommends "false";/);
    assert.match(toml, /DPkg::Lock::Timeout "300";/);

    // Assert: Fish 4 PPA and GitHub CLI deb822 source with active fingerprint
    assert.match(toml, /ppa = "fish-shell\/release-4"/);
    assert.match(toml, /\[bootstrap\.apt\.sources\.github-cli\][\s\S]*?fingerprint\s*=\s*"7F38BBB59D064DBCB3D84D725612B36462313325"/);

    // Assert: unattended-upgrades file sorts after exeuntu's docker-disable-periodic-update
    const securityFile = toml.match(/\[bootstrap\.files\."\/etc\/apt\/apt\.conf\.d\/([^"]+security-updates)"\]/)?.[1];
    assert.ok(securityFile, 'missing security-updates drop-in');
    assert.ok(Buffer.compare(Buffer.from(securityFile), Buffer.from('docker-disable-periodic-update')) > 0, securityFile);
    assert.match(toml, /APT::Periodic::Enable "1";/);
    assert.match(toml, /#clear Unattended-Upgrade::Allowed-Origins;/);
    for (const unit of ['apt-daily.timer', 'apt-daily-upgrade.timer', 'unattended-upgrades.service']) {
        assert.match(toml, new RegExp(`\\[bootstrap\\.services\\."${unit.replace('.', '\\.')}"\\][\\s\\S]*?masked\\s*=\\s*false[\\s\\S]*?enabled\\s*=\\s*true[\\s\\S]*?state\\s*=\\s*"running"`), unit);
    }

    // Assert: docker.io stays conditional in vm/hooks.sh (exeuntu ships Docker),
    // tmux is not in mise [tools] (avoids shim overhead), Fish is login shell.
    assert.doesNotMatch(toml, /"apt:docker\.io"/);
    assert.doesNotMatch(toml, /"apt:neovim"/);
    assert.match(toml, /login_shell = "\/usr\/bin\/fish"/);
    assert.match(toml, /vm\/hooks\.sh" pre-packages/);
    assert.match(toml, /vm\/hooks\.sh" docker/);
    assert.match(toml, /vm\/hooks\.sh" github-ssh/);
    assert.match(toml, /vm\/hooks\.sh" tmux/);
});

// ── VM hooks (vm/hooks.sh) ────────────────────────────────────────────────────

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

test('ensure_docker skips apt when Docker is already preinstalled (exeuntu) and installs when absent', () => {
    // Arrange: preinstalled docker (exeuntu)
    const preinstalled = fixture();
    preinstalled.stub('docker');
    preinstalled.stub('id', 'echo docker');
    preinstalled.stub('sudo', '"$@"');
    preinstalled.stub('apt-get');

    // Act
    const r1 = preinstalled.run('ensure_docker');

    // Assert
    assert.equal(r1.status, 0, r1.stderr);
    assert.equal(preinstalled.calls().some(call => call.startsWith('apt-get ')), false);

    // Arrange: missing docker
    const missing = fixture();
    missing.stub('id', 'echo ubuntu');
    missing.stub('sudo', '"$@"');
    missing.stub('apt-get');
    missing.stub('usermod');

    // Act
    const r2 = missing.run('command() { [[ "$1" == -v && "$2" == docker ]] && return 1; builtin command "$@"; }\nensure_docker');

    // Assert
    assert.equal(r2.status, 0, r2.stderr);
    assert.ok(missing.calls().includes('apt-get -o DPkg::Lock::Timeout=300 install -y -q --no-install-recommends docker.io docker-compose-v2 docker-buildx'), missing.calls().join('\n'));
    assert.ok(missing.calls().some(call => call.startsWith('usermod -aG docker ')));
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

// ── Thin vm/bootstrap.sh wrapper ──────────────────────────────────────────────

test('vm/bootstrap.sh pre_update_platform refreshes apt and post_update_platform runs full upgrade and autoremove', () => {
    // Arrange
    const env = fixture('vm/bootstrap.sh');
    env.stub('sudo', '"$@"');
    env.stub('apt-get');

    // Act
    const result = env.run('pre_update_platform\npost_update_platform');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(env.calls().filter(call => call.startsWith('apt-get ')), [
        'apt-get -o DPkg::Lock::Timeout=300 update -q',
        'apt-get -o DPkg::Lock::Timeout=300 upgrade -y -q',
        'apt-get -o DPkg::Lock::Timeout=300 autoremove -y -q',
    ]);
});

test('vm/bootstrap.sh picks vm-lima from INITD_LIMA or the marker file', () => {
    // Arrange
    const byEnv = fixture('vm/bootstrap.sh');
    const byMarker = fixture('vm/bootstrap.sh');
    fs.mkdirSync(path.join(byMarker.home, '.config'));
    fs.writeFileSync(path.join(byMarker.home, '.config/initd-lima'), '');

    // Act
    const results = [
        byEnv.run('resolve_env_set vm </dev/null', { INITD_LIMA: '1' }),
        byMarker.run('resolve_env_set vm </dev/null'),
    ];

    // Assert
    for (const result of results) {
        assert.equal(result.status, 0, result.stderr);
        assert.equal(result.stdout.trim(), 'vm-lima');
    }
});

test('vm/bootstrap.sh CLI prints usage, resolves vm-personal without prompting, and rejects work/unknown arguments', () => {
    // Act
    const help = spawnSync('bash', [path.join(root, 'vm/bootstrap.sh'), '--help'], { encoding: 'utf8' });
    const bad = spawnSync('bash', [path.join(root, 'vm/bootstrap.sh'), '--update', 'extra'], { encoding: 'utf8' });
    const work = spawnSync('bash', [path.join(root, 'vm/bootstrap.sh'), 'work'], { encoding: 'utf8' });
    const env = fixture('vm/bootstrap.sh');
    const resolved = env.run('resolve_env_set vm </dev/null');

    // Assert
    assert.equal(help.status, 0);
    assert.match(help.stdout, /Usage: bootstrap\.sh/);
    assert.equal(bad.status, 1);
    assert.match(bad.stderr, /Unknown argument: extra/);
    assert.equal(work.status, 1);
    assert.match(work.stderr, /Unknown argument: work/);
    assert.equal(resolved.status, 0, resolved.stderr);
    assert.equal(resolved.stdout.trim(), 'vm-personal');
});

test('Lima skips GitHub login and key registration even when a key is absent', () => {
    const f = fixture();
    f.stub('gh', 'exit 1');
    f.stub('ssh-keygen', 'exit 1');

    const result = f.run('ensure_gh_auth && ensure_github_ssh', {
        INITD_LIMA: '1', INITD_SKIP_GH_AUTH: '1',
    });

    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(f.calls(), []);
    assert.equal(fs.existsSync(path.join(f.home, '.ssh')), false);
});
