# tmux sessions

Your prefix is **`C-a`** (Ctrl+a), not the default `C-b`.

---

## Mental model

```
tmux server (one per machine, invisible)
 └─ session "work"
 │   ├─ window 1: nvim
 │   └─ window 2: terminal
 └─ session "personal"
     └─ window 1: terminal
```

- **Session** — a named workspace. Survives closing your terminal. Switch between them like virtual desktops.
- **Window** — a tab inside a session.
- **Pane** — a split inside a window.

The status line is the bottom row of the screen, a row of rounded pills:

```
 initd    󰔟 1:claude:initd:🚀    2:nvim:initd:🔭         󰀨 1 󰔟 1    󰘬 main    󰚩 Opus 5.6 · 42% · 2h10m    󰁹 87%
```

On the left, the session name in purple (blue with the host name on the dev box)
and the window tabs. On the right, how many agents are blocked, working and done,
the active pane's git branch (only inside a repository), the active agent's model
and quota, and the battery.

Window tabs show the index, command (or custom window name), directory basename,
and a randomly assigned emoji. The current 20-icon pool is:

- Science: 🧬 🧪 ⚗️ 🔬 🔭
- Maths and puzzles: 📐 🧩 ♾️ 🎲
- Space: 🚀 🛸 🌍 🌕 ☄️
- Nerdy extras: 🦕 🎮 👾 🤖 💎 🧲

New windows choose an unused icon across the server's windows; repeats are
allowed once the pool is exhausted. Existing windows keep their icon while it
remains in the pool. Edit `emojis` in
`shared/configs/tmux/.config/tmux/names.sh` to change the set; the same script
gives numbered sessions their space names, run from tmux's new-window and
new-session hooks. Each entry is a
complete emoji string so variation selectors stay attached to their symbols.

---

## Auto-start: attach or create on terminal open

The managed Fish config already handles this; no extra startup snippet is needed.

```fish
# The decision runs synchronously inside the tmux server's command queue.
tmux start-server \; if-shell -F '#{S:#{?session_attached,,1}}' 'attach-session' 'new-session'
```

What this does:

- Only runs in interactive shells with terminal input/output and tmux installed.
- Does nothing if you're already inside tmux (`TMUX` is set).
- Reuses the most recently used detached session, or creates a new one with
  a tmux-assigned name that the status helper replaces with the first available
  short space-themed name (`nova`, `vega`, `io`, etc.). Custom names are preserved.
  Checking and attaching happen in the same server queue,
  so simultaneous launches do not race on a shell-side session listing.
- Leaves a usable Fish shell if tmux fails; exits the outer shell after a normal detach.
- Set `INITD_TMUX_AUTO_ATTACH=0` in `local.env.fish` to opt out.

---

## Auto-attach on a remote server

The classic tmux use case: run tmux **on the server** so long-running work (builds, migrations, jobs) survives SSH disconnects. Detach with `C-a d`, drop the connection, and re-attach later from anywhere — the process never gets `SIGHUP`'d.

To make every interactive SSH login drop you straight into a persistent session, add this to the **server's** shell rc (`~/.bashrc` or `~/.zshrc` on the remote box):

```bash
# Auto-attach to tmux on interactive SSH login
if [ -n "$SSH_CONNECTION" ] && [ -z "$TMUX" ] && command -v tmux >/dev/null; then
    tmux attach -t main 2>/dev/null || tmux new-session -s main
fi
```

What this does:
- Only runs over SSH (`SSH_CONNECTION` is set) and only in interactive shells not already inside tmux.
- Attaches to a session named `main` if it exists → your work survives across logins.
- Otherwise creates a fresh `main`.

Notes:
- **Nested tmux** (local tmux + server tmux): press `C-a C-a` to send the prefix to the *inner* (remote) tmux. The repo config already binds `C-a C-a` to `send-prefix`.
- A bare server shows plain default tmux unless you also deploy these dotfiles there — the durability works regardless of theme.

---

## Session commands

### From the command line (outside tmux)

| What | Command |
|---|---|
| Start a named session | `tmux new-session -s work` |
| List sessions | `tmux ls` |
| Attach to a session | `tmux attach -t work` |
| Attach to last session | `tmux attach` |
| Kill a session | `tmux kill-session -t work` |

### Inside tmux (keybindings)

| What | Keys |
|---|---|
| New session, in the current folder | `C-a o` |
| Session picker (tree view) | `C-a s` |
| Next session | `C-a )` |
| Previous session | `C-a (` |
| Rename current session | `C-a $` |
| Detach (leave session running) | `C-a d` |
| New session with a name you choose | `C-a :` then `new -s work` |

