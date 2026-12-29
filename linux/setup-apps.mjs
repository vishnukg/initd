#!/usr/bin/env node
// Linux desktop app setup that doesn't fit static symlinks:
//   - Firefox: default browser, profile discovery/init, user.js/userChrome.css
//     links, and transactional 140% default zoom in content-prefs.sqlite
//   - Brave: native Wayland launcher shadow + Preferences / Local State merges
//   - Ghostty: launcher shadow dropping --gtk-single-instance & DBusActivatable
//
// Usage: setup-apps.mjs [all|firefox|brave|ghostty|update]
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath } from 'node:url';

const filename = fileURLToPath(import.meta.url);
const repo = path.resolve(path.dirname(filename), '..');
const usage = 'Usage: setup-apps.mjs [all|firefox|brave|ghostty|update]';

// ── Shared file, symlink, & desktop-launcher helpers ─────────────────────────

function pathStat(file) {
    try { return fs.lstatSync(file); }
    catch (error) {
        if (error.code === 'ENOENT') return null;
        throw error;
    }
}

function defaultBackupRoot(home = process.env.HOME) {
    const stamp = new Date().toISOString().replace(/[-:.TZ]/g, '');
    return process.env.BACKUP_ROOT || path.join(home, '.config/initd-backups', `${stamp}.${process.pid}`);
}

function backupPath(file, { home = process.env.HOME, backupRoot, log = console.log } = {}) {
    if (!pathStat(file)) return null;
    if (!backupRoot) throw new Error('backupRoot is required before backing up a path');
    const relative = path.relative(home, file);
    const insideHome = relative && relative !== '..' && !relative.startsWith(`..${path.sep}`) && !path.isAbsolute(relative);
    const base = path.join(backupRoot, insideHome ? relative : path.join('external', path.resolve(file).slice(1)));
    let backup = base;
    let suffix = 0;
    while (pathStat(backup)) backup = `${base}.${++suffix}`;
    fs.mkdirSync(path.dirname(backup), { recursive: true });
    log(`!! Backing up unmanaged ${file} -> ${backup}`);
    try {
        fs.renameSync(file, backup);
    } catch (error) {
        if (error.code !== 'EXDEV') throw error;
        fs.cpSync(file, backup, { recursive: true, dereference: false, verbatimSymlinks: true, force: false, errorOnExist: true });
        fs.rmSync(file, { recursive: true });
    }
    return backup;
}

function installLink(file, source, options = {}) {
    const log = options.log || console.log;
    if (!pathStat(source)) throw new Error(`Managed source path does not exist: ${source}`);
    if (pathStat(file)?.isSymbolicLink() === true && fs.readlinkSync(file) === source) {
        log(`==> Already linked: ${file}`);
        return false;
    }
    backupPath(file, options);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.symlinkSync(source, file);
    log(`==> Linked ${file} -> ${source}`);
    return true;
}

function replaceWithBackup(file, contents, defaultMode = 0o600) {
    if (fs.existsSync(file) && fs.readFileSync(file, 'utf8') === contents) return false;
    fs.mkdirSync(path.dirname(file), { recursive: true });
    const previous = fs.existsSync(file) ? fs.statSync(file) : null;
    if (previous) fs.copyFileSync(file, `${file}.initd-backup-${Date.now()}`, fs.constants.COPYFILE_EXCL);
    const temporary = `${file}.initd-${process.pid}.tmp`;
    try {
        fs.writeFileSync(temporary, contents, { flag: 'wx', mode: previous ? previous.mode & 0o777 : defaultMode });
        fs.renameSync(temporary, file);
    } finally {
        if (fs.existsSync(temporary)) fs.unlinkSync(temporary);
    }
    return true;
}

// ── Firefox ──────────────────────────────────────────────────────────────────

function iniSections(text) {
    const found = [];
    let current = null;
    for (const raw of text.split(/\r?\n/)) {
        const line = raw.trim();
        if (!line || line.startsWith('#') || line.startsWith(';')) continue;
        const header = line.match(/^\[(.*)\]$/);
        if (header) {
            current = { name: header[1], keys: new Map() };
            found.push(current);
            continue;
        }
        const split = line.indexOf('=');
        if (!current || split === -1) continue;
        current.keys.set(line.slice(0, split).trim().toLowerCase(), line.slice(split + 1).trim());
    }
    return found;
}

