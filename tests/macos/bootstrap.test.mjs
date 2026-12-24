// The macOS bootstrap helpers, exercised by sourcing the production script and
// shadowing only the commands that would touch the machine. Sourcing is safe
// because main() is guarded; every helper here is otherwise unreachable from a
// test without running an entire bootstrap.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../..', import.meta.url));

// Every command stub is a symlink to this one script, and its behaviour arrives
// in the environment as INITD_STUB_<command>. macOS spends ~250ms scanning each
// newly written executable the first time it runs - per file, so a script per
// stub would cost more than the rest of the suite put together - but it resolves
// a symlink to the file it has already scanned.
const stubRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-macos-stubs-'));
after(() => fs.rmSync(stubRoot, { recursive: true, force: true }));
const stubScript = path.join(stubRoot, 'stub.sh');
fs.writeFileSync(stubScript, [
    '#!/bin/bash',
    'name="${0##*/}"',
    `printf '%s\\n' "$name $*" >> "$INITD_STUB_LOG"`,
    'behavior="INITD_STUB_${name//-/_}"',
    'eval "${!behavior:-}"',
    '',
].join('\n'), { mode: 0o755 });

function fixture(t) {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-macos-bootstrap-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    const bin = path.join(home, 'bin');
    const callLog = path.join(home, 'calls.log');
    const behaviors = {};
    fs.mkdirSync(bin, { recursive: true });
    return {
        home,
        bin,
        // Stub executables rather than shell functions: ensure_colima_service
        // reaches brew through `env -u TMUX`, which resolves a file on PATH and
        // never sees a function, and ensure_tmux_terminfo calls infocmp and tic
        // by absolute path. Every stub records its own invocation, so a step
        // that must NOT run is asserted by absence rather than by side effect.
        stub(name, body = '', directory = bin) {
            fs.mkdirSync(directory, { recursive: true });
            fs.symlinkSync(stubScript, path.join(directory, name));
            behaviors[`INITD_STUB_${name.replaceAll('-', '_')}`] = body;
        },
        calls() {
            return fs.existsSync(callLog) ? fs.readFileSync(callLog, 'utf8').trim().split('\n') : [];
        },
        run(code, env = {}) {
            return spawnSync('bash', ['-c', 'source "$1"\n' + code, 'fixture', path.join(root, 'macos/bootstrap.sh')], {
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

test('sourcing the macOS bootstrap defines its helpers without running one', t => {
    // Arrange
    const f = fixture(t);

    // Act
    const result = f.run('echo "helper=$(type -t strip_cask_if_app_exists)"');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /helper=function/);
    assert.doesNotMatch(result.stdout, /Starting initd bootstrap/, 'sourcing must not begin a bootstrap');
});

test('a cask whose app is already installed outside Homebrew is dropped from the Brewfile copy', t => {
    // Arrange
    const f = fixture(t);
    const brewfile = path.join(f.home, 'Brewfile');
    const entries = [
        'brew "mise"',
        'cask "google-chrome" # installed manually',
        'cask "google-chrome", greedy: true',
        "cask 'google-chrome', args: { appdir: '/Applications' }",
        // Same cask name inside another entry: only the whole-line entry goes.
        'cask "google-chrome-canary"',
        '# cask "google-chrome" (kept: a comment is not an entry)',
        'cask "ghostty"',
    ].join('\n') + '\n';
    fs.writeFileSync(brewfile, entries);

    // Act
    const result = f.run(`
brew() { return 1; }   # the cask is not installed through Homebrew
brewfile_tmp="${brewfile}"
mkdir -p "$HOME/Google Chrome.app"
strip_cask_if_app_exists google-chrome "$HOME/Google Chrome.app"
`);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stderr, /Skipping google-chrome cask/);
    assert.deepEqual(fs.readFileSync(brewfile, 'utf8').trim().split('\n'), [
        'brew "mise"',
        'cask "google-chrome-canary"',
        '# cask "google-chrome" (kept: a comment is not an entry)',
        'cask "ghostty"',
    ]);
});

for (const { name, setup, reason } of [
    { name: 'the app is absent', setup: 'brew() { return 1; }', reason: 'nothing occupies the install path' },
    { name: 'Homebrew already owns the cask', setup: 'brew() { return 0; }\nmkdir -p "$HOME/Google Chrome.app"', reason: 'brew bundle can manage it' },
]) {
    test(`the Brewfile copy is left intact when ${name}`, t => {
        // Arrange
        const f = fixture(t);
        const brewfile = path.join(f.home, 'Brewfile');
        const entries = 'brew "mise"\ncask "google-chrome"\n';
        fs.writeFileSync(brewfile, entries);

        // Act
        const result = f.run(`
${setup}
brewfile_tmp="${brewfile}"
strip_cask_if_app_exists google-chrome "$HOME/Google Chrome.app"
`);

        // Assert
        assert.equal(result.status, 0, result.stderr);
        assert.equal(fs.readFileSync(brewfile, 'utf8'), entries, reason);
        assert.doesNotMatch(result.stderr, /Skipping/);
    });
}

test('stripping the only conflicting cask leaves an empty Brewfile', t => {
    // Arrange
    // Keeping this entry would make brew bundle try the conflicting install
    // even though bootstrap just reported that it was skipped.
    const f = fixture(t);
    const brewfile = path.join(f.home, 'Brewfile');
    fs.writeFileSync(brewfile, 'cask "google-chrome"\n');

    // Act
    const result = f.run(`
brew() { return 1; }
brewfile_tmp="${brewfile}"
mkdir -p "$HOME/Google Chrome.app"
strip_cask_if_app_exists google-chrome "$HOME/Google Chrome.app"
`);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.equal(fs.readFileSync(brewfile, 'utf8'), '');
    assert.equal(fs.existsSync(`${brewfile}.tmp`), false);
});

test('a failed cask filter preserves the Brewfile and reports failure', t => {
    const f = fixture(t);
    const brewfile = path.join(f.home, 'Brewfile');
    const entries = 'brew "mise"\ncask "google-chrome"\n';
    fs.writeFileSync(brewfile, entries);

    const result = f.run(`
brew() { return 1; }
grep() { return 2; }
brewfile_tmp="${brewfile}"
mkdir -p "$HOME/Google Chrome.app"
strip_cask_if_app_exists google-chrome "$HOME/Google Chrome.app"
`);

    assert.equal(result.status, 2, result.stderr);
    assert.equal(fs.readFileSync(brewfile, 'utf8'), entries);
});

// --- ensure_local_fonts -----------------------------------------------------
// The licensed fonts are COPIED rather than linked because CoreText refuses to
// register a font reached through a symlink, so "did it copy?" and "did it stop
// copying once installed?" are both load-bearing.

function fontsRepo(f, files) {
    const shared = path.join(f.home, 'repo/shared');
    const source = path.join(shared, 'fonts/berkeley-mono');
    fs.mkdirSync(source, { recursive: true });
    for (const [name, contents] of Object.entries(files)) fs.writeFileSync(path.join(source, name), contents);
    return { shared, source, installed: path.join(f.home, 'Library/Fonts') };
}
const installFonts = shared => `SHARED_DIR=${JSON.stringify(shared)}\nensure_local_fonts`;

test('licensed fonts are copied into ~/Library/Fonts as real files', t => {
    // Arrange
    const f = fixture(t);
    const fonts = fontsRepo(f, { 'BerkeleyMono-Regular.otf': 'regular-bytes', 'BerkeleyMono-Bold.otf': 'bold-bytes' });

    // Act
    const result = f.run(installFonts(fonts.shared));

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /Installed 2 font file\(s\)/);
    for (const [name, contents] of [['BerkeleyMono-Regular.otf', 'regular-bytes'], ['BerkeleyMono-Bold.otf', 'bold-bytes']]) {
        const installed = path.join(fonts.installed, name);
        assert.equal(fs.readFileSync(installed, 'utf8'), contents);
        assert.equal(fs.lstatSync(installed).isFile(), true, `${name} must be a copy, not a link CoreText will not register`);
    }
});

test('a second run copies nothing and leaves the installed fonts untouched', t => {
    // Arrange
    const f = fixture(t);
    const fonts = fontsRepo(f, { 'BerkeleyMono-Regular.otf': 'regular-bytes' });
    const installed = path.join(fonts.installed, 'BerkeleyMono-Regular.otf');
    assert.equal(f.run(installFonts(fonts.shared)).status, 0);
    const afterFirstRun = fs.statSync(installed).mtimeMs;

    // Act
    const result = f.run(installFonts(fonts.shared));

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /already installed/);
    assert.equal(fs.statSync(installed).mtimeMs, afterFirstRun);
});

test('only a stale font is refreshed, and the current one is left where it is', t => {
    // Arrange
    const f = fixture(t);
    const fonts = fontsRepo(f, { 'BerkeleyMono-Regular.otf': 'new-bytes', 'BerkeleyMono-Bold.otf': 'bold-bytes' });
    assert.equal(f.run(installFonts(fonts.shared)).status, 0);
    fs.writeFileSync(path.join(fonts.installed, 'BerkeleyMono-Regular.otf'), 'old-bytes');
    const boldAtInstall = fs.statSync(path.join(fonts.installed, 'BerkeleyMono-Bold.otf')).mtimeMs;

    // Act
    const result = f.run(installFonts(fonts.shared));

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /Installed 1 font file\(s\)/);
    assert.equal(fs.readFileSync(path.join(fonts.installed, 'BerkeleyMono-Regular.otf'), 'utf8'), 'new-bytes');
    assert.equal(fs.statSync(path.join(fonts.installed, 'BerkeleyMono-Bold.otf')).mtimeMs, boldAtInstall);
});

