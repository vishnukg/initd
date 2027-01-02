// The bar's pure presentation logic, extracted from shell.qml and AudioMenu.qml
// so it is reachable from `node --test`. Glyphs stay as \u escapes: they are
// Private Use Area code points that editors and terminals silently drop.
import { test } from 'node:test';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
import {
    clockMinutes, isNight, weatherIcon, weatherCelsius, weatherColor,
    loadColor, deviceKind, kindRank, KIND_ORDER,
    cpuTimes, cpuPercent, memoryUsage, batteryPercent,
    bluetoothDeviceIcon, compareBluetoothDevices, trayRole, backlightPercent,
    isInternalOutput, externalBrightness, switcherOrder, switcherStep,
    diskUsage, formatGiB,
} from '../../linux/configs/quickshell/bar-logic.mjs';
import * as BarLogic from '../../linux/configs/quickshell/bar-logic.mjs';

const THUNDER = '\u{f0593}', THUNDER_WET = '\u{f067e}', ICE = '\u{f0592}', FOG = '\u{f0591}';
const MIST = '\u{f0f30}', SLEET = '\u{f067f}', BLIZZARD = '\u{f0f36}', SNOW = '\u{f0598}';
const SNOW_PATCHY = '\u{f0f35}', RAIN_HEAVY = '\u{f0596}', RAIN = '\u{f0597}';
const RAIN_PATCHY = '\u{f0f33}', PARTLY_DAY = '\u{f0595}', PARTLY_NIGHT = '\u{f0f31}';
const CLOUD = '\u{f0590}', SUN = '\u{f0599}', MOON = '\u{f0594}', UNKNOWN = '\u{f0f2f}';

for (const { name, condition, night = false, expected } of [
    // The severity order is the specification. Each case below is a pair that
    // an out-of-order test chain would resolve to the wrong glyph.
    { name: 'freezing fog is fog, not sleet', condition: 'Freezing fog', expected: FOG },
    { name: 'plain sleet is sleet', condition: 'Light sleet showers', expected: SLEET },
    { name: 'freezing drizzle is sleet, not rain', condition: 'Patchy freezing drizzle possible', expected: SLEET },
    { name: 'thunder with rain outranks rain', condition: 'Moderate or heavy rain with thunder', expected: THUNDER_WET },
    { name: 'thunder with snow outranks snow', condition: 'Patchy light snow with thunder', expected: THUNDER_WET },
    { name: 'dry thunder has its own glyph', condition: 'Thundery outbreaks possible', expected: THUNDER },
    { name: 'ice pellets outrank rain showers', condition: 'Light showers of ice pellets', expected: ICE },
    { name: 'hail is ice', condition: 'Hail', expected: ICE },
    { name: 'blizzard outranks snow', condition: 'Blizzard', expected: BLIZZARD },
    { name: 'heavy snow outranks snow', condition: 'Heavy snow', expected: BLIZZARD },
    { name: 'patchy snow is distinguished', condition: 'Patchy light snow', expected: SNOW_PATCHY },
    { name: 'plain snow', condition: 'Light snow', expected: SNOW },
    { name: 'torrential rain outranks rain', condition: 'Torrential rain shower', expected: RAIN_HEAVY },
    { name: 'patchy rain is distinguished', condition: 'Patchy light rain', expected: RAIN_PATCHY },
    { name: 'drizzle counts as rain', condition: 'Light drizzle', expected: RAIN },
    { name: 'mist is not fog', condition: 'Mist', expected: MIST },
    { name: 'haze is mist', condition: 'Haze', expected: MIST },
    { name: 'overcast is cloud', condition: 'Overcast', expected: CLOUD },
    { name: 'sunny is never a moon', condition: 'Sunny', night: true, expected: SUN },
    { name: 'clear by day is a sun', condition: 'Clear', expected: SUN },
    { name: 'clear by night is a moon', condition: 'Clear', night: true, expected: MOON },
    { name: 'partly cloudy by day', condition: 'Partly cloudy', expected: PARTLY_DAY },
    { name: 'partly cloudy by night', condition: 'Partly cloudy', night: true, expected: PARTLY_NIGHT },
    // wttr.in can fail or return a name this vocabulary does not cover.
    { name: 'an unknown condition falls back', condition: 'Dust whirls', expected: UNKNOWN },
    { name: 'an empty condition falls back', condition: '', expected: UNKNOWN },
    { name: 'a missing condition falls back', condition: undefined, expected: UNKNOWN },
]) {
    test(`weather icon: ${name}`, () => {
        // Arrange
        const reading = condition;

        // Act
        const glyph = weatherIcon(reading, night);

        // Assert
        assert.equal(glyph, expected);
    });
}

for (const { name, temperature, expected } of [
    { name: 'Celsius is read as-is', temperature: '+18°C', expected: 18 },
    { name: 'a negative reading keeps its sign', temperature: '-3°C', expected: -3 },
    { name: 'Fahrenheit is converted', temperature: '72°F', expected: (72 - 32) * 5 / 9 },
    { name: 'freezing Fahrenheit is zero Celsius', temperature: '32°F', expected: 0 },
    { name: 'a fractional reading survives', temperature: '18.5°C', expected: 18.5 },
    { name: 'a reading with no number is unusable', temperature: 'n/a', expected: NaN },
    { name: 'an empty reading is unusable', temperature: '', expected: NaN },
]) {
    test(`weather temperature: ${name}`, () => {
        // Arrange
        const reading = temperature;

        // Act
        const celsius = weatherCelsius(reading);

        // Assert
        assert.deepEqual(celsius, expected);
    });
}

const NEUTRAL = '#f0f2f7';
for (const { name, celsius, expected } of [
    // The mild band is flat on purpose: colour means state, not decoration.
    { name: 'the cold edge of mild is flat', celsius: 12, expected: NEUTRAL },
    { name: 'the warm edge of mild is flat', celsius: 25, expected: NEUTRAL },
    { name: 'just below mild is cool', celsius: 11.9, expected: '#8fd8e8' },
    { name: 'just above mild is warm', celsius: 25.1, expected: '#e8b87a' },
    { name: 'freezing is the deepest blue', celsius: 0, expected: '#6fa8e0' },
    { name: 'below freezing stays the deepest blue', celsius: -40, expected: '#6fa8e0' },
    { name: 'cold', celsius: 5.9, expected: '#8cc8f2' },
    { name: 'hot', celsius: 34.9, expected: '#e89a8f' },
    { name: 'the top of the ramp is red', celsius: 35, expected: '#e0788a' },
    { name: 'an unreadable temperature is flat', celsius: NaN, expected: NEUTRAL },
]) {
    test(`weather colour: ${name}`, () => {
        // Arrange
        const reading = celsius;

        // Act
        const colour = weatherColor(reading);

        // Assert
        assert.equal(colour, expected);
    });
}