// Firefox 67+ tracks the active profile per-install in [InstallXXXX] Default=,
// taking priority over legacy Default=1.
export function profilePath(text) {
    const all = iniSections(text);
    const install = all.find(section => section.name.startsWith('Install') && section.keys.get('default'));
    if (install) return install.keys.get('default');
    const legacy = all.find(section => section.keys.get('default') === '1' && section.keys.get('path'));
    return legacy?.keys.get('path') || null;
}

export const BROWSER = 'org.mozilla.firefox.desktop';

export function setDefaultBrowser({
    desktop = path.join('/usr/share/applications', BROWSER), run = spawnSync, log = console.log, warn = console.warn,
} = {}) {
    if (!pathStat(desktop)?.isFile()) return;
    const current = run('xdg-settings', ['get', 'default-web-browser'], { encoding: 'utf8' });
    if (current.status === 0 && current.stdout?.trim() === BROWSER) {
        log('Firefox is already the default browser.');
        return;
    }
    const set = run('xdg-settings', ['set', 'default-web-browser', BROWSER], { encoding: 'utf8' });
    if (set.status === 0) log('Firefox set as the default browser.');
    else warn(`Could not make Firefox the default browser: ${set.stderr?.trim() || set.error?.message || `xdg-settings exited ${set.status}`}`);
}

const ZOOM_SETTING = 'browser.content.full-zoom';

// Global default zoom (groupID NULL) in content-prefs.sqlite; per-site rows stay untouched.
export function setDefaultZoom(file, { zoom = 1.4, now = Date.now() } = {}) {
    const db = new DatabaseSync(file, { timeout: 2000 });
    try {
        db.exec('begin immediate');
        const existing = db.prepare('select id from settings where name = ? order by id limit 1').get(ZOOM_SETTING);
        const setting = Number(existing?.id
            ?? db.prepare('insert into settings (name) values (?)').run(ZOOM_SETTING).lastInsertRowid);
        db.prepare('delete from prefs where groupID is null and settingID = ?').run(setting);
        db.prepare('insert into prefs (groupID, settingID, value, timestamp) values (NULL, ?, ?, ?)')
            .run(setting, zoom, now / 1000);
        db.exec('commit');
    } finally {
        db.close();
    }
}

export function findProfileDirectory({
    home = process.env.HOME, configHome = process.env.XDG_CONFIG_HOME || path.join(home, '.config'),
    run = spawnSync, warn = console.warn,
} = {}) {
    const roots = [path.join(home, '.mozilla/firefox'), path.join(configHome, 'mozilla/firefox')];
    const findRoot = () => roots.find(root => pathStat(path.join(root, 'profiles.ini'))?.isFile());
    let root = findRoot();
    if (!root) {
        // Headless first launch writes the [Install...] default (--CreateProfile does not).
        const scratch = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-firefox-'));
        let result;
        try {
            result = run('firefox', ['--headless', '--screenshot', path.join(scratch, 'first-run.png'), 'about:blank'], {
                stdio: 'ignore', timeout: 30000, killSignal: 'SIGKILL',
            });
        } finally {
            fs.rmSync(scratch, { recursive: true, force: true });
        }
        if (result.error?.code === 'ENOENT') return null;
        if (result.error || result.status !== 0) {
            warn('!! Firefox could not initialize a profile — retry on the next setup run.');
            return null;
        }
        root = findRoot();
    }
    if (!root) return null;
    const profile = profilePath(fs.readFileSync(path.join(root, 'profiles.ini'), 'utf8'));
    return profile ? path.resolve(root, profile) : null;
}