test('a machine without the private fonts skips the step and creates no font directory', t => {
    // Arrange
    // The fonts repo is gitignored and absent until shared/lib/fonts.sh has run
    // with gh auth, so this is the state of every unauthenticated bootstrap.
    const f = fixture(t);
    const shared = path.join(f.home, 'repo/shared');

    // Act
    const result = f.run(installFonts(shared));

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /No machine-local fonts to install/);
    assert.equal(fs.existsSync(path.join(f.home, 'Library/Fonts')), false);
});

test('a fonts directory holding no OTFs installs nothing, not a file named *.otf', t => {
    // Arrange
    // The glob is unquoted, so without the existence guard the literal pattern
    // would be copied into ~/Library/Fonts as a font.
    const f = fixture(t);
    const fonts = fontsRepo(f, { 'README.md': 'licence terms', 'BerkeleyMono-Regular.ttf': 'wrong format' });

    // Act
    const result = f.run(installFonts(fonts.shared));

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(fs.readdirSync(fonts.installed), []);
});

for (const broken of [false, true]) {
    test(`a ${broken ? 'broken' : 'working'} font symlink is replaced by a real copy`, t => {
        const f = fixture(t);
        const fonts = fontsRepo(f, { 'BerkeleyMono-Regular.otf': 'font bytes' });
        fs.mkdirSync(fonts.installed, { recursive: true });
        const installed = path.join(fonts.installed, 'BerkeleyMono-Regular.otf');
        const target = path.join(f.home, 'old-font.otf');
        if (!broken) fs.writeFileSync(target, 'font bytes');
        fs.symlinkSync(target, installed);

        const result = f.run(installFonts(fonts.shared));

        assert.equal(result.status, 0, result.stderr);
        assert.equal(fs.lstatSync(installed).isFile(), true);
        assert.equal(fs.readFileSync(installed, 'utf8'), 'font bytes');
        assert.equal(fs.statSync(installed).mode & 0o777, 0o644);
        assert.deepEqual(fs.readdirSync(fonts.installed), ['BerkeleyMono-Regular.otf']);
        if (broken) assert.equal(fs.existsSync(target), false);
        else assert.equal(fs.readFileSync(target, 'utf8'), 'font bytes');
    });
}

