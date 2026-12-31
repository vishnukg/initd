import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { appearance, configureBrave, withSettings, LAUNCHER_FLAGS, PREFERENCES, LOCAL_STATE } from '../../linux/setup-apps.mjs';

function fixture(t, status = 1) {
    const home = fs.mkdtempSync(path.join(os.tmpdir(), 'initd-brave-'));
    t.after(() => fs.rmSync(home, { recursive: true, force: true }));
    const configHome = path.join(home, '.config');
    const dataHome = path.join(home, '.local/share');
    const root = path.join(configHome, 'BraveSoftware', 'Brave-Browser');
    const profile = path.join(root, 'Profile 2');
    fs.mkdirSync(profile, { recursive: true });
    fs.writeFileSync(path.join(root, 'Local State'), JSON.stringify({ profile: { last_used: 'Profile 2' }, brave: { p3a: { enabled: true, randomness_meta: { express: 4 } } } }));
    const preferences = path.join(profile, 'Preferences');
    const current = { partition: { per_host_zoom_levels: { x: { 'example.org': { zoom_level: 2 } } } }, webkit: { webprefs: { fonts: { standard: { Zyyy: 'My Font', Jpan: 'My Japanese Font' } } } }, browser: { theme: { color_scheme2: 2 } } };
    fs.writeFileSync(preferences, JSON.stringify(current));
    const desktop = path.join(home, 'system.desktop');
    fs.writeFileSync(desktop, '[Desktop Entry]\nExec=/usr/bin/brave-browser-stable %U\n[Desktop Action new-window]\nExec=/usr/bin/brave-browser-stable\n[Desktop Action new-private-window]\nExec=/usr/bin/brave-browser-stable --incognito\n');
    return { preferences, profile, current, options: { home, configHome, dataHome, desktop, run: () => ({ status }), log() {}, warn() {} } };
}

test('Brave setup matches Firefox text sizes, preserves site zoom, backs up once and scales every launcher action', t => {
    // Arrange
    const f = fixture(t);
    const before = fs.readFileSync(f.preferences, 'utf8');

    // Act
    configureBrave(f.options);
    configureBrave(f.options);
    const actual = JSON.parse(fs.readFileSync(f.preferences, 'utf8'));
    const launcher = fs.readFileSync(path.join(f.options.dataHome, 'applications/brave-browser.desktop'), 'utf8');
    const backups = fs.readdirSync(f.profile).filter(name => name.includes('.initd-backup-'));

    // Assert
    assert.equal(backups.length, 1);
    assert.equal(fs.readFileSync(path.join(f.profile, backups[0]), 'utf8'), before);
    const pageScale = appearance.interfaceScale * 1.2 ** actual.partition.default_zoom_level.x;
    assert.ok(Math.abs(pageScale - 1.4) < 1e-12, 'interface scale times zoom is Firefox\'s 140%');
    assert.equal(actual.webkit.webprefs.default_font_size, 16);
    assert.equal(actual.webkit.webprefs.default_fixed_font_size, 12);
    assert.deepEqual(actual.partition.per_host_zoom_levels, f.current.partition.per_host_zoom_levels);
    assert.deepEqual(actual.webkit.webprefs.fonts, {
        standard: { Zyyy: 'serif', Jpan: 'My Japanese Font' }, serif: { Zyyy: 'serif' },
        sansserif: { Zyyy: 'sans-serif' }, fixed: { Zyyy: 'monospace' },
    });
    assert.deepEqual(actual.browser.theme, f.current.browser.theme);
    assert.equal(launcher.match(/--ozone-platform-hint=auto/g).length, 3);
    assert.equal(launcher.match(/--force-device-scale-factor=1\.2(?=\s)/g).length, 3);
    assert.equal(launcher.match(/--enable-features=OverlayScrollbar:mode\/overlay/g).length, 3);
    assert.match(launcher, /mode\/overlay %U$/m);
    assert.match(launcher, /mode\/overlay --incognito$/m);
});

