# initd configuration review — 2026-09-12

## Linux / Fedora 45 tuning — 2026-12-24

Reviewed the Hyprland/Quickshell stack and live Fedora 45 host (Intel Core 5 320
Wildcat Lake, 16 GiB RAM, KIOXIA BG7 512 GB DRAM-less NVMe on LUKS2 + Btrfs,
Kernel 7.3.10, Hyprland 0.57.2, Quickshell 0.2.1). Added root-owned system
drop-ins in `linux/setup.sh` (copied via `sudo install -D`, idempotent via
`cmp -s`) and cleaned up minor Hyprland/GTK drift:

- **ZRAM (`linux/configs/zram/zram-generator.conf` → `/etc/systemd/zram-generator.conf`):**
  Overrides Fedora's 8 GiB `lzo-rle` default with `zram-size = ram` and
  `compression-algorithm = zstd` for ~25–40% tighter compression on 16 GiB RAM
  (shared with the Intel iGPU pool). Applies on the next reboot.
- **Kernel VM, NVMe, dev & network sysctls (`linux/configs/sysctl/90-initd.conf`
  → `/etc/sysctl.d/90-initd.conf` and `linux/configs/modules-load/90-initd-bbr.conf`
  → `/etc/modules-load.d/90-initd-bbr.conf`):**
  - ZRAM reclaim: `vm.page-cluster = 0`, `vm.swappiness = 100`,
    `vm.watermark_boost_factor = 0`. (`vm.watermark_scale_factor = 125` was
    removed on 2026-12-28: it held back ~0.6 GB more free memory, and nothing had
    needed reclaiming in nearly three days of uptime.)
  - Writeback caps for the DRAM-less NVMe: `vm.dirty_background_bytes = 67108864`
    (64 MiB), `vm.dirty_bytes = 268435456` (256 MiB).
  - Developer watchers: `fs.inotify.max_user_instances = 1024` (up from 128),
    `fs.inotify.max_user_watches = 524288`.
  - Battery / PMU: `-kernel.nmi_watchdog = 0`.
  - Network: `sch_fq` + `tcp_bbr` modules loaded at boot,
    `-net.core.default_qdisc = fq`, `net.ipv4.tcp_congestion_control = bbr`.
- **Journald cap (`linux/configs/journald/90-initd.conf` →
  `/etc/systemd/journald.conf.d/90-initd.conf`):** `SystemMaxUse=250M`,
  `MaxRetentionSec=2week`, plus a one-time vacuum on install (`/var/log/journal`
  dropped from 1.1 GiB to 40 MiB).
- **DNF5 parallelism (`linux/configs/dnf/90-initd.conf` →
  `/etc/dnf/libdnf5.conf.d/90-initd.conf`):** `max_parallel_downloads=10` (up
  from 3), leaving `/etc/dnf/dnf.conf` untouched.
