// Fills the @initd-* options that the status pills read. Each agent's status-line
// hook leaves its model and quota on its own pane; one watcher per tmux server
// turns those, Git branches and the battery into pills.
import fs from 'node:fs';
import path from 'node:path';
import { execFile, execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { agentPill, battery, gitPill, pill, readGitBranch, claudeValue, agyValue } from './status-renderer.mjs';

// Keyed by the pane's command: how to show each agent, and which parts of its
// status-line data to keep.
const AGENTS = {
    claude: { value: claudeValue, keys: ['model', 'rate_limits'] },
    agy: { value: agyValue, keys: ['model', 'quota'] },
};
// When `agy` runs through a symlink to `antigravity`, tmux's
// #{pane_current_command} reports the target binary rather than argv[0].
const AGENT_ALIASES = { antigravity: 'agy' };
const normalizeAgent = name => AGENT_ALIASES[name] || name;

const filename = fileURLToPath(import.meta.url);
const cacheDir = path.join(process.env.HOME, '.cache/initd-tmux');
// A hung ps/git must not stall the status line. Tests raise this: under a
// loaded parallel suite even a fake one-line `ps` can take longer than 3s.
const COMMAND_TIMEOUT_MS = Number(process.env.INITD_COMMAND_TIMEOUT_MS) || 3000;
const sourceVersion = () => [filename, fileURLToPath(new URL('./status-renderer.mjs', import.meta.url))]
    .map(file => fs.statSync(file).mtimeMs).join(':');
const loadedVersion = sourceVersion();
// The full path of a command. On macOS, Node starts a bare name by trying to
// spawn it in each PATH directory in turn, and every miss costs a process ID
// and work in syspolicyd. mise puts ~46 directories ahead of Homebrew's, so the
// watcher's one `tmux` a second used 49. A known path is checked again on each
// call, so a command that moves is found again.
const commandPaths = new Map();
function isExecutable(file) {
    try {
        fs.accessSync(file, fs.constants.X_OK);
        return fs.statSync(file).isFile();
    } catch {
        return false;
    }
}
function commandPath(command, searchPath = process.env.PATH || '') {
    const known = commandPaths.get(command);
    if (known && isExecutable(known)) return known;
    const found = searchPath.split(path.delimiter).filter(Boolean)
        .map(directory => path.join(directory, command)).find(isExecutable);
    if (!found) return command; // let the spawn report it
    commandPaths.set(command, found);
    return found;
}
function run(command, args) {
    // A fixed locale, so the output always parses the same way.
    try {
        return execFileSync(commandPath(command), args, {
            encoding: 'utf8', env: { ...process.env, LC_ALL: 'C' },
            timeout: COMMAND_TIMEOUT_MS, killSignal: 'SIGKILL', maxBuffer: 8 * 1024 * 1024,
            stdio: ['ignore', 'pipe', 'ignore'],
        });
    } catch {
        return '';
    }
}
function runAsync(command, args, checked = false) {
    return new Promise((resolve, reject) => execFile(commandPath(command), args, {
        encoding: 'utf8', env: { ...process.env, LC_ALL: 'C' },
        timeout: COMMAND_TIMEOUT_MS, killSignal: 'SIGKILL', maxBuffer: 8 * 1024 * 1024,
    }, (error, stdout) => {
        if (error && checked) return reject(error);
        resolve(error ? '' : stdout);
    }));
}
function isAlive(pid) {
    try { process.kill(pid, 0); return true; } catch (error) { return error.code === 'EPERM'; }
}
// A stale lock left across a reboot or crash can collide with an unrelated
// process after PID reuse (e.g. a system daemon reusing the old PID). Reject
// other users' processes (EPERM) and confirm the command line names this
// watcher, caching a verified owner for 30 s so followers avoid per-tick `ps`.
function createWatcherAlive({ probe = pid => process.kill(pid, 0), runCommand = run } = {}) {
    let verified = null;
    return (pid, now = Date.now()) => {
        try { probe(pid); } catch { verified = null; return false; }
        if (verified && verified.pid === pid && now - verified.at < 30000) return true;
        const args = runCommand('ps', ['-p', String(pid), '-o', 'args=']).trim();
        if (args && !args.includes('tmux.mjs')) { verified = null; return false; }
        verified = { pid, at: now };
        return true;
    };
}
const defaultWatcherAlive = createWatcherAlive();

// Rows of `ps`: both the process name and argv[0], because an agent can rename
// its process.
const PS_FORMAT = 'pid=,ppid=,comm=,args=';
function processes(output) {
    return output.split('\n').flatMap(line => {
        const m = line.trim().match(/^(\d+)\s+(\d+)\s+(\S+)(?:\s+(\S+))?/);
        return m ? [{ pid: Number(m[1]), parent: Number(m[2]), names: [m[3], m[4] || ''].map(name => path.basename(name)) }] : [];
    });
}
// The agent that ran this hook, found among the hook's ancestors. Null when a
// second one is further up: that one owns the pane, not the agent it started.
function hookAgent(procs, pid, agent) {
    const found = [];
    const seen = new Set();
    let proc = procs.find(p => p.pid === pid);
    while (proc && !seen.has(proc.pid)) {
        seen.add(proc.pid);
        if (proc.names.some(name => normalizeAgent(name) === agent)) found.push(proc.pid);
        proc = procs.find(p => p.pid === proc.parent);
    }
    return found.length === 1 ? found[0] : null;
}
// Walk only the hook's own ancestors: query processes on the controlling
// terminal first (~3-7 ms vs ~33 ms for `ps -axo` across the whole machine),
// then resolve any ancestor outside that TTY (e.g. tmux or a detached parent)
// individually with `ps -p`.
function readAncestors(startPid, runCommand = run) {
    const byPid = new Map();
    const ingest = output => {
        for (const proc of processes(output)) byPid.set(proc.pid, proc);
    };
    ingest(runCommand('ps', ['-o', PS_FORMAT]));
    let pid = startPid;
    const seen = new Set();
    while (pid > 0 && !seen.has(pid)) {
        seen.add(pid);
        if (!byPid.has(pid)) {
            if (pid === 1) break;
            ingest(runCommand('ps', ['-p', String(pid), '-o', PS_FORMAT]));
        }
        const proc = byPid.get(pid);
        if (!proc) break;
        pid = proc.parent;
    }
    return [...byPid.values()];
}
// Runs as the agent's status line: prints its text, and leaves the same data on
// the pane for the watcher.
function hook(data, agent = 'claude') {
    const { value, keys } = AGENTS[agent];
    const ctx = data.context_window?.used_percentage;
    process.stdout.write(value(data) + (Number.isFinite(ctx) ? ` · ${Math.round(ctx)}% ctx` : ''));
    if (!process.env.TMUX || !process.env.TMUX_PANE) return;
    const pid = hookAgent(readAncestors(process.ppid), process.ppid, agent);
    if (!pid) return;
    const kept = Object.fromEntries(keys.map(key => [key, data[key]]));
    // Plain ASCII: tmux replaces anything else when it lists the panes.
    const text = JSON.stringify({ agent, pid, data: kept })
        .replace(/[^\x20-\x7e]/g, c => `\\u${c.charCodeAt(0).toString(16).padStart(4, '0')}`);
    run('tmux', ['set-option', '-p', '-t', process.env.TMUX_PANE, '@initd-agent-data', text]);
}
// What a hook left on the pane, unless that agent has quit since.
function agentValue(agent, text, alive = isAlive) {
    try {
        const left = JSON.parse(text);
        return left.agent === agent && alive(left.pid) ? AGENTS[agent].value(left.data) : '';
    } catch {
        return '';
    }
}

async function readPanes(runCommand) {
    const rows = await runCommand('tmux', ['list-panes', '-a', '-F',
        '#{pane_id}\t#{pane_current_command}\t#{pane_current_path}\t#{pane_active}\t#{@initd-agent-data}']);
    return rows.split('\n').map(row => row.split('\t'))
        .filter(row => row.length === 5 && /^%\d+$/.test(row[0]));
}

// Each attached tmux client starts a watcher. One owner per socket publishes
// the shared pane options; followers idle and take over if the owner exits.
function watcherLockPath(socket) {
    return path.join(cacheDir, `watcher-${createHash('sha256').update(socket).digest('hex')}.lock`);
}
let lockPath = watcherLockPath((process.env.TMUX || 'default').replace(/,\d+,\d+$/, ''));
// A slow cycle is still owned work. Reclaim only after the owner exits; an
// elapsed-time lease could elect a second worker while a subprocess is pending.
function claimWatcherLock(now = Date.now(), io = {}) {
    const file = io.path || lockPath;
    // mkdir first: on a fresh machine nothing has written the cache directory
    // yet, and an ENOENT here would read as 'someone else holds it' and leave
    // every watcher idle with nobody publishing.
    const create = io.create || (value => {
        fs.mkdirSync(path.dirname(file), { recursive: true });
        fs.writeFileSync(file, value, { flag: 'wx', mode: 0o600 });
    });
    const read = io.read || (() => fs.readFileSync(file, 'utf8'));
    const remove = io.remove || (() => fs.unlinkSync(file));
    const alive = io.alive || defaultWatcherAlive;
    const me = io.pid || process.pid;
    const stamp = `${me}\n${now}\n`;
    // Fast path: inspect an existing lock before attempting atomic creation, so
    // the steady-state owner and followers avoid mkdir + EEXIST on every tick.
    let existing = null;
    try { existing = read(); } catch { /* missing or unreadable: fall through to create */ }
    if (existing !== null) {
        const [holder, created] = existing.split('\n');
        if (Number(holder) === me) return true;
        // Both fields are checked for shape rather than run through Number(), which
        // turns a truncated or half-written file into a plausible-looking 0 instead
        // of rejecting it. An unreadable lock must not block the work forever.
        const owned = /^\d+$/.test(holder || '') && /^\d+$/.test(created || '')
            && alive(Number(holder), now);
        if (owned) return false;
        try { remove(); } catch { /* a peer reclaimed it first */ }
    }
    // wx: whoever creates the file wins, so two watchers starting together
    // cannot both believe they own it.
    try { create(stamp); return true; } catch { return false; }
}
function releaseWatcherLock(io = {}) {
    const file = io.path || lockPath;
    const read = io.read || (() => fs.readFileSync(file, 'utf8'));
    const remove = io.remove || (() => fs.unlinkSync(file));
    const me = io.pid || process.pid;
    // Only ever drop our own: followers must leave the owner alone.
    try { if (Number(read().split('\n')[0]) !== me) return false; } catch { return false; }
    try { remove(); return true; } catch { return false; }
}

// Returns a function that publishes one round. Agents are read every time, Git
// every 3 s and the battery every 30 s. Only changed options are sent.
function createStatusPublisher({
    runCommand = runAsync, readBattery = battery, readGit = readGitBranch, alive = isAlive,
} = {}) {
    let batteryAt = -Infinity;
    let batteryValue = '';
    const branches = new Map();
    let published = new Map();
    return async (now = Date.now() / 1000) => {
        const panes = await readPanes(runCommand);
        if (!panes.length) return 1000;
        const directories = new Set(panes.map(([, , directory]) => directory));
        for (const directory of branches.keys()) {
            if (!directories.has(directory)) branches.delete(directory);
        }
        for (const directory of directories) {
            if (!branches.has(directory) || now - branches.get(directory).at >= 3) {
                branches.set(directory, { at: now, value: readGit(directory) });
            }
        }
        if (now - batteryAt >= 30) {
            batteryValue = await readBattery(runCommand);
            batteryAt = now;
        }
        const commands = [];
        const nextPublished = new Map();
        const set = (...args) => {
            const key = JSON.stringify(args.slice(0, -1));
            const value = args.at(-1);
            nextPublished.set(key, value);
            if (published.get(key) !== value) commands.push(['set-option', ...args]);
        };
        let hasAgent = false;
        let activePill = '';
        let activeBranch = '';
        for (const [id, rawAgent, directory, active, data] of panes) {
            const agent = normalizeAgent(rawAgent);
            const known = Object.hasOwn(AGENTS, agent);
            if (known) hasAgent = true;
            const agentPillValue = known ? agentPill(agent, agentValue(agent, data, alive)) : '';
            const branch = branches.get(directory).value;
            const branchValue = gitPill(branch);
            if (active === '1') { activePill = agentPillValue; activeBranch = branchValue; }
            for (const [key, value] of Object.entries({
                agent: rawAgent, directory, branch, 'agent-pill': agentPillValue, 'git-pill': branchValue,
            })) set('-p', '-t', id, `@initd-${key}`, value);
        }
        // Also globally, for a pane that has none of its own yet.
        set('-g', '@initd-agent-pill', activePill);
        set('-g', '@initd-git-pill', activeBranch);
        set('-g', '@initd-battery', batteryValue ? pill('\u{f0079}', batteryValue, '#{@c-green}') : '');
        // One tmux call for everything. A lone ';' separates commands, so a value
        // that is exactly ';' has to be escaped.
        if (commands.length) await runCommand('tmux', commands.flatMap((args, index) =>
            (index ? [';'] : []).concat(args.map(arg => arg === ';' ? '\\;' : arg))), true);
        // Commit only after tmux accepts the batch, so a failed write is retried.
        published = nextPublished;
        // Without an agent, the next Git refresh is the next scheduled work.
        return hasAgent ? 1000 : 3000;
    };
}
async function main() {
    if (process.argv[2] !== 'watch') {
        console.error('Usage: tmux.mjs watch');
        process.exitCode = 1;
        return;
    }
    const publish = createStatusPublisher();
    const socket = run('tmux', ['display-message', '-p', '#{socket_path}']).trim();
    if (!socket) return;
    lockPath = watcherLockPath(socket);
    process.stdout.on('error', () => process.exit(0)); // tmux closed its job pipe
    process.on('exit', () => releaseWatcherLock());
    // Blank by design: the pills are read from the @initd-* options, not from
    // this job's output. Write once on startup so tmux gets an initial line and
    // occasionally thereafter to detect a dead pipe; real changes already redraw
    // every client via `tmux set-option` without waking tmux every second.
    let heartbeatAt = 0;
    do {
        let delay = 1000;
        if (claimWatcherLock()) {
            try { delay = await publish(); } catch { /* tmux was busy: next round */ }
        }
        if (Date.now() >= heartbeatAt) {
            process.stdout.write('\n');
            heartbeatAt = Date.now() + 30000;
        }
        await new Promise(resolve => setTimeout(resolve, delay));
        // tmux restarts the same #() job on its next redraw. Source changes take
        // effect without changing the job key or leaving old worker versions alive.
        if (sourceVersion() !== loadedVersion) return;
    } while (true);
}
export {
    processes, hookAgent, readAncestors, hook, createStatusPublisher,
    claimWatcherLock, releaseWatcherLock, watcherLockPath, createWatcherAlive, commandPath,
};
let invokedDirectly = false;
try { invokedDirectly = Boolean(process.argv[1]) && fs.realpathSync(process.argv[1]) === filename; } catch {}
if (invokedDirectly) main();