for (const { name, reading, expected } of [
    { name: 'idle is flat', reading: '0', expected: NEUTRAL },
    { name: 'below the amber threshold is flat', reading: '69', expected: NEUTRAL },
    { name: 'the amber threshold is inclusive', reading: '70', expected: '#e8b87a' },
    { name: 'below the red threshold stays amber', reading: '89', expected: '#e8b87a' },
    { name: 'the red threshold is inclusive', reading: '90', expected: '#e0788a' },
    { name: 'a percent suffix is tolerated', reading: '95%', expected: '#e0788a' },
    { name: 'an unreadable value is flat', reading: '--%', expected: NEUTRAL },
]) {
    test(`load colour: ${name}`, () => {
        // Arrange
        const value = reading;

        // Act
        const colour = loadColor(value);

        // Assert
        assert.equal(colour, expected);
    });
}

for (const { name, value, expected } of [
    { name: 'a 24-hour time', value: '06:12:00', expected: 372 },
    { name: 'a morning 12-hour time', value: '06:12:00 AM', expected: 372 },
    { name: 'an afternoon 12-hour time', value: '07:05:00 PM', expected: 1145 },
    { name: 'midnight in 12-hour form is zero', value: '12:00:00 AM', expected: 0 },
    { name: 'noon in 12-hour form is not midnight', value: '12:00:00 PM', expected: 720 },
    { name: 'an unparseable time is rejected', value: 'unknown', expected: -1 },
    { name: 'an empty time is rejected', value: '', expected: -1 },
]) {
    test(`clock parsing: ${name}`, () => {
        // Arrange
        const text = value;

        // Act
        const minutes = clockMinutes(text);

        // Assert
        assert.equal(minutes, expected);
    });
}

for (const { name, minutes, expected } of [
    { name: 'before sunrise is night', minutes: 5 * 60, expected: true },
    { name: 'sunrise itself is day', minutes: 6 * 60 + 12, expected: false },
    { name: 'midday is day', minutes: 12 * 60, expected: false },
    { name: 'sunset itself is night', minutes: 19 * 60 + 5, expected: true },
    { name: 'after sunset is night', minutes: 23 * 60, expected: true },
]) {
    test(`day and night: ${name}`, () => {
        // Arrange
        const sunrise = '06:12:00';
        const sunset = '19:05:00';

        // Act
        const night = isNight(sunrise, sunset, minutes);

        // Assert
        assert.equal(night, expected);
    });
}

test('an unusable sunrise or sunset is treated as daytime', () => {
    // Arrange
    // wttr.in was unreachable, so the day/night variants have nothing to go on:
    // a sun is the safer default, since a moon at noon reads as broken.
    const midnight = 0;

    // Act
    const missingBoth = isNight('', '', midnight);
    const missingSunset = isNight('06:12:00', '', midnight);
    const missingSunrise = isNight('', '19:05:00', midnight);

    // Assert
    assert.equal(missingBoth, false);
    assert.equal(missingSunset, false);
    assert.equal(missingSunrise, false);
});

for (const { name, node, expected } of [
    // HDMI and USB endpoints are ALSA devices too, so each of these would come
    // back as "Built-in" if the generic alsa_ test ran before them.
    { name: 'an HDMI sink is not built-in', node: 'alsa_output.pci-0000_00_1f.3.HiFi__HDMI1__sink', expected: 'HDMI' },
    { name: 'a DisplayPort sink is HDMI', node: 'alsa_output.pci-0000_00_1f.3.HiFi__displayport1__sink', expected: 'HDMI' },
    { name: 'a USB headset is not built-in', node: 'alsa_output.usb-Generic_Headset-00.analog-stereo', expected: 'USB' },
    { name: 'the laptop speaker is built-in', node: 'alsa_output.pci-0000_00_1f.3.HiFi__Speaker__sink', expected: 'Built-in' },
    { name: 'a paired headset is Bluetooth', node: 'bluez_output.AA_BB_CC_DD_EE_FF.1', expected: 'Bluetooth' },
    // Bluetooth and AirPlay are checked first, so a name carrying both tokens
    // resolves by connection type rather than by transport.
    { name: 'a Bluetooth name mentioning USB is still Bluetooth', node: 'bluez_output.usb_headset', expected: 'Bluetooth' },
    { name: 'an AirPlay target is AirPlay', node: 'raop_output.Apple-TV.local', expected: 'AirPlay' },
    { name: 'a filter chain is virtual', node: 'effect_input.eq6', expected: 'Virtual' },
    { name: 'an unnamed node is virtual', node: '', expected: 'Virtual' },
    { name: 'a missing name is virtual', node: undefined, expected: 'Virtual' },
    { name: 'classification ignores case', node: 'ALSA_OUTPUT.USB-Headset', expected: 'USB' },
]) {
    test(`device kind: ${name}`, () => {
        // Arrange
        const nodeName = node;

        // Act
        const kind = deviceKind(nodeName);

        // Assert
        assert.equal(kind, expected);
    });
}

test('endpoints are ranked so the built-in speaker keeps a stable position', () => {
    // Arrange
    // Rank order is what stops rows jumping around as devices come and go.
    const names = [
        'raop_output.Apple-TV.local',
        'alsa_output.pci-0000_00_1f.3.HiFi__HDMI1__sink',
        'effect_input.eq6',
        'alsa_output.pci-0000_00_1f.3.HiFi__Speaker__sink',
        'bluez_output.AA_BB_CC_DD_EE_FF.1',
        'alsa_output.usb-Generic_Headset-00.analog-stereo',
    ];

    // Act
    const ordered = [...names].sort((a, b) => kindRank(a) - kindRank(b)).map(deviceKind);

    // Assert
    assert.deepEqual(ordered, KIND_ORDER);
    assert.deepEqual(KIND_ORDER, ['Built-in', 'USB', 'HDMI', 'Bluetooth', 'AirPlay', 'Virtual']);
});