- **Unused Fedora 45 daemons (`disable_unused_daemons` in `linux/setup.sh`):**
  Added `NetworkManager-wait-online.service`, `stratisd.service`,
  `switcheroo-control.service`, `mdmonitor.service`, `raid-check.timer`, and
  `atd.service` (each guarded by `LoadState == loaded`). Deliberately kept
  `crond` (Brave's `/etc/cron.daily/brave-browser`), `sssd`, `intel_lpmd`
  (ships `F6_M213` config for Wildcat Lake), `thermald`, `tuned`, `avahi-daemon`,
  and `firewalld`.
- **Hyprland / GTK / script cleanups:**
  - Synced `linux/configs/gtk-3.0/settings.ini` and `linux/configs/gtkrc-2.0`
    from `Adwaita` to `breeze_cursors` to match `hyprland.lua` and `gsettings`.
  - Removed dead `linux/scripts/docker-menu.mjs` and
    `linux/scripts/weather-popup.mjs` (replaced by `DockerMenu.qml` and
    `WeatherMenu.qml`) and retired their `~/.config/` symlinks in
    `linux/scripts/config-links.mjs`.
  - Updated stale `gammastep` comments in `linux/managed-links.sh` and
    `README.md`.

Validation before reboot: `tests/linux/*.test.mjs` (331/331),
`tests/shared/install.test.mjs`, `tests/macos/*.test.mjs`, and
`tests/vm/*.test.mjs` (114/114) passed; all repo shell scripts passed `bash -n`;
`Hyprland --verify-config --config linux/configs/hypr/hyprland.lua` returned
`config ok`. Running `bash linux/setup.sh` on the host installed all five
drop-ins, activated all sysctls and `tcp_bbr`/`sch_fq`, shrank `/var/log/journal`
from 1.1 GiB to 40 MiB, raised DNF5 `max_parallel_downloads` to 10, and disabled
all six newly added unused units.

**Post-reboot verification checklist** (confirms ZRAM resized to full-RAM `zstd`
and all boot-time units/modules/sysctls persisted):

```sh
# 1. ZRAM should show zstd and ~15G (full RAM); under load DATA is ~2.5-3.5x COMPR
zramctl

# 2. Boot-time modules and sysctls (including default_qdisc = fq + BBR)
sysctl vm.swappiness vm.page-cluster vm.watermark_boost_factor \
  vm.dirty_background_bytes vm.dirty_bytes fs.inotify.max_user_instances \
  fs.inotify.max_user_watches kernel.nmi_watchdog net.core.default_qdisc \
  net.ipv4.tcp_congestion_control

# 3. Boot chain (no NetworkManager-wait-online stall), journal cap, DNF5, disabled units
systemd-analyze && systemd-analyze critical-chain
du -sh /var/log/journal
dnf5 --dump-main-config | grep max_parallel_downloads
systemctl is-enabled NetworkManager-wait-online.service stratisd.service \
  switcheroo-control.service mdmonitor.service raid-check.timer atd.service

# 4. Writeback cap under heavy I/O (stays <= ~262,144 kB) & idle battery draw (~<= 3.6 W)
grep -E '^(Dirty|Writeback):' /proc/meminfo
awk '{printf "%.2f W\n", $1/1e6}' /sys/class/power_supply/BAT0/power_now

# 5. Idempotency check (should succeed with no sudo prompt)
bash linux/setup.sh
```

## macOS bootstrap follow-up — 2026-09-19

Reviewed the fresh-machine path and repeat runs on an existing Apple Silicon
Mac. Fixed these inconsistencies:

- The existing-Chrome filter did not match its inline Brewfile comment. The
  shared Brewfile preparation helper now handles comments and all six managed
  GUI apps in both `/Applications` and `~/Applications`. Bootstrap and update
  use the same helper; missing apps and Homebrew-owned apps remain in the bundle.
- Bootstrap now trusts and installs the mise toolchain immediately after linking
  configs, before hooks and Fish plugins need those tools. This makes dependency
  ordering explicit instead of relying on existing installations or
  [mise's automatic installation during exec](https://mise.jdx.dev/dev-tools/).
- Existing working or broken font symlinks now become real files through a
  temporary copy and rename. Their old targets are not overwritten.
- Unsupported architectures fail before installation rather than failing later
  against the hard-coded Apple Silicon Homebrew prefix.

Validation: `./macos/test.sh` passed all 207 tests with no skips, including real
isolated tmux integration. Added behavior checks for fresh/repeat ordering,
existing application ownership, font symlink migration, architecture checks,
and update's temporary Brewfile cleanup. Changed shell files pass Bash syntax
checks.

Read-only checks on the existing Mac confirmed all ten managed links, satisfied
Homebrew dependencies, no missing mise tools, Fish as the saved login shell,
Fisher and its fzf plugin, modern tmux terminfo, all ten private font copies,
the intended keyboard defaults, and private Docker/Claude JSON configs. Colima's
login service and Docker are running; the default VM has 4 CPUs, 4 GiB memory,
60 GiB disk, aarch64, and virtiofs, matching the managed template's core settings.

No full bootstrap or upgrade was run against the host. A clean macOS installation
was simulated with isolated fixtures, not provisioned as a real machine. The
workflow still needs admin access and downloads, and missing Command Line Tools
require finishing Apple's installer before rerunning. Private fonts depend on
repository access. Existing Colima profiles retain their settings and data;
the template configures new profiles rather than forcibly rebuilding old VMs.

## Earlier review

The available automated checks pass on the Mac after the fixes below. The
review covers the JavaScript helpers, bootstrap/update/link/cleanup paths,
terminal and shell configuration, Neovim, and the Linux desktop configuration.
It is not a claim that every Linux service or hardware feature has been run:
Hyprland, Quickshell, systemd, and the laptop hardware are unavailable here.

| Verification | Result |
| --- | --- |
| Full regression suite, including tmux integration | 101 passed; none skipped in the full JavaScript/Mac review |
| JavaScript syntax | All 27 tracked Node scripts/entry points and Firefox's `user.js` passed in the follow-up |
| JavaScript correctness lint | All 28 tracked JavaScript files/entry points passed in the full review |
| Shell syntax | All 14 tracked shell files and 2 tracked Fish files passed in the follow-up |
| Lua syntax | 38 files passed |
| JSON syntax | 8 files passed |
| Mise and Starship TOML | Taplo passed |
| Colima YAML, fontconfig XML, Brewfile Ruby | Parsers passed |
| Kitty and Ghostty configuration | Native validators passed |
| tmux configuration | Parse-only validation passed |
| Neovim | Startup and loading all 39 installed plugin configurations passed |
| Managed macOS symlinks | All 10 resolve to the expected source |
| macOS and Linux symlink install/cleanup | Isolated-home tests passed |
| Homebrew dependencies | Brewfile check passed with normal cache access |
| Mise tools | All 54 configured tools report installed |

The JavaScript lint checked undefined names, unreachable code, duplicate keys
and arguments, invalid typeof comparisons, constructor/super errors, and
constant conditions outside intentional loops. It used the already-installed
ESLint library; no project dependencies or build step were added.

The initial review's native application and non-script parser results are
retained above. The full JavaScript/Mac follow-up below lists which live checks
were rerun; it did not rerun the Lua/JSON/YAML/XML/Ruby parsers or Kitty validator.

**Corrections made during the review**

- Reusing a backup directory preserves existing backup files, directories, and
  broken symlinks by choosing an unused numbered suffix. A regression test
  verifies that every previous copy survives.
- Bootstrap, setup, and update commands run mise tool operations with the initd
  repository as their working directory. Launching these scripts from another
  project no longer selects that project's tool configuration. This follows
  mise's [directory-based configuration precedence](https://mise.jdx.dev/configuration.html).
  The Firefox helper test also checks the directory argument from another cwd.
- Git profile selection now removes the work email override when explicitly
  switching to personal, while retaining unrelated local settings. An
  unattended invocation with no selection preserves the existing identity.
  Tests use temporary files, including the previously live-path personal test.
- JSON config merges reject arrays, null, and primitive roots without rewriting
  them. Temporary files use unique names and exclusive creation with private
  permissions.
- Firefox zoom timestamps now use seconds, matching Mozilla's
  [ContentPrefService2 implementation](https://raw.githubusercontent.com/mozilla-firefox/firefox/main/toolkit/components/contentprefs/ContentPrefService2.sys.mjs).
  Earlier code and its test incorrectly used microseconds.
- Firefox config linking backs up existing user files. Fresh-profile progress
  messages go to stderr so they cannot become part of the captured profile path.
- Hyprland exports mise shims and the local binary directory before launching
  desktop applications, making Node helpers available without starting fish.
- Docker menu failures are reported instead of being treated as empty output
  or successful operations. Rofi selections must come from the container list;
  missing executables and cancelled menus are handled.
- Weather notification and IPC subprocesses handle asynchronous launch failures
  and have bounded runtimes.
- Re-running Linux bootstrap no longer stops a running Docker service merely
  to configure socket activation.
- Linux setup skips absent optional daemons, tolerates absent saved ALSA state,
  and avoids SIGPIPE false negatives when checking large firmware modules.
- Session helper links are created before enabling the night-light schedule.
  Font downloads use private temporary files with cleanup on exit.
- The standalone Git-profile and cleanup helpers are executable.

The earlier tmux/Kitty fixes were also reviewed: watcher locks are scoped to
server sockets, slow live owners retain ownership, unchanged options are not
rewritten, Git lookups are cached for three seconds, and naming checks run on
creation hooks with a 30-second fallback. A real integration test starts two
isolated servers, verifies publication on both, terminates one owner, and
verifies follower takeover without affecting the other server. Kitty uses an
explicit shortcut list and confirms closing running commands.

**Scope still requiring a Linux host**

Linux shell behavior and filesystem operations were tested with isolated homes
and mocked system commands. Lua files were syntax checked and desktop command
references were reviewed. Native Quickshell/QML, Hyprland/hyprlock/hypridle,
rofi/dunst, systemd dependency ordering, monitor profiles, suspend/resume,
audio, and gamma control still need runtime validation on Fedora.

No full bootstrap, package upgrade, real Docker stop/restart, or Linux system
change was executed for this review. The existing Mac Git identity and personal
application settings were not rewritten. JavaScript fixes reached through live
symlinks are in place; Linux setup changes take effect when applied on Linux.

Run the regression suite again with:

```sh
INITD_TEST_TMUX=1 node --test tests/linux/*.test.mjs tests/macos/*.test.mjs tests/shared/*.test.mjs
```

On Fedora, also validate the native compositor and user units before checking
the desktop behavior interactively:

```sh
Hyprland --verify-config --config ~/.config/hypr/hyprland.lua
systemd-analyze --user verify ~/.config/systemd/user/initd-hyprland-session.service \
  ~/.config/systemd/user/night-light.service \
  ~/.config/systemd/user/night-light-schedule.service \
  ~/.config/systemd/user/night-light-schedule.timer
```

## Follow-up JavaScript conversions

- `linux/scripts/audio-ports.mjs` replaces the AWK parser with pactl card JSON
  parsing. Quickshell reads a JSON map, preserving display names containing
  separators or newlines. Duplicate port tokens remain unmapped so a different
  card cannot hide an endpoint. Command failures clear stale availability.
  Linux setup migrates the old owned shell-script link and preserves unrelated
  user files.
- `macos/brewinstall` is now a JavaScript entry point backed by
  `macos/brewinstall.mjs`. The CLI name is unchanged and Node is required.
  Package arguments are validated before editing, explicit kinds are checked,
  existing entries with comments/options are recognized, and failed installs
  retain the entry for retry.
- Nine additional regression tests cover parsing, CLI errors, Brewfile changes,
  subprocess failures and link migration. All 81 suite tests pass. The changed
  JavaScript and shell syntax checks pass; the QML JSON handler was also executed
  in isolation with valid, empty and malformed output. Native Fedora audio and
  Quickshell runtime checks remain outstanding. No Homebrew installs were run.

## Documentation and efficiency follow-up

Reviewed all 14 tracked Markdown documents for repository paths, configuration
instructions, and consistency with the current helpers. Corrected the tmux
refresh delay, session practice workflow, status colour, Fish environment versus
interactive overrides, a removed Docker helper path, shell-check coverage,
Neovim's mise description, and Colima service instructions. Documented the
21-icon tmux pool and its random assignment without repeats until exhausted.
The README now links the JavaScript guide and this review.

The script review found no immediate efficiency change needed for ordinary
use. The recurring tmux path already elects one owner per socket, skips agent
discovery when idle, shares a pane snapshot and one open-file scan, reads logs
incrementally, caches slower lookups, and publishes only changed options in a
batch. Desktop helpers run on demand; setup helpers' synchronous operations
preserve dependent installation order. Fish defers mise activation until the
first command and keeps interactive setup out of noninteractive shells.

This was a source review with regression checks, not a CPU/memory benchmark.
Large first-time transcript reads and SQLite fallback queries remain workloads
to measure if status updates become slow. Linux desktop runtime validation
still requires a Fedora host. No script logic was changed in this follow-up.

## Full JavaScript and Mac review

Reviewed the JavaScript helpers for subprocess overhead, log parsing, cache
lifetime, asynchronous error handling, and filesystem updates. The deeper
review found and fixed an allocation problem in `sessionState()`: every chunk
of an unfinished transcript record was concatenated with all preceding chunks.
For long tool output or image records, this repeatedly copied the growing line.
The reader now retains fragments and assembles each complete record once.

A synthetic benchmark on this Mac used Node 24.21.0 with `--expose-gc`, one
16 MiB JSON payload followed by a model event, and a fresh process for each
version. Timings exclude fixture creation; RSS growth is the process's
after-minus-before resident memory, not a peak-memory measurement.

| Measurement | Before | After |
| --- | --- | --- |
| Read and parse elapsed time | 188 ms | 14 ms |
| Process CPU time | 271 ms | 17 ms |
| RSS growth | 1,002 MiB | 50 MiB |

These are single-run stress measurements, not an estimate of everyday savings.
The regression checks copy volume against input size, validates a large Unicode
record, and verifies that the incomplete next record resumes correctly. Existing
rotation, truncation, split UTF-8, and agent-isolation tests also pass.

Live Mac checks:

- All 101 regression tests passed, including isolated tmux servers, after
  allowing socket access outside the sandbox. All 28 JavaScript files passed
  syntax and correctness lint; all 14 shell and 2 Fish files passed syntax.
- Homebrew's Brewfile check passed and mise reported no missing tools.
  All 10 managed links resolve to their intended repository source.
- Exactly one live tmux watcher was present for one attached client. It
  automatically restarted after the source edit. Four read-only discovery
  samples took 64–79 ms, including 25–29 ms for `ps` and 35–38 ms for `lsof`.
  The profiler suppressed cache writes and did not include status publication.
- Five Fish invocations took 5–7 ms noninteractively. Interactive `fish -ic true`
  took 145 ms on the first sample and 77–81 ms subsequently, with tmux auto-attach
  disabled. This measures shell initialization, not a terminal window or prompt.
- Colima was the only Homebrew service listed. Docker was reachable, with zero
  running containers; Colima used aarch64, Virtualization.framework and virtiofs.
  Its existing login-service policy was retained.
- Docker credentials use `osxkeychain`, the Compose/plugin path is configured,
  and the Claude status hook matches the managed helper. Both JSON files are
  mode `0600`; no settings were rewritten.
- Ghostty, tmux's parse-only check, and Mise/Starship TOML validation passed.
  Neovim startup loaded all 39 installed plugin configurations successfully.
  macOS press-and-hold/key-repeat values match `macos/defaults.sh` (0, 15, 2).

No additional JavaScript refactor was justified by these checks. Initial log
reads still require memory proportional to the largest record, and external
process/database work can lengthen a watcher cycle. Linux helpers received
source review and mocked tests; native Linux validation remains deferred.