// --- ensure_tmux_terminfo ---------------------------------------------------
// macOS's system tmux-256color predates Smulx, so Neovim inside tmux degrades
// undercurl to a plain underline. Every path here fails soft: a machine without
// Homebrew ncurses still finishes its bootstrap.

function ncurses(f) {
    const prefix = path.join(f.home, 'ncurses');
    return { prefix, bin: path.join(prefix, 'bin'), locate: `brew() { printf '%s\\n' ${JSON.stringify(prefix)}; }` };
}

test('a machine without Homebrew ncurses is warned rather than left half-compiled', t => {
    // Arrange
    const f = fixture(t);
    const brew = ncurses(f);
    fs.mkdirSync(brew.bin, { recursive: true });

    // Act
    const result = f.run(`${brew.locate}\nensure_tmux_terminfo`);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stderr, /Homebrew ncurses not found/);
    assert.match(result.stderr, /undercurl/, 'the warning names the symptom, not just the missing tool');
    assert.equal(fs.existsSync(path.join(f.home, '.terminfo')), false);
});

test('a local terminfo entry that already carries Smulx is not recompiled', t => {
    // Arrange
    const f = fixture(t);
    const brew = ncurses(f);
    f.stub('infocmp', `printf 'tmux-256color|tmux with 256 colors,\\n\\tSmulx=set,\\n'`, brew.bin);
    f.stub('tic', 'exit 1', brew.bin);

    // Act
    const result = f.run(`${brew.locate}\nensure_tmux_terminfo`);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /already carries Smulx/);
    assert.deepEqual(f.calls().filter(call => call.startsWith('tic')), []);
});