test('every BarLogic call site in the QML resolves to an export', () => {
    // Arrange
    // QML resolves these at call time: a renamed export fails as an undefined
    // call in Quickshell's log, not as an error anyone sees on the bar. Nothing
    // else in this suite reaches the QML side of the boundary.
    const shell = fileURLToPath(new URL('../../linux/configs/quickshell', import.meta.url));
    const exported = new Set(Object.keys(BarLogic));
    const consumers = fs.readdirSync(shell).filter(name => name.endsWith('.qml'));

    // Act
    const called = consumers.flatMap(name => {
        const source = fs.readFileSync(path.join(shell, name), 'utf8');
        return [...source.matchAll(/BarLogic\.(\w+)/g)].map(match => ({ file: name, symbol: match[1] }));
    });

    // Assert
    assert.ok(called.length > 0, 'the QML still calls into bar-logic.mjs');
    for (const { file, symbol } of called) {
        assert.ok(exported.has(symbol), `${file} calls BarLogic.${symbol}, which bar-logic.mjs does not export`);
    }
});

// Real /proc/stat and /proc/meminfo layouts from this Fedora machine, trimmed.
const STAT = 'cpu  13820 2 7717 287861 37835 1791 476 0 0 0\ncpu0 1700 0 960 36000 4700 220 60 0 0 0\nintr 123 0\n';
const MEMINFO = 'MemTotal:       15924724 kB\nMemFree:         9667244 kB\nMemAvailable:   12203464 kB\nBuffers:            4096 kB\n';

test('cpu times read the aggregate line and count iowait as idle', () => {
    // Arrange
    const stat = STAT;

    // Act
    const times = cpuTimes(stat);

    // Assert
    // total = user..steal; busy = total - idle - iowait.
    assert.deepEqual(times, { busy: 13820 + 2 + 7717 + 1791 + 476, total: 349502 });
});

test('cpu times ignore guest columns, which are already inside user and nice', () => {
    // Arrange
    const withGuest = 'cpu  100 0 100 700 100 0 0 0 50 50\n';

    // Act
    const times = cpuTimes(withGuest);

    // Assert
    assert.deepEqual(times, { busy: 200, total: 1000 });
});

for (const { name, stat } of [
    { name: 'empty input', stat: '' },
    { name: 'missing input', stat: undefined },
    { name: 'only per-core lines', stat: 'cpu0 1 2 3 4 5 6 7 8\n' },
    { name: 'a truncated aggregate line', stat: 'cpu  1 2 3\n' },
]) {
    test(`cpu times reject ${name}`, () => {
        // Act
        const times = cpuTimes(stat);

        // Assert
        assert.equal(times, null);
    });
}

test('cpu percent is the busy share of the interval between two readings', () => {
    // Arrange
    const previous = { busy: 1000, total: 10000 };
    const current = { busy: 1250, total: 11000 };

    // Act
    const percent = cpuPercent(previous, current);

    // Assert
    assert.equal(percent, 25);
});

for (const { name, previous, current } of [
    { name: 'there is no earlier reading', previous: null, current: { busy: 1, total: 2 } },
    { name: 'the counters did not move', previous: { busy: 5, total: 10 }, current: { busy: 5, total: 10 } },
    { name: 'the counters went backwards', previous: { busy: 5, total: 10 }, current: { busy: 1, total: 4 } },
]) {
    test(`cpu percent is unknown when ${name}`, () => {
        // Act
        const percent = cpuPercent(previous, current);

        // Assert
        assert.ok(Number.isNaN(percent));
    });
}

test('cpu percent clamps a busy delta that outruns the total', () => {
    // Arrange
    const previous = { busy: 0, total: 0 };
    const current = { busy: 120, total: 100 };

    // Act
    const percent = cpuPercent(previous, current);

    // Assert
    assert.equal(percent, 100);
});

test('without a GPUReclaim line, memory usage is total minus MemAvailable, as free reports it', () => {
    // Arrange
    const meminfo = MEMINFO;

    // Act
    const usage = memoryUsage(meminfo);

    // Assert
    assert.equal(usage.percent, 23);
    assert.equal(usage.usedGiB.toFixed(1), '3.5');
    assert.equal(usage.availableGiB.toFixed(1), '11.6');
    assert.equal(usage.totalGiB.toFixed(1), '15.2');
});

test('the GPU driver buffer pool counts as available, not used', () => {
    // Arrange
    // Figures from this machine: free said 4.3 GB used, ~1.8 GB of it the
    // xe driver's reclaimable pool.
    const meminfo = 'MemTotal:       15924724 kB\nMemAvailable:   11517000 kB\n'
        + 'GPUActive:        544360 kB\nGPUReclaim:      1891132 kB\n';

    // Act
    const usage = memoryUsage(meminfo);

    // Assert
    assert.equal(usage.usedGiB.toFixed(1), '2.4');
    assert.equal(usage.availableGiB.toFixed(1), '12.8');
    assert.equal(usage.percent, 16);
});

test('available memory never exceeds the total', () => {
    // Arrange
    const meminfo = 'MemTotal: 1000 kB\nMemAvailable: 900 kB\nGPUReclaim: 500 kB\n';

    // Act
    const usage = memoryUsage(meminfo);

    // Assert
    assert.equal(usage.availableGiB, 1000 / 1048576);
    assert.equal(usage.usedGiB, 0);
    assert.equal(usage.percent, 0);
});

for (const { name, meminfo } of [
    { name: 'empty input', meminfo: '' },
    { name: 'no MemAvailable', meminfo: 'MemTotal: 100 kB\nMemFree: 50 kB\n' },
    { name: 'a zero total', meminfo: 'MemTotal: 0 kB\nMemAvailable: 0 kB\n' },
]) {
    test(`memory usage rejects ${name}`, () => {
        // Act
        const usage = memoryUsage(meminfo);

        // Assert
        assert.equal(usage, null);
    });
}

for (const { name, value, expected } of [
    { name: 'a 0-1 fraction', value: 0.85, expected: 85 },
    { name: 'a full fraction', value: 1, expected: 100 },
    { name: 'an empty fraction', value: 0, expected: 0 },
    { name: 'a 0-100 percentage', value: 64, expected: 64 },
    { name: 'an out-of-range percentage', value: 140, expected: 100 },
]) {
    test(`bluetooth battery accepts ${name}`, () => {
        // Act
        const percent = batteryPercent(value);

        // Assert
        assert.equal(percent, expected);
    });
}

for (const value of [-1, NaN, undefined, 'full']) {
    test(`bluetooth battery rejects ${String(value)}`, () => {
        // Act
        const percent = batteryPercent(value);

        // Assert
        assert.ok(Number.isNaN(percent));
    });
}