export function configureFirefox({
    root = repo, home = process.env.HOME, configHome = process.env.XDG_CONFIG_HOME || path.join(home, '.config'),
    backupRoot = defaultBackupRoot(home), run = spawnSync, log = console.log, warn = console.warn,
} = {}) {
    const profile = findProfileDirectory({ home, configHome, run, warn });
    if (!profile) {
        log('==> No Firefox profile present — skipping.');
        return null;
    }
    for (const relative of ['user.js', 'chrome/userChrome.css']) {
        installLink(path.join(profile, relative), path.join(root, 'linux/configs/firefox', relative), { home, backupRoot, log });
    }
    const running = run('pgrep', ['-x', 'firefox'], { stdio: 'ignore', timeout: 3000, killSignal: 'SIGKILL' });
    if (running.error || ![0, 1].includes(running.status)) {
        warn('!! Cannot determine whether Firefox is running — leaving default zoom unchanged.');
    } else if (running.status === 0) {
        warn('!! Firefox is running — close it and rerun setup to set 140% zoom.');
    } else {
        const database = path.join(profile, 'content-prefs.sqlite');
        if (!pathStat(database)?.isFile()) {
            warn('!! Firefox preferences are not initialized — open Firefox once, close it, and rerun setup.');
        } else {
            try {
                setDefaultZoom(database);
                log('OK Set Firefox default zoom to 140%.');
            } catch (error) {
                warn(`!! Could not update Firefox zoom: ${error.message}`);
            }
        }
    }
    return profile;
}

// ── Brave ────────────────────────────────────────────────────────────────────

const readBraveConfig = name => JSON.parse(fs.readFileSync(new URL(`./configs/brave/${name}`, import.meta.url), 'utf8'));
const appearance = readBraveConfig('appearance.json');
export const PREFERENCES = readBraveConfig('preferences.json');
export const LOCAL_STATE = readBraveConfig('local-state.json');

const isObject = value => typeof value === 'object' && value !== null && !Array.isArray(value);

function merged(stored, captured) {
    if (!isObject(captured)) return structuredClone(captured);
    const result = isObject(stored) ? structuredClone(stored) : {};
    for (const [key, value] of Object.entries(captured)) result[key] = merged(result[key], value);
    return result;
}

export function withSettings(current, settings) {
    const next = structuredClone(current);
    for (const [dotted, value] of Object.entries(settings)) {
        const keys = dotted.split('.');
        let node = next;
        for (const key of keys.slice(0, -1)) {
            if (!isObject(node[key])) node[key] = {};
            node = node[key];
        }
        node[keys.at(-1)] = merged(node[keys.at(-1)], value);
    }
    return next;
}

export function appearancePreferences(current) {
    const next = withSettings(current, PREFERENCES);
    const web = (next.webkit ??= {}).webprefs ??= {};
    web.default_font_size = appearance.fontSize;
    web.default_fixed_font_size = appearance.monospaceFontSize;
    const zoom = (next.partition ??= {}).default_zoom_level ??= {};
    // Chromium stores log-base-1.2 zoom levels; x is the default partition.
    zoom.x = Math.log(appearance.pageZoom) / Math.log(1.2);
    return next;
}

export function scaledLauncher(text) {
    let count = 0;
    const result = text.replace(/^Exec=(\/[^\s]*brave-browser(?:-stable)?)(.*)$/gm, (_, binary, args) => {
        count++;
        const rest = args
            .replace(/\s+--force-device-scale-factor=\S+/g, '')
            .replace(/\s+--ozone-platform-hint=\S+/g, '');
        return `Exec=${binary} --ozone-platform-hint=auto${rest}`;
    });
    if (!count) throw new Error('No supported Brave Exec entries found.');
    return result;
}

