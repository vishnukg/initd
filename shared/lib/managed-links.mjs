import { execFileSync } from 'node:child_process';

export const PLATFORMS = ['macos', 'linux', 'vm'];

function parseEntry(entry, home) {
    const separator = entry.indexOf(':', home.length);
    if (separator < 0 || !entry.startsWith(home + '/')) throw new Error('Invalid managed link');
    return { home: entry.slice(0, separator), source: entry.slice(separator + 1) };
}

// Returns { active, inactive } arrays of { home, source } entries: active links
// belong on this machine/profile, inactive ones are profile-gated links that
// should be unlinked if they still point into initd (e.g. personal -> work).
export function managedLinkManifest(root, platform, home) {
    if (!PLATFORMS.includes(platform)) throw new Error(`Unsupported platform: ${platform}`);
    const script = [
        'set -euo pipefail',
        'ROOT_DIR=$1',
        'INACTIVE_MANAGED_LINKS=()',
        'source "$ROOT_DIR/shared/managed-links.sh"',
        'source "$ROOT_DIR/$2/managed-links.sh"',
        'for entry in ${MANAGED_LINKS[@]+"${MANAGED_LINKS[@]}"}; do printf "A%s\\0" "$entry"; done',
        'for entry in ${INACTIVE_MANAGED_LINKS[@]+"${INACTIVE_MANAGED_LINKS[@]}"}; do printf "I%s\\0" "$entry"; done',
    ].join('\n');
    // Paths are data, never shell source. NUL framing preserves whitespace.
    const active = [];
    const inactive = [];
    for (const token of execFileSync('bash', ['-c', script, 'managed-links', root, platform], {
        encoding: 'utf8', env: { ...process.env, HOME: home },
    }).split('\0').filter(Boolean)) {
        const entry = parseEntry(token.slice(1), home);
        if (token[0] === 'A') active.push(entry);
        else if (token[0] === 'I') inactive.push(entry);
        else throw new Error('Invalid managed link');
    }
    return { active, inactive };
}

// Returns { home, source } per active link: the path in $HOME and its target in the repo.
export function managedLinks(root, platform, home) {
    return managedLinkManifest(root, platform, home).active;
}