for (const { icon, expected } of [
    { icon: 'input-keyboard', expected: '\u{f030c}' },
    { icon: 'input-mouse', expected: '\u{f037d}' },
    { icon: 'input-tablet', expected: '\u{f037d}' },
    { icon: 'input-gaming', expected: '\u{f0297}' },
    { icon: 'audio-headset', expected: '\u{f02cb}' },
    { icon: 'audio-headphones', expected: '\u{f02cb}' },
    { icon: 'audio-card', expected: '\u{f04c3}' },
    { icon: 'phone', expected: '\u{f011c}' },
    { icon: 'computer', expected: '\u{f0322}' },
    { icon: '', expected: '\u{f00af}' },
    { icon: undefined, expected: '\u{f00af}' },
]) {
    test(`bluetooth device icon: ${icon || 'none'}`, () => {
        // Act
        const glyph = bluetoothDeviceIcon(icon);

        // Assert
        assert.equal(glyph, expected);
    });
}

test('bluetooth devices list the connected ones first, then by name', () => {
    // Arrange
    const devices = [
        { name: 'Slim X1 Keyboard', connected: false },
        { name: 'MX Anywhere 3S', connected: true },
        { name: 'AirPods', connected: false },
    ];

    // Act
    const ordered = [...devices].sort(compareBluetoothDevices).map(device => device.name);

    // Assert
    assert.deepEqual(ordered, ['MX Anywhere 3S', 'AirPods', 'Slim X1 Keyboard']);
});

for (const { name, id, title, expected } of [
    { name: 'nm-applet by id', id: 'nm-applet', title: '', expected: 'network' },
    { name: 'nm-applet by title', id: 'org.kde.StatusNotifierItem-1', title: 'NetworkManager Applet', expected: 'network' },
    { name: 'blueman-tray', id: 'blueman', title: 'blueman-tray', expected: 'bluetooth' },
    { name: '1Password', id: '1password', title: '1Password', expected: 'other' },
    { name: 'an item with neither field', id: undefined, title: undefined, expected: 'other' },
]) {
    test(`tray role: ${name}`, () => {
        // Act
        const role = trayRole(id, title);

        // Assert
        assert.equal(role, expected);
    });
}

for (const { name, brightness, max, expected } of [
    { name: 'this panel at 45%, as brightnessctl reports it', brightness: '86401\n', max: '192000\n', expected: 45 },
    { name: 'full', brightness: '192000', max: '192000', expected: 100 },
    { name: 'off', brightness: '0', max: '192000', expected: 0 },
    { name: 'a value past max, clamped', brightness: '200000', max: '192000', expected: 100 },
]) {
    test(`backlight percent: ${name}`, () => {
        // Act
        const percent = backlightPercent(brightness, max);

        // Assert
        assert.equal(percent, expected);
    });
}

for (const { name, brightness, max } of [
    { name: 'an unread brightness', brightness: '', max: '192000' },
    { name: 'a zero max', brightness: '10', max: '0' },
    { name: 'an unread max', brightness: '10', max: undefined },
    { name: 'a negative brightness', brightness: '-5', max: '100' },
]) {
    test(`backlight percent is unknown for ${name}`, () => {
        // Act
        const percent = backlightPercent(brightness, max);

        // Assert
        assert.ok(Number.isNaN(percent));
    });
}

for (const { name, output, internal } of [
    { name: 'the laptop panel', output: 'eDP-1', internal: true },
    { name: 'an older LVDS panel', output: 'LVDS-1', internal: true },
    { name: 'no focused monitor yet', output: '', internal: true },
    { name: 'the Dell over USB-C', output: 'DP-1', internal: false },
    { name: 'an HDMI monitor', output: 'HDMI-A-1', internal: false },
]) {
    test(`brightness source for ${name} is ${internal ? 'the backlight' : 'DDC'}`, () => {
        // Act
        const isPanel = isInternalOutput(output);

        // Assert
        assert.equal(isPanel, internal);
    });
}

test('an external level published for the focused monitor is read as a percent', () => {
    // Arrange: what brightness.sh writes to $XDG_RUNTIME_DIR/initd-brightness/level
    const published = 'DP-1 66\n';

    // Act
    const percent = externalBrightness(published, 'DP-1');

    // Assert
    assert.equal(percent, 66);
});

for (const { name, text, output } of [
    { name: 'a level left by the other monitor', text: 'DP-1 66\n', output: 'DP-2' },
    { name: 'no file yet', text: '', output: 'DP-1' },
    { name: 'a half-written line', text: 'DP-1\n', output: 'DP-1' },
    { name: 'a value past 100', text: 'DP-1 140\n', output: 'DP-1' },
    { name: 'a non-number', text: 'DP-1 lots\n', output: 'DP-1' },
]) {
    test(`external level is unknown for ${name}`, () => {
        // Act
        const percent = externalBrightness(text, output);

        // Assert
        assert.ok(Number.isNaN(percent));
    });
}

// Real `df -P -B1 /` from this machine: a LUKS-wrapped btrfs volume.
const DF = 'Filesystem 1-blocks Used Available Capacity Mounted on\n'
    + '/dev/mapper/luks-b2d6 509315383296 23384498176 485564669952 5% /\n';

test('disk usage reads free space and df-style capacity', () => {
    // Act
    const usage = diskUsage(DF);

    // Assert
    assert.equal(usage.availableGiB.toFixed(1), '452.2');
    assert.equal(usage.totalGiB.toFixed(1), '474.3');
    assert.equal(usage.percent, 5);
});

test('disk capacity divides by used + available, not size, like df on btrfs', () => {
    // Arrange
    // size 1000 but used + available only 800: df reports 50%, not 40%.
    const dfOutput = 'Filesystem 1-blocks Used Available Capacity Mounted on\nx 1000 400 400 50% /\n';

    // Act
    const usage = diskUsage(dfOutput);

    // Assert
    assert.equal(usage.percent, 50);
});

for (const { name, dfOutput } of [
    { name: 'empty output', dfOutput: '' },
    { name: 'a header only', dfOutput: 'Filesystem 1-blocks Used Available Capacity Mounted on\n' },
    { name: 'a truncated row', dfOutput: 'Filesystem\nx 1000 400\n' },
    { name: 'a zero size', dfOutput: 'Filesystem\nx 0 0 0 0% /\n' },
]) {
    test(`disk usage rejects ${name}`, () => {
        // Act
        const usage = diskUsage(dfOutput);

        // Assert
        assert.equal(usage, null);
    });
}

for (const { gib, expected } of [
    { gib: 452.2, expected: '452G' },
    { gib: 9.46, expected: '9.5G' },
    { gib: 0.4, expected: '0.4G' },
    { gib: 2048, expected: '2.0T' },
    { gib: NaN, expected: '--' },
]) {
    test(`free space formats ${gib} GiB as ${expected}`, () => {
        // Act
        const text = formatGiB(gib);

        // Assert
        assert.equal(text, expected);
    });
}