export function configureBrave({
    home = process.env.HOME,
    configHome = process.env.XDG_CONFIG_HOME || path.join(home, '.config'),
    dataHome = process.env.XDG_DATA_HOME || path.join(home, '.local/share'),
    desktop = '/usr/share/applications/brave-browser.desktop',
    run = spawnSync, log = console.log, warn = console.warn,
} = {}) {
    if (!fs.existsSync(desktop)) {
        log('Brave is not installed — skipping appearance setup.');
        return;
    }
    replaceWithBackup(path.join(dataHome, 'applications/brave-browser.desktop'), scaledLauncher(fs.readFileSync(desktop, 'utf8')), 0o644);
    log('Brave launcher: native Wayland scaling (--ozone-platform-hint=auto).');

    const running = run('pgrep', ['-x', 'brave'], { encoding: 'utf8' });
    if (running.status !== 1) {
        warn('Close Brave and rerun linux/hooks.sh brave to apply page zoom and font sizes.');
        return;
    }
    const root = path.join(configHome, 'BraveSoftware', 'Brave-Browser');
    const stateFile = path.join(root, 'Local State');
    const state = fs.existsSync(stateFile) ? JSON.parse(fs.readFileSync(stateFile, 'utf8')) : {};
    const profile = state.profile?.last_used || 'Default';
    if (path.basename(profile) !== profile || profile === '.' || profile === '..') throw new Error('Invalid Brave profile directory.');
    const preferences = path.join(root, profile, 'Preferences');
    if (!fs.existsSync(preferences)) {
        warn('Open Brave once, close it, then rerun linux/hooks.sh brave to configure the profile.');
        return;
    }
    const current = JSON.parse(fs.readFileSync(preferences, 'utf8'));
    const next = appearancePreferences(current);
    if (JSON.stringify(current) !== JSON.stringify(next)) replaceWithBackup(preferences, JSON.stringify(next));
    log('Brave profile: 100% native page zoom, 16px standard font, 14px monospace font, Google search, Leo/Rewards/Wallet/News UI off.');
    const nextState = withSettings(state, LOCAL_STATE);
    if (JSON.stringify(state) !== JSON.stringify(nextState)) replaceWithBackup(stateFile, JSON.stringify(nextState));
    log('Brave: P3A/metrics and background mode off, Memory Saver on.');
}

// ── Ghostty launcher ─────────────────────────────────────────────────────────

export const DESKTOP_ID = 'com.mitchellh.ghostty.desktop';

// Drop Fedora's --gtk-single-instance=true and DBusActivatable=true so each
// window gets its own process instead of accumulating memory in one server.
export function separateProcessLauncher(text) {
    let count = 0;
    const result = text
        .replace(/^Exec=(\S*ghostty)(.*)$/gm, (_, binary, args) => {
            count++;
            return `Exec=${binary}${args.replace(/\s+--gtk-single-instance(?:=\S+)?/g, '')}`;
        })
        .replace(/^DBusActivatable=.*\n?/gm, '');
    if (!count) throw new Error('No Ghostty Exec entries found.');
    return result;
}

export function configureGhosttyLauncher({
    home = process.env.HOME,
    dataHome = process.env.XDG_DATA_HOME || path.join(home, '.local/share'),
    desktop = path.join('/usr/share/applications', DESKTOP_ID),
    log = console.log,
} = {}) {
    if (!fs.existsSync(desktop)) {
        log('Ghostty is not installed — skipping its launcher.');
        return;
    }
    const target = path.join(dataHome, 'applications', DESKTOP_ID);
    const contents = separateProcessLauncher(fs.readFileSync(desktop, 'utf8'));
    const changed = replaceWithBackup(target, contents, 0o644);
    log(changed
        ? 'Ghostty launcher: one process per window (no single-instance server).'
        : 'Ghostty launcher already opens one process per window.');
}

// ── CLI ──────────────────────────────────────────────────────────────────────

function main(args) {
    if (args.length > 1) throw new Error(usage);
    const target = args[0] ?? 'all';
    if (target === '-h' || target === '--help') { console.log(usage); return; }
    if (!['all', 'firefox', 'brave', 'ghostty', 'update'].includes(target)) throw new Error(usage);
    if (target === 'all' || target === 'firefox' || target === 'update') {
        setDefaultBrowser();
        configureFirefox();
    }
    if (target === 'all' || target === 'brave') configureBrave();
    if (target === 'all' || target === 'ghostty' || target === 'update') configureGhosttyLauncher();
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === filename) {
    try {
        main(process.argv.slice(2));
    } catch (error) {
        console.error(`setup-apps: ${error.message}`);
        process.exitCode = 1;
    }
}
