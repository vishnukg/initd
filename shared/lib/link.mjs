#!/usr/bin/env node
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { PLATFORMS, managedLinkManifest } from './managed-links.mjs';
import { defaultBackupRoot, installLink, pointsTo, removeStaleLinks } from './fs.mjs';

const filename = fileURLToPath(import.meta.url);
const defaultRoot = path.resolve(path.dirname(filename), '../..');

export function installManagedLinks(platform, {
    root = defaultRoot, home = process.env.HOME, backupRoot = defaultBackupRoot(home), log = console.log,
} = {}) {
    const { active: links, inactive } = managedLinkManifest(root, platform, home);
    log(`:: Backups for unmanaged configs will go under ${backupRoot}`);
    for (const entry of links) installLink(entry.home, entry.source, { home, backupRoot, log });
    // Drop profile-gated symlinks initd created earlier if this machine is no
    // longer on that profile (e.g. personal -> work). Real files and symlinks
    // pointing elsewhere are never touched.
    for (const entry of inactive) {
        if (pointsTo(entry.home, entry.source)) {
            fs.unlinkSync(entry.home);
            log(`==> Removed inactive profile link ${entry.home} -> ${entry.source}`);
        }
    }
    // Where managed links live (and once lived): the common roots plus the
    // directory of every current link.
    const dirs = [home, ...['.config', '.local/share', '.local/bin'].map(dir => path.join(home, dir)),
        ...links.map(entry => path.dirname(entry.home))];
    removeStaleLinks(dirs, root, { log });
    log('OK Managed symlinks verified.');
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === filename) {
    try {
        const args = process.argv.slice(2);
        if (args.length !== 1 || !PLATFORMS.includes(args[0])) {
            throw new Error('Usage: link.mjs <macos|linux|vm>');
        }
        installManagedLinks(args[0]);
    } catch (error) {
        console.error(`link: ${error.message}`);
        process.exitCode = 1;
    }
}