In the session picker (`C-a s`): navigate with `j/k`, expand/collapse with `Enter`, switch with `Enter` on a session, kill with `x`.

### Agents

Claude Code hooks (merged into `~/.claude/settings.json` by `shared/lib/agent-statuslines.mjs`) call `~/.config/tmux/agent-state.sh`, which sets `@agent-state` on the agent's own pane. Each window tab shows its most urgent pane:

| Dot | State | Set by |
|---|---|---|
| red alert (`nf-md-alert_circle`) | **blocked**: waiting on you | permission prompt, MCP elicitation, `AskUserQuestion` |
| amber hourglass (`nf-md-timer_sand`) | **working** | prompt submitted, any tool finishing |
| green check (`nf-md-check_bold`) | **done**: finished, not yet looked at | `Stop`, or ~60s idle after an Esc interrupt |

"Done" means *unseen*: an agent that finishes in the pane you are looking at goes straight back to idle, and a check elsewhere clears as soon as you arrive at that pane (a `pane-focus-in` hook). The tabs only cover the current session, so the status line also carries a pill on the right counting agents in **every** session per state - e.g. alert 1, hourglass 2, check 1 - in the same icons and colours. States at zero are left out, and the pill disappears when no agent is running.

| What | Keys |
|---|---|
| Jump to the agent that has waited longest | `C-a a` (again for the next one) |
| Pick any agent or project (live preview; `C-n`/`C-p` to move, type to filter, Enter to jump) | `C-a g` |

The picker is one table:

```
    state     for   project     directory   branch         model
  󰀨 blocked   4m    myapp:1     myapp       feature-auth   Opus 5.6
  󰔟 working   1m    initd:1     initd       main           Opus 5.6
  󰄬 done      6m    api:1       api         fix-timeouts   Sonnet 5.6
  · no agent        notes       notes       main
```

Agents come first: blocked, working, done, idle, and within each the one that has been in that state longest. Antigravity has no hooks to report a state, so it shows `-`. Sessions with no agent follow, so any project is one `C-a g` away. Typing filters on every column, branch included.

The preview shows the end of the selected pane, without Claude's text box, so what the agent last said or is asking is what you see. The pane you are already in is not previewed.

---

## Typical workflow

### One session per project

```
tmux new-session -s initd      # dotfiles work
tmux new-session -s myapp      # side project
```

Switch between them with `C-a s` to pick from the tree, or `C-a )` / `C-a (` to cycle.

### Naming convention

Short, lowercase, no spaces. Examples: `main`, `work`, `notes`, `srv`.

### Detach vs close

- **Detach** (`C-a d`) — session keeps running. SSH into a server, start a build, detach, come back later.
- **Closing the terminal** — with auto-attach set up, same effect as detach. Session persists until you reboot or `kill-session`.

---

## Quick reference card

```
Session
  tmux new-session -s NAME    create
  tmux attach -t NAME         attach
  tmux ls                     list
  C-a o                       new session in this folder
  C-a s                       session picker (tree view)
  C-a )  /  C-a (             next / prev session
  C-a $                       rename session
  C-a d                       detach

Agents
  C-a a                       jump to the longest-blocked agent
  C-a g                       agent and project picker (blocked first)

Window
  C-a c                       new window
  C-a Tab / BTab              next / prev window
  C-a ,                       rename window
  C-a X                       kill window

Pane
  C-a b                       split horizontal (below)
  C-a v                       split vertical
  C-a h/j/k/l                 navigate panes
  C-a z                       zoom pane (toggle fullscreen)
  C-a x                       kill pane
```

---

## Copy mode

tmux copy mode lets you scroll and copy from the terminal buffer — works everywhere (shell, Claude CLI, any TUI).

### Enter / exit

| What | Keys |
|---|---|
| Enter copy mode | `C-a [` |
| Exit copy mode | `q` or `Escape` |

### Navigate (vi keys — already enabled)

| What | Keys |
|---|---|
| Up / down | `k` / `j` |
| Half page up / down | `C-u` / `C-d` |
| Top / bottom of buffer | `g` / `G` |
| Search forward / backward | `/` / `?` |
| Next / previous match | `n` / `N` |

### Select and copy

1. `C-a [` — enter copy mode
2. Navigate to start of text
3. `v` — start selection
4. Move to end of selection
5. `y` — copy to system clipboard and exit copy mode

### Paste

`C-a ]` — paste (must be outside copy mode)

### When to use what

