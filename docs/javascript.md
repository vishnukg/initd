# JavaScript in initd

These scripts use plain JavaScript modules and Node's built-in libraries.
There is no build step or dependency installation. Files ending in `.mjs`
use `import` and `export`; run them with `node path/to/script.mjs`.

## Where to start

Read the small config helpers before the long-running tmux watcher:

1. `shared/lib/json-file.mjs` reads a JSON object, lets a caller change it,
   and writes through a temporary file. Invalid JSON is an error because
   replacing it would lose the user's settings. Config symlinks are preserved.
2. `macos/docker-config.mjs` shows a concrete caller: change two managed
   settings while preserving other keys. `shared/lib/agent-statuslines.mjs`
   follows the same pattern for both Claude Code and the Antigravity CLI.
3. `linux/scripts/audio-ports.mjs` separates parsing from running a command.
   The parser is easy to exercise with an ordinary array in a test.
4. `linux/scripts/night-light-toggle.mjs` shows `async`/`await`: check service
   state, stop stray processes cleanly, then notify the bar.
5. The tmux files combine those patterns with caches and a repeating loop.

## File map

| Files | Responsibility |
|---|---|
| `shared/lib/json-file.mjs` | Read and safely update JSON config objects |
| `shared/lib/agent-statuslines.mjs` | Configure the Claude Code and Antigravity CLI status-line and agent-state hooks, and turn off Antigravity telemetry |
| `shared/lib/dotnet-prune.mjs` | Remove unused .NET runtimes/packs/templates from mise's shared root |
| `macos/docker-config.mjs` | Configure Docker credentials and plugin search paths |
| `linux/setup-apps.mjs` | Configure Firefox profile/zoom, and Brave launcher/profile |
| `linux/scripts/audio-ports.mjs` | Read sound-card port availability |
| `linux/scripts/screenshot.mjs` | Capture the screen or a slurp region to ~/Pictures/Screenshots (region also to the clipboard) |
| `linux/scripts/wallpaper.mjs` | Pick, rotate, and pre-scale wallpapers for hyprpaper/hyprlock |
| `linux/scripts/night-light-toggle.mjs` | Apply the night-light schedule and safely start/stop gamma control |
| `shared/configs/tmux/.config/tmux/tmux.mjs` | Leave each agent's model and quota on its pane, and publish the status pills |
| `shared/configs/tmux/.config/tmux/status-renderer.mjs` | Format status pills, quotas, Git branches, and battery values |
| `shared/configs/tmux/.config/tmux/claude-statusline-hook.mjs` | Pass Claude's stdin JSON to the hook handler |
| `shared/configs/tmux/.config/tmux/agy-statusline-hook.mjs` | Pass agy's stdin JSON to the same handler |
| `tests/{linux,macos,shared,vm}/*.test.mjs` | Behavior tests grouped by platform and shared scope, using temporary files, command substitutes, and isolated tmux servers |

## Following a tmux update

There are two entry points in `tmux.mjs`.

`hook()` runs as an agent's status line. It prints the text, finds the agent
among its own parent processes, and stores the model and quota on the pane.
`AGENTS` maps each agent (Claude or agy) to its renderer and to the parts of its
data to keep.

`main()`, at the bottom, is the watcher. It calls the function
returned by `createStatusPublisher()`, which lists the panes, turns what the
hooks left into text, adds Git and battery values, and sends changed options to
tmux in one command batch. The publisher returns the delay before the next
check, one second with a supported agent and three seconds otherwise. The publisher
remembers the previous values through a **closure**: local variables survive
between calls without needing a class or global state.

## Efficiency boundaries

Only one watcher per tmux socket performs status work. Each round is
one `tmux list-panes`, plus one `tmux set-option` when something changed. Git
results are shared per directory for three seconds, and the battery is read every
thirty. Names and icons come from `names.sh`, run by tmux hooks.

Setup helpers use synchronous filesystem and subprocess calls where the next
step depends on the previous one. They run on demand, so converting them all
to async would not by itself reduce work. Desktop menu and weather helpers
also run on demand; weather requests and status subprocesses have timeouts.

The refresh interval is a delay after work, not a guarantee of
one update every second. Profile a reproducibly slow workload before adding
more caches or concurrency.

## Bootstrap and desktop entry points

All bootstraps and hooks invoke Node helpers through `run_node`
(`mise -C "$ROOT_DIR" exec node@lts -- node ...`) in `shared/lib/bootstrap.sh`,
so Node is available on demand without pulling in every global tool first.
`linux/setup-apps.mjs` owns Firefox profile linking (with backups that preserve
broken symlinks and avoid overwriting earlier backups) and Brave launcher/profile
merging.

`linux/hooks.sh post-tools` invokes `linux/setup-apps.mjs all` during bootstrap
and updates (or run `linux/hooks.sh firefox` / `linux/hooks.sh brave` standalone).

The night-light helper accepts `toggle`, `on`, `off`, and `auto`. Hyprland,
Quickshell, and the systemd timer invoke `~/.config/night-light-toggle.mjs`
directly (linked via `config.linux.toml` `[dotfiles]`).

## Keeping changes readable

- Use named functions for distinct work and early returns for simple cases.
- Keep short transformations in `map` and `filter`; use a loop or `switch`
  when several branches update state.
- Pass command arguments as arrays. Paths and user input must remain data.
- Let setup errors reach the CLI error handler. A status display may omit
  unavailable data, but should explain intentional fallbacks in a comment.
- Use comments to explain a constraint or decision. Tests capture regressions;
  source comments do not need the full history of earlier implementations.
- Inject the few operations a test must replace, such as `run` or `ask`.
  Keep that interface local to the helper that needs it.

## Checking a change

Syntax-check a file without executing it:

```sh
node --check shared/configs/tmux/.config/tmux/tmux.mjs
```

Run the complete regression suite, including isolated tmux servers:

```sh
INITD_TEST_TMUX=1 node --test 'tests/**/*.test.mjs'
```

The suite requires Node, Bash, Git, Fish, and tmux. Linux desktop commands are
substituted in tests so their error handling can be checked on macOS too;
these checks do not replace a live Linux desktop smoke test.