for (const { name, probe } of [
    { name: 'no local entry exists yet', probe: 'exit 1' },
    { name: 'the local entry predates Smulx', probe: `printf 'tmux-256color|tmux with 256 colors,\\n'` },
]) {
    test(`the Homebrew entry is compiled into ~/.terminfo when ${name}`, t => {
        // Arrange
        const f = fixture(t);
        const brew = ncurses(f);
        // The first -A probe reads ~/.terminfo; the compile call must explicitly
        // point -A at Homebrew ncurses's terminfo dir so a stale ~/.terminfo entry
        // cannot shadow Homebrew's copy and get recompiled over itself.
        f.stub('infocmp', `
if [[ "$2" == "-A" && "$3" == "$HOME/.terminfo" ]]; then
${probe}
elif [[ "$2" == "-A" && "$3" == "${brew.prefix}/share/terminfo" ]]; then
  printf 'HOMEBREW-ENTRY\\n'
else
  printf 'WRONG-TERMINFO-SOURCE\\n'
  exit 1
fi`, brew.bin);
        f.stub('tic', `mkdir -p "$HOME/.terminfo"\ncat > "$HOME/.terminfo/compiled"`, brew.bin);

        // Act
        const result = f.run(`${brew.locate}\nensure_tmux_terminfo`);

        // Assert
        assert.equal(result.status, 0, result.stderr);
        assert.match(result.stdout, /Compiled Homebrew ncurses's tmux-256color terminfo/);
        assert.equal(fs.readFileSync(path.join(f.home, '.terminfo/compiled'), 'utf8'), 'HOMEBREW-ENTRY\n',
            'tic compiles what infocmp read from Homebrew, not the stale system entry');
        // Pipeline order is not deterministic: assert membership, not position.
        assert.ok(f.calls().includes(`tic -x -o ${path.join(f.home, '.terminfo')} -`),
            `tic compiles into ~/.terminfo: ${f.calls().join(', ')}`);
    });
}

test('a failed compile warns instead of claiming the terminfo was updated', t => {
    // Arrange
    const f = fixture(t);
    const brew = ncurses(f);
    f.stub('infocmp', `if [[ "$2" == "-A" && "$3" == "$HOME/.terminfo" ]]; then exit 1; fi\nprintf 'HOMEBREW-ENTRY\\n'`, brew.bin);
    f.stub('tic', 'cat > /dev/null\nexit 1', brew.bin);

    // Act
    const result = f.run(`${brew.locate}\nensure_tmux_terminfo`);

    // Assert
    assert.equal(result.status, 0, result.stderr, 'a terminfo that will not compile must not fail the bootstrap');
    assert.match(result.stderr, /Failed to compile tmux-256color terminfo/);
    assert.doesNotMatch(result.stdout, /Compiled/);
});

test('an infocmp that fails mid-pipeline is reported even though tic succeeds', t => {
    // Arrange
    // Without pipefail the pipeline would report tic's success and the machine
    // would keep a truncated entry that the next run treats as compiled.
    const f = fixture(t);
    const brew = ncurses(f);
    f.stub('infocmp', 'exit 1', brew.bin);
    f.stub('tic', `mkdir -p "$HOME/.terminfo"\ncat > "$HOME/.terminfo/compiled"`, brew.bin);

    // Act
    const result = f.run(`${brew.locate}\nensure_tmux_terminfo`);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stderr, /Failed to compile tmux-256color terminfo/);
    assert.doesNotMatch(result.stdout, /Compiled/);
    assert.ok(f.calls().some(call => call.startsWith('tic')), 'the pipeline ran; its status came from infocmp');
});

// --- ensure_colima_service --------------------------------------------------
// Ownership of the running instance is the whole point: the launchd job runs
// `colima start -f`, which exits immediately when an instance is already up,
// and launchd would then respawn it in a loop.

const brewServices = ({ running = false, startStatus = 0 } = {}) => `
case "$*" in
  "services info colima --json") printf '{"name":"colima","running": ${running}}\\n' ;;
  "services start colima") exit ${startStatus} ;;
esac
`;

test('a colima login service that is already running is left alone', t => {
    // Arrange
    const f = fixture(t);
    f.stub('brew', brewServices({ running: true }));
    f.stub('colima');

    // Act
    const result = f.run('ensure_colima_service');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /already running/);
    assert.deepEqual(f.calls(), ['brew services info colima --json']);
});

test('a manually started colima is stopped before the login service takes it over', t => {
    // Arrange
    const f = fixture(t);
    f.stub('brew', brewServices({ running: false }));
    f.stub('colima', 'exit 0');   // `colima status` succeeds: an instance is up

    // Act
    const result = f.run('ensure_colima_service');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(f.calls(), [
        'brew services info colima --json',
        'colima status',
        'colima stop',
        'brew services start colima',
    ]);
});

test('a colima that is not running is started without a needless stop', t => {
    // Arrange
    const f = fixture(t);
    f.stub('brew', brewServices({ running: false }));
    f.stub('colima', 'exit 1');   // `colima status` fails: no instance

    // Act
    const result = f.run('ensure_colima_service');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(f.calls(), ['brew services info colima --json', 'colima status', 'brew services start colima']);
    assert.match(result.stdout, /Enabling colima as a login service/);
});

test('a brew services start that fails stops the bootstrap and names the log', t => {
    // Arrange
    const f = fixture(t);
    f.stub('brew', brewServices({ running: false, startStatus: 1 }));
    f.stub('colima', 'exit 1');

    // Act
    const result = f.run('ensure_colima_service');

    // Assert
    assert.equal(result.status, 1);
    assert.match(result.stderr, /Failed to start colima via brew services/);
    assert.match(result.stderr, /colima\.log/);
});