test('fraction turns a bar readout into a clamped 0..1 value', () => {
    assert.equal(BarLogic.fraction('42%'), 0.42);
    assert.equal(BarLogic.fraction('100%'), 1);
    assert.equal(BarLogic.fraction('130%'), 1);
    assert.equal(BarLogic.fraction('--%'), 0);
    assert.equal(BarLogic.fraction(''), 0);
});

test('bar-logic.mjs avoids syntax the QML JavaScript engine rejects', () => {
    // Node accepts these, so every other test here passes, but Quickshell's
    // V4 engine refuses the module and the whole bar fails to load. An
    // optional catch binding (`catch {`) took the bar down once already.
    // Arrange
    const source = fs.readFileSync(fileURLToPath(new URL(
        '../../linux/configs/quickshell/bar-logic.mjs', import.meta.url)), 'utf8');
    // Act / Assert
    assert.doesNotMatch(source, /\bcatch\s*\{/, 'use `catch (error) {`');
});

test('the switcher lists mapped windows most recently used first, with the active one pinned', () => {
    // Arrange: history says kitty (0) then Brave (1) then Files (2), but the
    // active window is Brave -- its history ID has not caught up yet.
    const kitty = { lastIpcObject: { address: '0x1', focusHistoryID: 0, mapped: true, hidden: false } };
    const brave = { lastIpcObject: { address: '0x2', focusHistoryID: 1, mapped: true, hidden: false } };
    const files = { lastIpcObject: { address: '0x3', focusHistoryID: 2, mapped: true, hidden: false } };
    const unmapped = { lastIpcObject: { address: '0x4', focusHistoryID: 3, mapped: false, hidden: false } };
    const hidden = { lastIpcObject: { address: '0x5', focusHistoryID: 4, mapped: true, hidden: true } };
    const noIpc = { lastIpcObject: null };

    // Act
    const order = switcherOrder([files, hidden, noIpc, kitty, unmapped, brave], brave);

    // Assert
    assert.deepEqual(order, [brave, kitty, files]);
});

test('the switcher selection wraps in both directions', () => {
    assert.equal(switcherStep(1, 1, 3), 2);
    assert.equal(switcherStep(2, 1, 3), 0);
    assert.equal(switcherStep(0, -1, 3), 2);
    assert.equal(switcherStep(5, 1, 0), 0);
});

test('bannerTimeout defaults to 3 s, clamps requests to 2-8 s, and pins critical', () => {
    assert.equal(BarLogic.bannerTimeout(-1, false), 3000);
    assert.equal(BarLogic.bannerTimeout(0, false), 3000);
    assert.equal(BarLogic.bannerTimeout(undefined, false), 3000);
    assert.equal(BarLogic.bannerTimeout(1000, false), 2000);
    assert.equal(BarLogic.bannerTimeout(5000, false), 5000);
    assert.equal(BarLogic.bannerTimeout(600000, false), 8000);
    assert.equal(BarLogic.bannerTimeout(8000, true), 0);
});

for (const [name, [critical, transient, doNotDisturb, centerOpen], route] of [
    ['normal: banner and history', [false, false, false, false], { banner: true, keep: true }],
    ['normal, Do Not Disturb: history only', [false, false, true, false], { banner: false, keep: true }],
    ['normal, center open: listed there', [false, false, false, true], { banner: false, keep: true }],
    ['transient: banner', [false, true, false, false], { banner: true, keep: true }],
    ['transient, Do Not Disturb: dropped, nobody would see it', [false, true, true, false], { banner: false, keep: false }],
    ['transient, center open: listed there', [false, true, true, true], { banner: false, keep: true }],
    ['critical: banner whatever is on', [true, false, true, true], { banner: true, keep: true }],
]) {
    test(`notificationRoute, ${name}`, () => {
        assert.deepEqual(BarLogic.notificationRoute(critical, transient, doNotDisturb, centerOpen), route);
    });
}

test('trimBanners drops the oldest, and critical ones only for other critical ones', () => {
    // Arrange: upper case is critical.
    const isCritical = name => name === name.toUpperCase();
    // Act / Assert
    assert.deepEqual(BarLogic.trimBanners(['a', 'b'], 4, isCritical), ['a', 'b']);
    assert.deepEqual(BarLogic.trimBanners(['a', 'b', 'c', 'd', 'e'], 4, isCritical), ['b', 'c', 'd', 'e']);
    assert.deepEqual(BarLogic.trimBanners(['A', 'b', 'c', 'd', 'e'], 4, isCritical), ['A', 'c', 'd', 'e']);
    assert.deepEqual(BarLogic.trimBanners(['A', 'B', 'C', 'D', 'E'], 4, isCritical), ['B', 'C', 'D', 'E']);
});

test('wifiNetworkList dedupes by name and orders connected, saved, then signal', () => {
    // Arrange: "Home" broadcast by two access points; one hidden network.
    const networks = [
        { name: 'Cafe', known: false, connected: false, signalStrength: 0.9 },
        { name: 'Home', known: true, connected: false, signalStrength: 0.4 },
        { name: 'Home', known: true, connected: true, signalStrength: 0.3 },
        { name: 'Office', known: true, connected: false, signalStrength: 0.7 },
        { name: '', known: false, connected: false, signalStrength: 1 },
        { name: 'Weak', known: false, connected: false, signalStrength: 0.1 },
    ];
    // Act
    const list = BarLogic.wifiNetworkList(networks);
    // Assert
    assert.deepEqual(list.map((n) => n.name), ['Home', 'Office', 'Cafe', 'Weak']);
    assert.equal(list[0].connected, true);
    assert.deepEqual(BarLogic.wifiNetworkList(null), []);
});

test('signalFraction reads 0-1 and 0-100 alike and treats an unreadable signal as none', () => {
    assert.equal(BarLogic.signalFraction(0.6), 0.6);
    assert.equal(BarLogic.signalFraction(60), 0.6);
    assert.equal(BarLogic.signalFraction(1), 1);
    assert.equal(BarLogic.signalFraction(250), 1);
    assert.equal(BarLogic.signalFraction(-5), 0);
    assert.equal(BarLogic.signalFraction(undefined), 0);
});

for (const { image, expected } of [
    { image: 'postgres:16', expected: 'postgres:16' },
    { image: 'docker.io/library/redis:7-alpine', expected: 'redis:7-alpine' },
    { image: 'ghcr.io/org/service:latest@sha256:abcdef', expected: 'org/service:latest' },
    { image: 'localhost:5000/my-app:dev', expected: 'my-app:dev' },
    { image: '', expected: '' },
]) {
    test(`formatDockerImage shortens ${image || 'empty'}`, () => {
        assert.equal(BarLogic.formatDockerImage(image), expected);
    });
}

for (const { status, expected } of [
    { status: 'Up 2 hours (healthy)', expected: 'Up 2h  ·  healthy' },
    { status: 'Up 45 minutes', expected: 'Up 45m' },
    { status: 'Up About a minute', expected: 'Up 1m' },
    { status: 'Up About an hour', expected: 'Up 1h' },
    { status: 'Up Less than a second', expected: 'Up <1s' },
    { status: 'Up 3 days (health: starting)', expected: 'Up 3d  ·  health: starting' },
    { status: '', expected: '' },
]) {
    test(`formatDockerStatus compacts ${status || 'empty'}`, () => {
        assert.equal(BarLogic.formatDockerStatus(status), expected);
    });
}

test('parseDockerContainers parses tab-separated ps output and sorts by name', () => {
    // Arrange
    const output = [
        'aaa111\tredis\tdocker.io/library/redis:7\tUp 12 minutes',
        'bbb222\tapi\tghcr.io/acme/api:dev@sha256:1234\tUp 2 hours (healthy)',
        'malformed-line-without-tabs',
        '',
    ].join('\n');

    // Act
    const containers = BarLogic.parseDockerContainers(output);

    // Assert
    assert.deepEqual(containers, [
        {
            id: 'bbb222',
            name: 'api',
            image: 'ghcr.io/acme/api:dev@sha256:1234',
            shortImage: 'acme/api:dev',
            status: 'Up 2 hours (healthy)',
            compactStatus: 'Up 2h  ·  healthy',
        },
        {
            id: 'aaa111',
            name: 'redis',
            image: 'docker.io/library/redis:7',
            shortImage: 'redis:7',
            status: 'Up 12 minutes',
            compactStatus: 'Up 12m',
        },
    ]);
    assert.deepEqual(BarLogic.parseDockerContainers(''), []);
});

test('parseWeatherDetails splits wttr.in fields and rejects malformed output', () => {
    const parsed = BarLogic.parseWeatherDetails('Sydney | Partly cloudy | +22°C | +23°C | ↗15km/h | 60% | 0.0mm | 05:38:00 | 19:48:00');
    assert.deepEqual(parsed, {
        location: 'Sydney',
        condition: 'Partly cloudy',
        temp: '+22°C',
        feelsLike: '+23°C',
        wind: '↗15km/h',
        humidity: '60%',
        precip: '0.0mm',
        sunrise: '05:38:00',
        sunset: '19:48:00',
    });
    assert.equal(BarLogic.parseWeatherDetails(''), null);
    assert.equal(BarLogic.parseWeatherDetails('only|two'), null);
});

test('isoWeekNumber computes ISO-8601 week numbers', () => {
    assert.equal(BarLogic.isoWeekNumber(new Date(2026, 0, 1)), 1);
    assert.equal(BarLogic.isoWeekNumber(new Date(2026, 10, 28)), 48);
    assert.equal(BarLogic.isoWeekNumber(null), 0);
});

for (const { raw, expected } of [
    { raw: '12345.67 89012.34\n', expected: '3h 25m' },
    { raw: '90000.0 100.0', expected: '1d 1h' },
    { raw: '30.5 10.0', expected: '1m' },
    { raw: '', expected: '' },
]) {
    test(`formatUptime formats ${raw.trim() || 'empty'}`, () => {
        assert.equal(BarLogic.formatUptime(raw), expected);
    });
}

const TOP_OUTPUT = [
    'top - 15:20:01 up 2 days,  3:04,  1 user,  load average: 0.42, 0.51, 0.48',
    'Tasks: 412 total,   1 running, 411 sleeping,   0 stopped,   0 zombie',
    '',
    '    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND',
    '    303 me        20   0  900000  90000  40000 S  44.0   1.8   0:10.00 kitty',
    '    101 me        20   0 1200000 400000  90000 S   3.0   4.2   9:59.00 brave',
    '',
    'top - 15:20:02 up 2 days,  3:04,  1 user,  load average: 0.42, 0.51, 0.48',
    'Tasks: 412 total,   2 running, 410 sleeping,   0 stopped,   0 zombie',
    '',
    '    PID USER      PR  NI    VIRT    RES    SHR S  %CPU  %MEM     TIME+ COMMAND',
    '    101 me        20   0 1200000 400000  90000 R  99.9   4.2  10:00.00 brave',
    '    202 me        20   0   10000   5000   3000 R  12.0   0.1   0:00.10 top',
    '    404 me        20   0  800000  80000  40000 S   0.0   0.9   0:03.00 Web Content',
    '    303 me        20   0  900000  90000  40000 S   0.0   1.8   0:10.00 kitty',
    '',
].join('\n');

test('parseTop reads the last round only, skips top itself and keeps spaces in names', () => {
    // Act
    const rows = BarLogic.parseTop(TOP_OUTPUT);

    // Assert
    assert.deepEqual(rows, [
        { pid: 101, cpu: 99.9, mem: 4.2, name: 'brave' },
        { pid: 404, cpu: 0, mem: 0.9, name: 'Web Content' },
        { pid: 303, cpu: 0, mem: 1.8, name: 'kitty' },
    ]);
});

for (const { name, output } of [
    { name: 'no output', output: '' },
    { name: 'undefined', output: undefined },
    { name: 'a round without the process table', output: 'top - 15:20:01 up 2 days\nTasks: 1 total' },
    { name: 'a table without %MEM', output: 'top - 15:20:01 up\n PID %CPU COMMAND\n 1 2.0 systemd' },
]) {
    test(`parseTop returns nothing for ${name}`, () => {
        assert.deepEqual(BarLogic.parseTop(output), []);
    });
}

for (const { sortBy, limit, expected } of [
    { sortBy: 'cpu', limit: 6, expected: ['brave', 'kitty', 'Web Content'] },
    { sortBy: 'mem', limit: 2, expected: ['brave', 'kitty'] },
]) {
    test(`topProcesses ranks by ${sortBy}, breaks ties by the other and caps at ${limit}`, () => {
        // Arrange
        const rows = BarLogic.parseTop(TOP_OUTPUT);
        const before = rows.map(row => row.name);

        // Act
        const names = BarLogic.topProcesses(rows, sortBy, limit).map(row => row.name);

        // Assert
        assert.deepEqual(names, expected);
        assert.deepEqual(rows.map(row => row.name), before, 'the measured rows are not reordered');
    });
}

test('coreTimes reads each cpuN line and leaves the total out', () => {
    // Arrange
    const stat = [
        'cpu  300 0 100 1600 0 0 0 0 0 0',
        'cpu0 200 0 50 750 0 0 0 0 0 0',
        'cpu3 100 0 50 800 50 0 0 0 0 0',
        'intr 12345',
    ].join('\n');

    // Act
    const cores = BarLogic.coreTimes(stat);

    // Assert: cpu3's 50 jiffies of iowait are idle time, as for the total.
    assert.deepEqual(cores, [
        { id: 0, busy: 250, total: 1000 },
        { id: 3, busy: 150, total: 1000 },
    ]);
    assert.deepEqual(BarLogic.coreTimes(''), []);
});

test('coreHistory appends each core\'s load, newest last, and keeps only the capacity', () => {
    // Arrange
    const history = [{ id: 0, loads: [10, 20] }, { id: 1, loads: [30] }];
    const previous = [{ id: 0, busy: 100, total: 1000 }, { id: 1, busy: 0, total: 1000 }];
    const current = [{ id: 0, busy: 150, total: 1100 }, { id: 1, busy: 100, total: 1100 }];

    // Act
    const next = BarLogic.coreHistory(history, previous, current, 2);

    // Assert
    assert.deepEqual(next, [{ id: 0, loads: [20, 50] }, { id: 1, loads: [30, 100] }]);
});

test('coreHistory follows cores by number as they go offline and come back', () => {
    // Arrange
    const history = [{ id: 0, loads: [10] }, { id: 1, loads: [20] }, { id: 2, loads: [30] }];
    const previous = [{ id: 0, busy: 0, total: 100 }, { id: 2, busy: 0, total: 100 }];
    const current = [{ id: 2, busy: 25, total: 200 }, { id: 5, busy: 7, total: 90 }];

    // Act
    const next = BarLogic.coreHistory(history, previous, current, 20);

    // Assert: core 5 has no earlier reading, so it has no load yet.
    assert.deepEqual(next, [{ id: 2, loads: [30, 25] }, { id: 5, loads: [] }]);
});

for (const { text, expected } of [
    { text: '0-1\n', expected: [0, 1] },
    { text: '0-1,4,6-7', expected: [0, 1, 4, 6, 7] },
    { text: '3', expected: [3] },
    { text: '', expected: [] },
    { text: undefined, expected: [] },
]) {
    test(`cpuList reads ${JSON.stringify(text)}`, () => {
        assert.deepEqual(BarLogic.cpuList(text), expected);
    });
}

test('coreLabel marks performance and efficiency cores, and neither where all are alike', () => {
    assert.equal(BarLogic.coreLabel(1, [0, 1]), 'P1');
    assert.equal(BarLogic.coreLabel(2, [0, 1]), 'E2');
    assert.equal(BarLogic.coreLabel(2, []), '2');
});

test('graphPoints puts the newest load on the right edge and 100% at the top', () => {
    // Act
    const points = BarLogic.graphPoints([0, 50, 100], 5, 40, 20);

    // Assert
    assert.deepEqual(points, [{ x: 20, y: 20 }, { x: 30, y: 10 }, { x: 40, y: 0 }]);
    assert.deepEqual(BarLogic.graphPoints([], 5, 40, 20), []);
});

test('filterApplications skips noDisplay, dedupes by id, sorts when empty and ranks fuzzy matches', () => {
    const apps = [
        { id: 'kitty', name: 'kitty', genericName: 'Terminal emulator', keywords: ['shell', 'console'] },
        { id: 'kitty', name: 'kitty', genericName: 'Duplicate' },
        { id: 'hidden', name: 'Hidden Helper', noDisplay: true },
        { id: 'brave', name: 'Brave Web Browser', genericName: 'Web Browser', keywords: ['internet'] },
        { id: 'firefox', name: 'Firefox', genericName: 'Web Browser', comment: 'Browse the web' },
        { id: 'files', name: 'Files', genericName: 'File Manager' },
    ];

    // Empty query: alphabetical, no hidden, no duplicates.
    assert.deepEqual(
        BarLogic.filterApplications(apps, '', 10).map(a => a.id),
        ['brave', 'files', 'firefox', 'kitty'],
    );

    // Prefix outranks generic/comment matches.
    assert.deepEqual(
        BarLogic.filterApplications(apps, 'fire', 10).map(a => a.id),
        ['firefox'],
    );

    // Fuzzy subsequence ("fx" -> Firefox) and keyword match ("shell" -> kitty).
    assert.deepEqual(
        BarLogic.filterApplications(apps, 'fx', 10).map(a => a.id),
        ['firefox'],
    );
    assert.deepEqual(
        BarLogic.filterApplications(apps, 'shell', 10).map(a => a.id),
        ['kitty'],
    );

    // Limit is respected.
    assert.equal(BarLogic.filterApplications(apps, '', 2).length, 2);
});

test('clampGlassIntensity clamps 0..1 and falls back on invalid inputs', () => {
    assert.equal(BarLogic.clampGlassIntensity(0), 0);
    assert.equal(BarLogic.clampGlassIntensity(0.6), 0.6);
    assert.equal(BarLogic.clampGlassIntensity(1.5), 1);
    assert.equal(BarLogic.clampGlassIntensity(-0.2), 0);
    assert.equal(BarLogic.clampGlassIntensity('bad'), BarLogic.GLASS_DEFAULT_INTENSITY);
    assert.equal(BarLogic.clampGlassIntensity(NaN), BarLogic.GLASS_DEFAULT_INTENSITY);
});

test('parseGlassState reads JSON safely and falls back to the Liquid default', () => {
    assert.equal(BarLogic.parseGlassState('{"intensity": 0.85}'), 0.85);
    assert.equal(BarLogic.parseGlassState('{"intensity": 2.0}'), 1);
    assert.equal(BarLogic.parseGlassState(''), BarLogic.GLASS_DEFAULT_INTENSITY);
    assert.equal(BarLogic.parseGlassState('{bad'), BarLogic.GLASS_DEFAULT_INTENSITY);
    assert.equal(BarLogic.parseGlassState('{"intensity": "high"}'), BarLogic.GLASS_DEFAULT_INTENSITY);
});

test('glassLabel names the four macOS 27 Liquid Glass tiers', () => {
    assert.equal(BarLogic.glassLabel(0.0), 'Frosted');
    assert.equal(BarLogic.glassLabel(0.35), 'Balanced');
    assert.equal(BarLogic.glassLabel(0.60), 'Liquid');
    assert.equal(BarLogic.glassLabel(0.95), 'Crystal');
});

test('colorWithAlpha formats #aarrggbb for both 6-digit and 8-digit hex inputs', () => {
    assert.equal(BarLogic.colorWithAlpha('#ffffff', 0.5), '#80ffffff');
    assert.equal(BarLogic.colorWithAlpha('#520c0f18', 1.0), '#ff0c0f18');
    assert.equal(BarLogic.colorWithAlpha('#b8111520', 0.0), '#00111520');
});

test('glassMetrics scales Kawase blur vibrancy and surface translucency monotonically', () => {
    const frosted = BarLogic.glassMetrics(0.0);
    const balanced = BarLogic.glassMetrics(0.42);
    const crystal = BarLogic.glassMetrics(1.0);

    assert.equal(balanced.label, 'Balanced');
    assert.equal(balanced.blurPasses, 2);
    assert.equal(crystal.blurPasses, 3);
    assert.ok(frosted.barAlpha > balanced.barAlpha && balanced.barAlpha > crystal.barAlpha);
    assert.ok(frosted.menuAlpha > balanced.menuAlpha && balanced.menuAlpha > crystal.menuAlpha);
    assert.ok(frosted.vibrancy < balanced.vibrancy && balanced.vibrancy < crystal.vibrancy);
    assert.match(BarLogic.renderGlassLua(0.42), /^hl\.config\(\{ decoration = \{ blur = \{ variant = "kawase", size = \d+, passes = 2, vibrancy = [0-9.]+ \} \} \}\)$/);
});

test('audioPortInfo and audioDeviceLabel prefer the attached display ELD name and fail open', () => {
    // Arrange
    const ports = {
        HDMI1: { attached: true, name: 'BenQ RD320U' },
        HDMI2: { attached: false, name: '' },
    };
    const hdmi1 = { name: 'alsa_output.pci-0000_00_1f.3.HiFi__HDMI1__sink', nickname: 'HDMI 1', description: 'Built-in HDMI' };
    const hdmi2 = { name: 'alsa_output.pci-0000_00_1f.3.HiFi__HDMI2__sink', nickname: 'HDMI 2' };
    const speaker = { name: 'alsa_output.pci-0000_00_1f.3.HiFi__Speaker__sink', nickname: 'Speaker', description: 'SOF Speaker' };
    const bt = { name: 'bluez_output.AA_BB_CC.1', description: 'AirPods Pro' };

    // Act / Assert
    assert.equal(BarLogic.audioDeviceLabel(hdmi1, ports), 'BenQ RD320U');
    assert.equal(BarLogic.audioDeviceAttached(hdmi1.name, ports), true);
    assert.equal(BarLogic.audioDeviceAttached(hdmi2.name, ports), false);
    assert.equal(BarLogic.audioDeviceLabel(speaker, ports), 'Speaker');
    assert.equal(BarLogic.audioDeviceAttached(speaker.name, ports), true);
    assert.equal(BarLogic.audioDeviceLabel(bt, ports), 'AirPods Pro');
    assert.equal(BarLogic.audioDeviceAttached(bt.name, ports), true);
    assert.equal(BarLogic.audioDeviceLabel(null, ports), 'Unknown');
});

test('audioEndpoints drops streams and unplugged ports, keeps the default, and sorts by kindRank', () => {
    // Arrange
    const SINK = 1;
    const SOURCE = 2;
    const ports = {
        HDMI1: { attached: false, name: '' },
        HDMI2: { attached: false, name: '' },
    };
    const nodes = [
        { id: 1, type: SINK, isStream: true, name: 'stream.brave', nickname: 'Brave' },
        { id: 2, type: SOURCE, isStream: false, name: 'alsa_input.pci.HiFi__Mic__source', nickname: 'Mic' },
        { id: 3, type: SINK, isStream: false, name: 'bluez_output.1', nickname: 'AirPods' },
        { id: 4, type: SINK, isStream: false, name: 'alsa_output.pci.HiFi__HDMI1__sink', nickname: 'HDMI 1' },
        { id: 5, type: SINK, isStream: false, name: 'alsa_output.pci.HiFi__HDMI2__sink', nickname: 'HDMI 2' },
        { id: 6, type: SINK, isStream: false, name: 'alsa_output.pci.HiFi__Speaker__sink', nickname: 'Speaker' },
    ];

    // Act: HDMI2 is unplugged but is still the current default, so it stays; HDMI1 is dropped.
    const outputs = BarLogic.audioEndpoints(nodes, SINK, 5, ports);

    // Assert
    assert.deepEqual(outputs.map(n => n.id), [6, 5, 3]);
    assert.equal(BarLogic.audioDeviceIcon('bluez_output.1', true), '\u{f00af}');
    assert.equal(BarLogic.audioDeviceIcon('alsa_output.pci.HiFi__Speaker__sink', true), '\u{f04c3}');
    assert.equal(BarLogic.audioDeviceIcon('alsa_input.pci.HiFi__Mic__source', false), '\u{f036c}');
});

test('bluetoothSummary names a single connected device, counts multiples, and falls back cleanly', () => {
    assert.equal(BarLogic.bluetoothSummary(false, false, []), 'Unavailable');
    assert.equal(BarLogic.bluetoothSummary(true, false, [{ name: 'MX', connected: true }]), 'Off');
    assert.equal(BarLogic.bluetoothSummary(true, true, []), 'On');
    assert.equal(BarLogic.bluetoothSummary(true, true, [{ name: 'MX', connected: false }]), 'On');
    assert.equal(BarLogic.bluetoothSummary(true, true, [{ name: 'MX Anywhere 3S', connected: true }]), 'MX Anywhere 3S');
    assert.equal(
        BarLogic.bluetoothSummary(true, true, [
            { name: 'MX', connected: true },
            { name: 'AirPods', connected: true },
        ]),
        '2 connected',
    );
});

test('shouldShowDiskOnBar hides Disk while plentiful and surfaces it at 75% and above', () => {
    assert.equal(BarLogic.shouldShowDiskOnBar('5%'), false);
    assert.equal(BarLogic.shouldShowDiskOnBar('74%'), false);
    assert.equal(BarLogic.shouldShowDiskOnBar('75%'), true);
    assert.equal(BarLogic.shouldShowDiskOnBar('92%'), true);
    assert.equal(BarLogic.shouldShowDiskOnBar('--%'), false);
    assert.equal(BarLogic.shouldShowDiskOnBar(''), false);
});