test('the WhatsApp launcher starts Brave with the same flags', () => {
    // Arrange
    const file = new URL('../../linux/configs/applications/whatsapp.desktop', import.meta.url);

    // Act
    const args = fs.readFileSync(file, 'utf8').match(/^Exec=(.*)$/m)[1].split(' ');

    // Assert
    assert.deepEqual(args.slice(1, -1), LAUNCHER_FLAGS);
    assert.equal(args.at(-1), '--app=https://web.whatsapp.com/');
});

test('Brave setup applies the captured toggles, Google search and Local State, keeping what the browser wrote', t => {
    // Arrange
    const f = fixture(t);
    const stateFile = path.join(f.options.configHome, 'BraveSoftware/Brave-Browser/Local State');

    // Act
    configureBrave(f.options);
    const prefs = JSON.parse(fs.readFileSync(f.preferences, 'utf8'));
    const state = JSON.parse(fs.readFileSync(stateFile, 'utf8'));

    // Assert
    assert.equal(prefs.brave.ai_chat.show_toolbar_button, false);
    assert.equal(prefs.brave.rewards.show_brave_rewards_button_in_location_bar, false);
    assert.equal(prefs.brave.wallet.show_wallet_icon_on_toolbar, false);
    assert.equal(prefs.omnibox.prevent_url_elisions, true);
    assert.equal(prefs.browser.custom_chrome_frame, false);
    assert.equal(prefs.default_search_provider_data.template_url_data.short_name, 'Google');
    assert.equal(prefs.default_search_provider_data.template_url_data.prepopulate_id, 1);
    assert.equal(prefs.default_search_provider_data.template_url_data.prefetch_likely_navigations, false);
    assert.equal(prefs.brave.default_private_search_provider_data.short_name, 'Google');
    assert.equal(prefs.brave.default_private_search_provider_data.prefetch_likely_navigations, false);
    assert.equal(prefs.net.network_prediction_options, 2);
    assert.equal('synced_guid' in prefs.default_search_provider_data.template_url_data, false, 'no identity copied from the source profile');
    assert.equal(state.background_mode.enabled, false);
    assert.equal(state.brave.p3a.enabled, false);
    assert.equal(state.performance_tuning.high_efficiency_mode.state, 2);
    assert.equal(state.user_experience_metrics.reporting_enabled, false);
    assert.deepEqual(state.brave.p3a.randomness_meta, { express: 4 }, 'sibling keys survive');
    assert.equal(state.profile.last_used, 'Profile 2');
});

test('withSettings sets dotted paths on a copy, merges objects and replaces arrays whole', () => {
    // Arrange: `engine` stands for a search dictionary the browser already wrote, ids included
    const current = { a: { keep: 1, list: [1, 2, 3] }, scalar: 'x', engine: { id: '4', short_name: 'Brave', urls: ['old'] } };

    // Act
    const next = withSettings(current, {
        'a.list': [9], 'a.b.c': true, 'scalar.now': 'object',
        engine: { short_name: 'Google', urls: ['new'] },
    });

    // Assert
    assert.deepEqual(next, {
        a: { keep: 1, list: [9], b: { c: true } }, scalar: { now: 'object' },
        engine: { id: '4', short_name: 'Google', urls: ['new'] },
    });
    assert.deepEqual(current.engine, { id: '4', short_name: 'Brave', urls: ['old'] }, 'the input is not mutated');
});

test('every captured preference and Local State key is a dotted path with a JSON value', () => {
    for (const [key, value] of [...Object.entries(PREFERENCES), ...Object.entries(LOCAL_STATE)]) {
        assert.match(key, /^[a-z0-9_-]+(\.[a-z0-9_-]+)+$/i, key);
        assert.notEqual(value, undefined, key);
    }
});

for (const status of [0, 2, null]) {
    test(`Brave profile remains untouched when process check returns ${status}`, t => {
        // Arrange
        const f = fixture(t, status);
        const before = fs.readFileSync(f.preferences, 'utf8');

        // Act
        configureBrave(f.options);

        // Assert
        assert.equal(fs.readFileSync(f.preferences, 'utf8'), before);
        assert.deepEqual(fs.readdirSync(f.profile), ['Preferences']);
    });
}