test('brew services never inherits TMUX from the shell running the bootstrap', t => {
    // Arrange
    // Homebrew refuses to manage services when it inherits TMUX, so bootstrap
    // strips only that marker to stay runnable from an existing tmux shell.
    const f = fixture(t);
    f.stub('brew', `printf 'TMUX=%s\\n' "\${TMUX-unset}" >> "$INITD_STUB_LOG"\n${brewServices({ running: false })}`);
    f.stub('colima', 'exit 1');

    // Act
    const result = f.run('ensure_colima_service', { TMUX: '/private/tmp/tmux-501/default,1234,0' });

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(f.calls().filter(call => call.startsWith('TMUX=')), ['TMUX=unset', 'TMUX=unset']);
});

// --- ensure_gh_auth ---------------------------------------------------------

test('an authenticated gh is reported without opening a login flow', t => {
    // Arrange
    const f = fixture(t);
    f.stub('gh', 'exit 0');

    // Act
    const result = f.run('ensure_gh_auth');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /gh auth check done/);
    assert.deepEqual(f.calls(), ['gh auth token --hostname github.com']);
});

test('an unauthenticated non-interactive bootstrap warns and carries on', t => {
    // Arrange
    // This is the path that pairs with fonts.sh skipping the private repo:
    // neither step may block or fail a scripted bootstrap.
    const f = fixture(t);
    f.stub('gh', `case "$*" in "auth token --hostname github.com") exit 1 ;; esac`);

    // Act
    const result = f.run('ensure_gh_auth');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stderr, /not authenticated, and bootstrap is not running interactively/);
    assert.match(result.stdout, /gh auth login --hostname github\.com later/, 'the next step goes to stdout; only the warning is on stderr');
    assert.deepEqual(f.calls(), ['gh auth token --hostname github.com']);
});

// --- setup_git_profile ------------------------------------------------------

function gitRepo(f, email) {
    const shared = path.join(f.home, 'repo/shared');
    fs.mkdirSync(path.join(shared, 'configs/git'), { recursive: true });
    if (email) fs.writeFileSync(path.join(shared, 'configs/git/local.gitconfig'), `[user]\n\temail = ${email}\n`);
    return `SHARED_DIR=${JSON.stringify(shared)}\nsetup_git_profile`;
}

test('an existing work override is reported even when ~/.gitconfig is malformed', t => {
    // Arrange
    const f = fixture(t);
    f.stub('mise');
    fs.writeFileSync(path.join(f.home, '.gitconfig'), '[broken\n');
    const configure = gitRepo(f, 'engineer@work.example');

    // Act
    const result = f.run(configure);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /already configured \(email: engineer@work\.example\)/);
    assert.deepEqual(f.calls(), []);
});

test('a non-interactive bootstrap leaves the Git identity to a later run', t => {
    // Arrange
    // git-profile.mjs prompts, so calling it here would hang a scripted run.
    const f = fixture(t);
    f.stub('mise');
    const configure = gitRepo(f, null);

    // Act
    const result = f.run(configure);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stderr, /Git identity needs setup/);
    assert.match(result.stdout, /git-profile\.mjs personal or work later/, 'the next step goes to stdout; only the warning is on stderr');
    assert.deepEqual(f.calls(), []);
});

// --- node steps -------------------------------------------------------------

test('node steps name node@lts so mise never installs the whole toolchain first', t => {
    // Arrange
    // A bare `mise exec --` installs every missing tool in the linked global
    // config before running node; naming the tool installs node alone.
    const f = fixture(t);
    f.stub('mise');
    f.stub('docker-credential-osxkeychain');

    // Act
    const result = f.run('ensure_docker_config');

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(f.calls(), [`mise -C ${root.replace(/\/$/, '')} exec node@lts -- node ${path.join(root, 'macos/docker-config.mjs')}`]);
});

// --- ensure_fish ------------------------------------------------------------

test('fisher is not left waiting on a scripted bootstrap stdin that never closes', t => {
    // Arrange
    // fisher reads plugin names from any non-tty stdin until EOF. The stub fish
    // reads stdin the same way, and the fifo keeps a writer open, so without
    // the redirect this run would block until the spawn timeout.
    const f = fixture(t);
    f.stub('fish', 'cat > /dev/null');
    f.stub('dscl', 'echo "UserShell: $(command -v fish)"');
    f.stub('sudo');
    f.stub('gh', 'exit 1');

    // Act
    const result = f.run(`
mkfifo "$HOME/stdin"
exec 3<> "$HOME/stdin" 0< "$HOME/stdin"
ensure_fish
`);

    // Assert
    assert.equal(result.status, 0, result.error?.message ?? result.stderr);
    assert.match(result.stdout, /fish is already the default shell/);
    assert.ok(f.calls().some(call => call.startsWith('fish -c')), 'fisher sync ran');
});

// --- macos/update.sh --------------------------------------------------------
// CLI argument checks exit before any machine setup; the guarded main also
// permits testing update orchestration with command stubs.

function update(...args) {
    return spawnSync('bash', [path.join(root, 'macos/update.sh'), ...args],
        { encoding: 'utf8', env: { ...process.env, NO_COLOR: '1' }, timeout: 10000 });
}

