#!/usr/bin/env node
// Managed symlink installer, cleaner, and manifest loader.
//
// Reads declarative manifests from shared/links.json and <platform>/links.json
// so every platform stays decoupled (deleting macos/, linux/, or vm/ leaves
// the others working). Unmanaged files are moved to BACKUP_ROOT before linking;
// profile-gated or platform-retired links are removed only when they still
// point at their initd target.
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { readProfile } from './git-profile.mjs';

export const PLATFORMS = ['macos', 'linux', 'vm'];

const filename = fileURLToPath(import.meta.url);
const defaultRoot = path.resolve(path.dirname(filename), '../..');
const usage = 'Usage: link.mjs <macos|linux|vm> [--cleanup [--dry-run]]';

// Unlike existsSync, this sees broken symlinks and reports permission errors.
export function pathStat(file) {
    try { return fs.lstatSync(file); }
    catch (error) {
        if (error.code === 'ENOENT') return null;
        throw error;
    }
}

export function pointsTo(file, source) {
    return pathStat(file)?.isSymbolicLink() === true && fs.readlinkSync(file) === source;
}

export function defaultBackupRoot(home = process.env.HOME) {
    const stamp = new Date().toISOString().replace(/[-:.TZ]/g, '');
    return process.env.BACKUP_ROOT || path.join(home, '.config/initd-backups', `${stamp}.${process.pid}`);
}

export function backupPath(file, { home = process.env.HOME, backupRoot, log = console.log } = {}) {
    if (!pathStat(file)) return null;
    if (!backupRoot) throw new Error('backupRoot is required before backing up a path');
    const relative = path.relative(home, file);
    // Never let '..' escape the backup directory; keep outside-HOME paths under external/.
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
        // Match mv across filesystems. Remove the original only after copying.
        fs.cpSync(file, backup, { recursive: true, dereference: false, verbatimSymlinks: true, force: false, errorOnExist: true });
        fs.rmSync(file, { recursive: true });
    }
    return backup;
}

export function installLink(file, source, options = {}) {
    const log = options.log || console.log;
    if (!pathStat(source)) throw new Error(`Managed source path does not exist: ${source}`);
    if (pointsTo(file, source)) {
        log(`==> Already linked: ${file}`);
        return false;
    }
    backupPath(file, options);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.symlinkSync(source, file);
    log(`==> Linked ${file} -> ${source}`);
    return true;
}

// Deletes symlinks directly inside `dirs` that point into `root` at something
// that no longer exists: what is left behind when a config or script is dropped
// from links.json. Only entries directly inside each directory are read, never
// subtrees, so this stays cheap. Working links, links outside the checkout and
// real files are left alone; a dangling link carries nothing to back up.
export function removeStaleLinks(dirs, root, { log = console.log } = {}) {
    const removed = [];
    const prefix = path.resolve(root) + path.sep;
    for (const dir of new Set(dirs)) {
        let names;
        try { names = fs.readdirSync(dir); }
        catch (error) {
            if (error.code === 'ENOENT' || error.code === 'ENOTDIR') continue;
            throw error;
        }
        for (const name of names) {
            const file = path.join(dir, name);
            if (!pathStat(file)?.isSymbolicLink()) continue;
            const target = path.resolve(dir, fs.readlinkSync(file));
            if (!target.startsWith(prefix) || pathStat(target)) continue;
            fs.unlinkSync(file);
            log(`==> Removed stale link ${file} -> ${target}`);
            removed.push(file);
        }
    }
    return removed;
}

export function removeLink(file, source, { dryRun = false, log = console.log } = {}) {
    const stat = pathStat(file);
    if (!stat) {
        log(`==> Already absent: ${file}`);
        return false;
    }
    if (!stat.isSymbolicLink() || !pointsTo(file, source)) {
        log(`!! Leaving path outside initd ownership: ${file}`);
        return false;
    }
    if (dryRun) log(`==> Would remove: ${file} -> ${source}`);
    else {
        fs.unlinkSync(file);
        log(`==> Removed: ${file}`);
    }
    return true;
}

function readManifest(file) {
    return JSON.parse(fs.readFileSync(file, 'utf8'));
}