| Where | How to copy |
|---|---|
| Shell / Claude CLI / any TUI | `C-a [` → vi keys → `v` → `y` |
| Neovim | Use Neovim's own visual mode |
| Anywhere (mouse) | Hold `Option` + drag |

---

## Practice exercises

1. Open a new terminal → Fish attaches to a detached session or creates one with a space-themed name. Note its name at the left of the status line.
2. Create a second session: `tmux new-session -s scratch`
3. Open the picker: `C-a s` — you should see both sessions. Switch between them.
4. Rename: `C-a $`, type `work`, Enter. Watch the status line update.
5. Detach: `C-a d`. Open a new terminal — Fish reattaches to the most recently used detached session.
6. Clean up: `tmux kill-session -t work`.

## Agent status

The right of the status line shows the model and quota of the agent in the focused pane.
The agent's status-line hook leaves them on its own pane as a tmux option
(`@initd-agent-data`), with the agent's process id. The watcher checks the pane list every second while Claude or agy is
running in any pane. Otherwise it checks every three seconds, so a newly
started agent's model or a changed directory can take that long to appear.
It reads the pane options, works out the time left, and sets
the `@initd-*` options that `status-right` shows (each pane's branch too, which
the picker reads). If that process has quit, its data is ignored, so a new agent in the
same pane starts with just its icon.

Claude Code and Antigravity CLI (`agy`) panes get a pill. The hooks
are `claude-statusline-hook.mjs` and `agy-statusline-hook.mjs` (both wired
into `~/.claude/settings.json` and `~/.gemini/antigravity-cli/settings.json`
by `shared/lib/agent-statuslines.mjs`). Both hooks also print the same summary,
with context usage appended, as that agent's own status line.

The five-hour window is preferred. A fuller week or budget can take its place
after reaching 50%; without five-hour data, an available slower window is
shown. Antigravity reports quota per provider as a remaining fraction: Gemini
models read the `gemini-5h`/`gemini-weekly` windows, any other model the
`3p-5h`/`3p-weekly` ones.

An unknown or ambiguous session shows only the agent icon: an amber robot for
Claude, a blue arch for agy. Percentages describe account usage, not context
usage. Budgets carry a `budget` label. Missing data is omitted, and expired
usage snapshots are suppressed. An agent started by
another agent never replaces its data.

The blocked/working/done dots on the tabs are still Claude-only: they come
from Claude Code hooks, and agy panes do not get them.

Git branches are read every three seconds and the battery every thirty.
The watcher exits when its source or renderer changes so tmux starts the
updated version using the same status-job command.

For an implementation tour, see [JavaScript in initd](javascript.md).

---

## Why tmux.conf is set up this way

- **`status-interval 5`**: tab names show the running program, which tmux reads
  again only when it redraws the status line. Real updates from the watcher and
  agent hooks trigger immediate redraws via `tmux set-option`, so 5 s serves as
  a quiet fallback cadence without forcing 1 Hz server-side redraws when idle.
- **`sync` in `terminal-features`**: kitty and Ghostty can draw a frame whole
  but do not say so in terminfo. Without it, full-screen programs such as Claude
  Code tear and flicker.
- **Numbered `terminal-features[100]` entries**: appending with `-a` would add a
  duplicate on every reload.
- **`window-status-current-style default`**: tmux 3.8 underlines the current tab
  otherwise.
- **`popup-style` black**: tmux 3.8 draws popups dark grey otherwise.
- **`C-a g`** replaces tmux 3.8's "move floating pane" keys.
- **The cloud on the dev box** is decided by host name (`*.exe.xyz`), because
  exe.dev's SSH proxy does not set `SSH_CONNECTION`.
- **`WheelUpPane`** is tmux's default, written out. A custom version once left out
  the check for full-screen programs, and scrolling in `less` opened copy mode.
- **Styles in the agent formats are one per `#[]`**, because a comma inside
  `#{?...}` ends the branch.

### The watcher

The last item in `status-right` starts `tmux.mjs watch`. It prints nothing; it
sets the `@initd-*` options that the pills read.

- tmux starts one per attached terminal. They pick one to do the work through a
  lock file, and the others wait to take over.
- It restarts itself when its code changes.
- `refresh-client -S` must not be added. It reruns every job in the status line,
  so the watcher was replaced each second and lost its caches.
- It runs no `ps`. It used to scan every process each second to match agents to
  panes, which cost 6.3% of a core with two agents open, against 1.6% now.
- `--max-semi-space-size=1` caps the memory Node keeps for short-lived data. It
  mattered when each round parsed the whole process list.
- Its `PATH` names mise's shims, because node comes only from mise and kitty
  starts tmux without a login shell. Without it the pills silently vanish.