test('update.sh explains itself without updating anything', () => {
    // Arrange
    const args = ['--help'];

    // Act
    const result = update(...args);

    // Assert
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /Usage: update\.sh/);
    assert.doesNotMatch(result.stdout, /Updating Homebrew metadata/);
});

test('update.sh rejects an unknown argument before running a single update', () => {
    // Arrange
    const args = ['upgrade'];

    // Act
    const result = update(...args);

    // Assert
    assert.equal(result.status, 1);
    assert.match(result.stderr, /Unknown argument: upgrade/);
    assert.match(result.stderr, /Usage: update\.sh/);
    assert.doesNotMatch(result.stdout, /Updating Homebrew metadata/);
});

for (const existing of [false, true]) {
    test(`the Brewfile copy handles ${existing ? 'existing apps in both install locations' : 'a fresh Mac'}`, t => {
        const f = fixture(t);
        const applications = path.join(f.home, 'system-apps');
        const original = fs.readFileSync(path.join(root, 'macos/Brewfile'), 'utf8');
        const output = path.join(f.home, 'Brewfile');
        f.stub('brew', '[[ "$*" == "list --cask ghostty" ]]');
        if (existing) {
            for (const name of ['1Password.app', 'BetterDisplay.app', 'Google Chrome.app', 'Firefox.app']) {
                fs.mkdirSync(path.join(applications, name), { recursive: true });
            }
            for (const name of ['Ghostty.app', 'kitty.app', 'iTerm.app']) {
                fs.mkdirSync(path.join(f.home, 'Applications', name), { recursive: true });
            }
        }

        const result = f.run(`brewfile_tmp="${output}"\nprepare_brewfile "${applications}"`);

        assert.equal(result.status, 0, result.stderr);
        const prepared = fs.readFileSync(output, 'utf8');
        assert.equal(fs.readFileSync(path.join(root, 'macos/Brewfile'), 'utf8'), original);
        if (!existing) {
            assert.equal(prepared, original);
            assert.deepEqual(f.calls(), []);
        } else {
            const casks = [...prepared.matchAll(/^cask "([^"]+)"/gm)].map(match => match[1]);
            assert.deepEqual(casks, ['ghostty', 'font-fira-code', 'font-fira-code-nerd-font', 'font-symbols-only-nerd-font']);
            assert.match(prepared, /^brew "mise"/m);
        }
    });
}