function resolveEntry([relHome, relSource, options = {}], root, home) {
    if (typeof relHome !== 'string' || !relHome || path.isAbsolute(relHome) || typeof relSource !== 'string' || !relSource) {
        throw new Error('Invalid managed link');
    }
    const targetHome = path.resolve(home, relHome);
    if (!targetHome.startsWith(path.resolve(home) + path.sep)) throw new Error('Invalid managed link');
    const source = relSource.startsWith('~/')
        ? path.join(home, relSource.slice(2))
        : path.join(root, relSource);
    return { entry: { home: targetHome, source }, options };
}

// Returns { active, inactive } arrays of { home, source } entries: active links
// belong on this machine/profile, inactive ones are profile-gated or retired
// links that should be unlinked if they still point at initd.
export function managedLinkManifest(root, platform, home) {
    if (!PLATFORMS.includes(platform)) throw new Error(`Unsupported platform: ${platform}`);
    const shared = readManifest(path.join(root, 'shared/links.json'));
    const specific = readManifest(path.join(root, platform, 'links.json'));
    const profile = readProfile(root);
    const active = [];
    const inactive = [];

    const classify = (rows, forceInactive = false) => {
        for (const row of rows ?? []) {
            const { entry, options } = resolveEntry(row, root, home);
            const allowed = !forceInactive
                && (!options.profile || options.profile === profile)
                && (!options.ifExists || Boolean(pathStat(entry.source)));
            (allowed ? active : inactive).push(entry);
        }
    };

    classify(shared.cli);
    classify(shared.desktop, !specific.desktop);
    classify(specific.links);
    classify(specific.retire, true);
    if (profile !== 'personal') classify(specific.retireNonPersonal, true);
    return { active, inactive };
}

// Returns { home, source } per active link: the path in $HOME and its target in the repo.
export function managedLinks(root, platform, home) {
    return managedLinkManifest(root, platform, home).active;
}

export function installManagedLinks(platform, {
    root = defaultRoot, home = process.env.HOME, backupRoot = defaultBackupRoot(home), log = console.log,
} = {}) {
    const { active: links, inactive } = managedLinkManifest(root, platform, home);
    log(`:: Backups for unmanaged configs will go under ${backupRoot}`);
    for (const entry of links) installLink(entry.home, entry.source, { home, backupRoot, log });
    // Drop profile-gated or platform-retired symlinks initd created earlier.
    // Real files and symlinks pointing elsewhere are never touched.
    for (const entry of inactive) {
        if (pointsTo(entry.home, entry.source)) {
            fs.unlinkSync(entry.home);
            log(`==> Removed inactive profile link ${entry.home} -> ${entry.source}`);
        }
    }
    const dirs = [home, ...['.config', '.local/share', '.local/bin'].map(dir => path.join(home, dir)),
        ...links.map(entry => path.dirname(entry.home))];
    removeStaleLinks(dirs, root, { log });
    log('OK Managed symlinks verified.');
}

export function cleanupManagedLinks(platform, {
    root = defaultRoot, home = process.env.HOME, dryRun = false, log = console.log,
} = {}) {
    if (dryRun) log(':: Dry run mode — no files will be removed.');
    log(`==> Removing initd-managed symlinks from ${home} (${platform})`);
    for (const entry of managedLinks(root, platform, home)) {
        removeLink(entry.home, entry.source, { dryRun, log });
    }
    log('OK Cleanup complete.');
}

function main(args) {
    if (args.includes('-h') || args.includes('--help')) {
        console.log(usage);
        return;
    }
    const [platform, ...options] = args;
    if (!PLATFORMS.includes(platform)) throw new Error(usage);
    if (options.length === 0) {
        installManagedLinks(platform);
        return;
    }
    if (options[0] === '--cleanup' && options.slice(1).every(arg => arg === '--dry-run') && options.length <= 2) {
        cleanupManagedLinks(platform, { dryRun: options.includes('--dry-run') });
        return;
    }
    throw new Error(usage);
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === filename) {
    try {
        main(process.argv.slice(2));
    } catch (error) {
        console.error(`link: ${error.message}`);
        process.exitCode = 1;
    }
}