for (const arch of ['arm64', 'x86_64']) {
    test(`macOS bootstrap validates ${arch} before any installation`, t => {
        const f = fixture(t);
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

test('fresh bootstrap installs trusted runtimes before hooks and Fish plugins, and can be rerun', t => {
    const f = fixture(t);
    const shared = path.join(f.home, 'shared');
    const macos = path.join(f.home, 'macos');
    fs.mkdirSync(path.join(shared, 'lib'), { recursive: true });
    fs.mkdirSync(macos);
    for (const [file, event] of [
        [path.join(shared, 'lib/fonts.sh'), 'fonts'],
        [path.join(shared, 'lib/link.sh'), 'links'],
        [path.join(shared, 'lib/ssh-keys.sh'), 'ssh-keys'],
        [path.join(macos, 'defaults.sh'), 'defaults'],
    ]) {
        fs.writeFileSync(file, `#!/bin/sh\nprintf '%s\\n' '${event}' >> "$HOME/order"\n`, { mode: 0o755 });
    }
    f.stub('mise', `
case "$3" in
  trust) printf 'trust\\n' >> "$HOME/order"; touch "$HOME/trusted" ;;
  install) [[ -f "$HOME/trusted" ]] || exit 90; printf 'install\\n' >> "$HOME/order"; touch "$HOME/installed" ;;
  exec) [[ -f "$HOME/installed" ]] || exit 91; printf 'hook\\n' >> "$HOME/order" ;;
  *) exit 92 ;;
esac
`);
    const code = `
SHARED_DIR="${shared}"
MACOS_DIR="${macos}"
ensure_user_context() { :; }
ensure_supported_platform() { :; }
ensure_xcode_clt() { :; }
ensure_homebrew() { :; }
ensure_gh_auth() { :; }
prepare_brewfile() { cp "$BREWFILE" "$brewfile_tmp"; }
brew() { :; }
ensure_local_fonts() { :; }
ensure_tmux_terminfo() { :; }
ensure_fish() { [[ -f "$HOME/installed" ]] || return 93; printf 'fish\\n' >> "$HOME/order"; }
setup_git_profile() { :; }
ensure_docker_config() { :; }
ensure_colima_service() { :; }
run_update() { printf 'update\\n' >> "$HOME/order"; }
main
`;

    const first = f.run(code);
    const repeated = f.run(code);

    assert.equal(first.status, 0, first.stderr);
    assert.equal(repeated.status, 0, repeated.stderr);
    // Two status-line hooks, one `run_node` each: Claude's, then agy's.
    const cycle = ['fonts', 'links', 'ssh-keys', 'trust', 'install', 'hook', 'hook', 'fish', 'defaults', 'update'];
    assert.deepEqual(fs.readFileSync(path.join(f.home, 'order'), 'utf8').trim().split('\n'), [...cycle, ...cycle]);
});

test('updates converge links, mise tools, and hooks from the prepared Brewfile, and --from-bootstrap skips duplicates', t => {
    const f = fixture(t);
    const shared = path.join(f.home, 'shared');
    fs.mkdirSync(path.join(shared, 'lib'), { recursive: true });
    const linkLog = path.join(f.home, 'link.log');
    fs.writeFileSync(path.join(shared, 'lib/link.sh'),
        `#!/bin/sh\nprintf '%s\\n' "$*" >> ${JSON.stringify(linkLog)}\n`, { mode: 0o755 });
    const prepared = path.join(f.home, 'prepared-path');
    f.stub('brew', `
if [[ "$1" == bundle && "$2" == --no-upgrade && "$3" == --file ]]; then
  printf '%s' "$4" > "${prepared}"
  [[ "$(cat "$4")" == 'brew "mise"' ]] || exit 91
fi
`);
    f.stub('mise');
    f.stub('fish', 'exit 1');

    const result = f.run(`
source "${path.join(root, 'macos/update.sh')}"
SHARED_DIR="${shared}"
ensure_homebrew_env() { :; }
prepare_brewfile() { printf 'brew "mise"\\n' > "$brewfile_tmp"; }
main
`);

    assert.equal(result.status, 0, result.stderr);
    const temporary = fs.readFileSync(prepared, 'utf8');
    assert.notEqual(temporary, path.join(root, 'macos/Brewfile'));
    assert.equal(fs.existsSync(temporary), false);
    assert.equal(fs.readFileSync(linkLog, 'utf8').trim(), 'macos');
    assert.ok(f.calls().includes('brew update'));
    assert.ok(f.calls().includes('brew upgrade'));
    assert.ok(f.calls().includes(`mise -C ${root.replace(/\/$/, '')} trust ${shared}/configs/mise/.config/mise/config.toml`));
    assert.ok(f.calls().includes(`mise -C ${root.replace(/\/$/, '')} install --yes`));
    assert.ok(f.calls().includes(`mise -C ${root.replace(/\/$/, '')} upgrade --yes`));
    assert.ok(f.calls().includes(`mise -C ${root.replace(/\/$/, '')} exec node@lts -- node ${shared}/lib/dotnet-prune.mjs`),
        `dotnet-prune must run with mise -C repoRoot: ${f.calls().join(', ')}`);
    assert.ok(f.calls().includes(`mise -C ${root.replace(/\/$/, '')} exec node@lts -- node ${shared}/lib/claude-statusline.mjs`));
    assert.ok(f.calls().includes(`mise -C ${root.replace(/\/$/, '')} exec node@lts -- node ${shared}/lib/agy-statusline.mjs`));

    // Now test --from-bootstrap: skips brew bundle --no-upgrade, link.sh, mise trust/install, and statuslines.
    const fb = fixture(t);
    const fbShared = path.join(fb.home, 'shared');
    fs.mkdirSync(path.join(fbShared, 'lib'), { recursive: true });
    const fbLinkMarker = path.join(fb.home, 'link-ran');
    fs.writeFileSync(path.join(fbShared, 'lib/link.sh'), `#!/bin/sh\ntouch ${JSON.stringify(fbLinkMarker)}\n`, { mode: 0o755 });
    fb.stub('brew');
    fb.stub('mise');
    fb.stub('fish');

    const fbResult = fb.run(`
source "${path.join(root, 'macos/update.sh')}"
SHARED_DIR="${fbShared}"
ensure_homebrew_env() { :; }
main --from-bootstrap
`);

    assert.equal(fbResult.status, 0, fbResult.stderr);
    assert.equal(fs.existsSync(fbLinkMarker), false, '--from-bootstrap skips link.sh');
    assert.equal(fb.calls().some(call => call.startsWith('brew bundle --no-upgrade')), false);
    assert.equal(fb.calls().some(call => call.includes(' trust ') || call.includes(' install --yes')), false);
    assert.equal(fb.calls().some(call => call.includes('statusline.mjs') || call.startsWith('fish ')), false);
    assert.ok(fb.calls().includes('brew upgrade'));
    assert.ok(fb.calls().includes(`mise -C ${root.replace(/\/$/, '')} upgrade --yes`));
    assert.ok(fb.calls().includes(`mise -C ${root.replace(/\/$/, '')} exec node@lts -- node ${fbShared}/lib/dotnet-prune.mjs`));
});

for (const { name, claude, warns } of [
    { name: 'runs the upgraded Claude Code once, so its first launch is not the one macOS scans', claude: '', warns: false },
    { name: 'survives a Claude Code that will not run', claude: 'exit 1', warns: true },
    { name: 'survives a missing Claude Code', claude: null, warns: true },
]) {
    test(`update.sh ${name}`, t => {
        // Arrange: claude is outside PATH, as it is in a shell without mise.
        const f = fixture(t);
        const shared = path.join(f.home, 'shared');
        const installed = path.join(f.home, 'installed');
        fs.mkdirSync(shared);
        f.stub('brew');
        f.stub('mise', `[[ "$3 $4" != 'which claude' ]] || ${claude === null ? 'exit 1' : `echo '${installed}/claude'`}`);
        if (claude !== null) f.stub('claude', claude, installed);

        // Act
        const result = f.run(`
source "${path.join(root, 'macos/update.sh')}"
SHARED_DIR="${shared}"
ensure_homebrew_env() { :; }
main --from-bootstrap
`);

        // Assert
        assert.equal(result.status, 0, result.stderr);
        const calls = f.calls();
        const upgraded = calls.findIndex(call => call.endsWith('upgrade --yes'));
        assert.ok(upgraded >= 0);
        assert.equal(calls.indexOf('claude --version') > upgraded, claude !== null);
        assert.equal(/Could not run Claude Code/.test(result.stdout + result.stderr), warns);
        assert.match(result.stdout, /Machine update complete/);
    });
}

for (const personal of [true, false]) {
    test(`${personal ? 'a personal Mac gets' : 'a work Mac does not get'} the 1Password agent socket link`, t => {
        // Arrange: personal is whatever made link.sh link ~/.ssh/config to the
        // repo's SSH config; a work Mac keeps its own file there.
        const f = fixture(t);
        fs.mkdirSync(path.join(f.home, '.ssh'));
        const config = path.join(f.home, '.ssh/config');
        if (personal) fs.symlinkSync(path.join(root, 'shared/configs/ssh/.ssh/config'), config);
        else fs.writeFileSync(config, 'Host work\n');

        // Act
        const result = f.run('ensure_1password_agent_link');

        // Assert
        assert.equal(result.status, 0, result.stderr);
        const link = path.join(f.home, '.1password/agent.sock');
        if (personal) {
            assert.equal(fs.readlinkSync(link),
                path.join(f.home, 'Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock'));
        } else {
            assert.equal(fs.existsSync(path.join(f.home, '.1password')), false);
            assert.equal(result.stdout + result.stderr, '');
        }
    });
}

test('switching off personal removes initd\'s 1Password socket link while keeping a custom one', t => {
    // Arrange
    const f = fixture(t);
    const link = path.join(f.home, '.1password/agent.sock');
    const personalTarget = path.join(f.home, 'Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock');
    fs.mkdirSync(path.dirname(link), { recursive: true });
    fs.symlinkSync(personalTarget, link);

    // Act: no personal ~/.ssh/config link, so our socket link should be cleaned up.
    const removed = f.run('ensure_1password_agent_link');

    // Assert
    assert.equal(removed.status, 0, removed.stderr);
    assert.equal(fs.lstatSync(link, { throwIfNoEntry: false }), undefined);
    assert.match(removed.stdout, /Removed personal 1Password SSH agent socket link/);

    // Arrange: a custom symlink owned by the user/work setup.
    fs.symlinkSync('/tmp/custom-agent.sock', link);

    // Act
    const kept = f.run('ensure_1password_agent_link');

    // Assert
    assert.equal(kept.status, 0, kept.stderr);
    assert.equal(fs.readlinkSync(link), '/tmp/custom-agent.sock');
    assert.equal(kept.stdout + kept.stderr, '');
});

test('personal Mac tightens ~/.1password permissions and never clobbers a foreign socket link', t => {
    // Arrange
    const f = fixture(t);
    fs.mkdirSync(path.join(f.home, '.ssh'));
    fs.symlinkSync(path.join(root, 'shared/configs/ssh/.ssh/config'), path.join(f.home, '.ssh/config'));
    const dir = path.join(f.home, '.1password');
    fs.mkdirSync(dir, { mode: 0o755 });
    fs.chmodSync(dir, 0o755);

    // Act: fresh link inside pre-existing broad-mode directory tightens mode to 0700.
    const linked = f.run('ensure_1password_agent_link');

    // Assert
    assert.equal(linked.status, 0, linked.stderr);
    assert.equal(fs.statSync(dir).mode & 0o777, 0o700);

    // Arrange: replace with a foreign symlink.
    const link = path.join(dir, 'agent.sock');
    fs.unlinkSync(link);
    fs.symlinkSync('/tmp/other-agent.sock', link);

    // Act
    const foreign = f.run('ensure_1password_agent_link');

    // Assert
    assert.equal(foreign.status, 0, foreign.stderr);
    assert.match(foreign.stderr, /Leaving existing .* untouched/);
    assert.equal(fs.readlinkSync(link), '/tmp/other-agent.sock');
});
