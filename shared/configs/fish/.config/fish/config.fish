# ── Homebrew (Apple Silicon) ──────────────────────────────────────────────────
# Check /opt/homebrew/bin rather than the `brew` binary itself: mise's native
# `brew:` bootstrap backend installs bottles directly into /opt/homebrew/bin
# without requiring the Ruby Homebrew CLI.
if test -d /opt/homebrew/bin
    set -gx HOMEBREW_PREFIX /opt/homebrew
    fish_add_path -g /opt/homebrew/bin /opt/homebrew/sbin
    # Trailing '' exports as a trailing colon, telling man to also search default paths.
    set -gx MANPATH /opt/homebrew/share/man $MANPATH ''
end

# ── PATH ──────────────────────────────────────────────────────────────────────
# Add managed paths together. -g avoids writing universal variables, but
# preserves existing fish_user_paths and their order. Removing a path here
# does not erase inherited or previously configured entries.
#
# Mise: hybrid setup (see docs/mise.md). Shims are the baseline PATH for
# every context (scripts, editors, non-interactive shells); interactive
# shells additionally run `mise activate` (at startup - see below),
# which puts the real binaries first so launches skip the shim hop and
# tools keep their own process name (e.g. tmux tabs show nvim, not mise).
#
# Do not add mise install dirs here (starship/zoxide used to be listed so
# the prompt would skip the shim). mise's hook-env treats install dirs it
# finds in the inherited PATH as already covered, leaves them out of the
# tool list it prepends, and moves them to the very END of PATH - behind
# the shims - so in every activated shell `zoxide` resolved to the shim
# and zoxide's PWD hook cost ~26 ms per cd instead of ~2.5 ms. Left to
# mise, both dirs land at the front of PATH on activation. starship never
# needed the entry: its init embeds the absolute binary path.
set -l initd_paths
for dir in ~/.local/share/mise/shims \
           ~/.dotnet/tools \
           ~/.local/bin
    test -d $dir; and set -a initd_paths $dir
end
# Guard the empty case: on a machine where none of these exist yet,
# fish_add_path with no arguments just fails.
test -n "$initd_paths"; and fish_add_path -g $initd_paths

# Editor for everything that asks for one: git commit, Claude Code's Ctrl+G
# prompt editing, gh, sudoedit. Unset, they fell back to the system vi, not
# this nvim (the vi/vim functions below only exist in an interactive shell).
# Set before local.env.fish so a machine can override it there.
set -q EDITOR; or set -gx EDITOR nvim
set -q VISUAL; or set -gx VISUAL $EDITOR

# Claude Code alt-screen renderer: avoids scroll-jump flicker and scrollback
# churn in tmux and kitty (matches agy's altScreenMode). Set before
# local.env.fish so a machine or one-off command can override it.
set -q CLAUDE_CODE_NO_FLICKER; or set -gx CLAUDE_CODE_NO_FLICKER 1

# Environment overrides apply to scripts as well as interactive shells.
# Keep aliases, abbreviations and other interactive setup in local.fish.
if test -f $__fish_config_dir/local.env.fish
    source $__fish_config_dir/local.env.fish
end

# ── Interactive-only config ────────────────────────────────────────────────────
if not status is-interactive
    return
end

# ── Tmux auto-attach ──────────────────────────────────────────────────────────
# Decide and attach/create inside one synchronous tmux command queue. No
# shell-side list/check race or locks that could survive a failed client.
# With no target, attach prefers the most recently used detached session.
# tmux allocates a numeric name; names.sh renames it from its own list on the
# after-new-session hook. Set INITD_TMUX_AUTO_ATTACH=0 to opt out.
if not set -q TMUX; and test "$INITD_TMUX_AUTO_ATTACH" != 0; \
        and isatty stdin; and isatty stdout; and command -q tmux
    command tmux start-server \; if-shell -F '#{S:#{?session_attached,,1}}' 'attach-session' 'new-session'
    # Close the terminal now that tmux is done. `exit` cannot do it: from a
    # sourced config.fish it only stops sourcing the rest of the file and leaves
    # an interactive shell sitting at a prompt, so killing the last tmux window
    # dropped back to Fish instead of closing kitty. Replacing the shell here,
    # rather than exec'ing tmux itself, keeps what the exec was avoiding: a
    # failed tmux command still leaves a usable shell.
    if test $status -eq 0
        exec true
    end
    echo 'initd: tmux could not attach; continuing in Fish.' >&2
end

# ── Greeting ──────────────────────────────────────────────────────────────────
set -g fish_greeting ""

# ── Theme: Nord ───────────────────────────────────────────────────────────────
# Keep colors in config instead of running `fish_config theme choose nord` on
# every shell startup. `fish_config` is a setup command and does extra work.
set -g fish_color_normal --reset
set -g fish_color_autosuggestion 4c566a
set -g fish_color_cancel --reverse
set -g fish_color_command 88c0d0
set -g fish_color_comment 4c566a --italics
set -g fish_color_cwd 5e81ac
set -g fish_color_cwd_root bf616a
set -g fish_color_end 81a1c1
set -g fish_color_error bf616a
set -g fish_color_escape ebcb8b
set -g fish_color_history_current e5e9f0 --bold
set -g fish_color_host a3be8c
set -g fish_color_host_remote ebcb8b
set -g fish_color_keyword 81a1c1
set -g fish_color_operator 81a1c1
set -g fish_color_option 8fbcbb
set -g fish_color_param d8dee9
set -g fish_color_quote a3be8c
set -g fish_color_redirection b48ead --bold
set -g fish_color_search_match --background=434c5e --bold
set -g fish_color_selection d8dee9 --background=434c5e --bold
set -g fish_color_status bf616a
set -g fish_color_user a3be8c
set -g fish_color_valid_path --underline
set -g fish_pager_color_completion e5e9f0
set -g fish_pager_color_description ebcb8b --italics
set -g fish_pager_color_prefix --bold --underline
set -g fish_pager_color_progress 3b4252 --background=d08770 --bold
set -g fish_pager_color_selected_background --background=434c5e

# ── Vi mode ───────────────────────────────────────────────────────────────────
# Fish's vi mode otherwise changes insert/replace modes to line/underline
# cursors. Keep the terminal cursor a steady block in every mode.
set -g fish_cursor_default block
set -g fish_cursor_insert block
set -g fish_cursor_replace_one block
set -g fish_cursor_replace block
set -g fish_cursor_visual block
set -g fish_cursor_external block
# Select vi mode by variable rather than calling fish_vi_key_bindings here:
# fish installs $fish_key_bindings itself when the first prompt is drawn, so a
# direct call built every vi binding twice - ~4ms at startup, then ~10ms again
# from __fish_reload_key_bindings (measured with fish --profile, fish 4.9).
set -g fish_key_bindings fish_vi_key_bindings
# Restore Ctrl+A/E for line start/end in insert mode (ergonomic with vi mode)
bind -M insert \ca beginning-of-line
bind -M insert \ce end-of-line

# ── Aliases ───────────────────────────────────────────────────────────────────
# Plain functions rather than `alias`: alias is itself a function that parses
# its argument and builds the same thing, at about twice the cost. --wraps
# keeps the target's completions.
function vi --wraps nvim; nvim $argv; end
function vim --wraps nvim; nvim $argv; end
function l --wraps ls; ls -la $argv; end
function ssh --wraps ssh; TERM=xterm-256color command ssh $argv; end

# ── Git abbreviations ────────────────────────────────────────────────────────
abbr -a g    git
abbr -a ga   'git add'
abbr -a gaa  'git add --all'
abbr -a gapa 'git add --patch'
abbr -a gau  'git add --update'
abbr -a gb   'git branch'
abbr -a gba  'git branch --all'
abbr -a gbd  'git branch --delete'
abbr -a gbD  'git branch -D'
abbr -a gcb  'git checkout -b'
abbr -a gcm  'git checkout main'
abbr -a gca  'git commit -a'
abbr -a gco  'git checkout'
abbr -a gcp  'git cherry-pick'
abbr -a gd   'git diff'
abbr -a gds  'git diff --staged'
abbr -a gf   'git fetch'
abbr -a gfa  'git fetch --all --prune'
abbr -a gl   'git pull'
abbr -a gpr  'git pull --rebase'
abbr -a glg  'git log --stat'
abbr -a glog 'git log --oneline --decorate --graph'
abbr -a gm   'git merge'
abbr -a gp   'git push'
abbr -a gpf  'git push --force-with-lease'
abbr -a grb  'git rebase'
abbr -a grba 'git rebase --abort'
abbr -a grbc 'git rebase --continue'
abbr -a grbi 'git rebase --interactive'
abbr -a grhh 'git reset --hard HEAD'
abbr -a gss  'git status --short'
abbr -a gst  'git status'
abbr -a gsta 'git stash push'
abbr -a gstl 'git stash list'
abbr -a gstp 'git stash pop'
abbr -a gsw  'git switch'
abbr -a gswc 'git switch --create'

# ── mise ─────────────────────────────────────────────────────────────────────
# Upgrade the named tools now, skipping the config's minimum_release_age wait.
# A function, not an abbreviation, so it can refuse to run with no tool named:
# a bare `mise upgrade` with the wait skipped would take every tool at once.
function mup --wraps 'mise upgrade' --description 'mise upgrade <tool>, skipping minimum_release_age'
    if not string match -qv -- '-*' $argv
        echo 'usage: mup <tool>... (a tool name is required)' >&2
        return 1
    end
    mise upgrade --minimum-release-age 0d $argv
end

# Run initd's full machine updater (mise, OS packages, tools, dotfiles, hooks).
function sup --description 'Update this machine (OS packages, mise tools, dotfiles, hooks)'
    set -l root ~/.config/initd
    set -q INITD_ROOT; and set root $INITD_ROOT
    bash $root/update.sh $argv
end

# ── Tool init (zoxide, starship, mise) ──────────────────────────────────────
# Generate fresh init from the selected binary. No shared cache to race on,
# no shim-mtime invalidation, and no stale captured PATH. A failed generator
# must not have its partial output sourced.
function __initd_tool_init
    command -q $argv[1]; or return
    set -l script (command $argv)
    or return
    printf '%s\n' $script | source
end
# mise first, so the two inits below run the real binaries. Activation puts
# each tool's own directory ahead of the shims; without it `zoxide init` and
# `starship init` each went through a shim, ~25 ms apiece on the Mac and
# ~45-55 ms on the dev box against 1-4 ms direct - 80% of shell startup
# (measured 2026-11-20). It used to be deferred to the first command, which
# kept its ~36 ms off the first prompt but left that shim cost on every shell
# and stalled the first command instead.
#
# No PWD hook (disable_arrow). mise's activate script otherwise re-evaluates
# the whole toolset on every directory change AND again at the next prompt,
# and the prompt hook alone is enough: fish_prompt handlers run before the
# prompt is drawn, so the environment is current by the time anything can be
# typed. Node still switches versions identically on entering and leaving a
# project.
set -g mise_fish_mode disable_arrow
__initd_tool_init mise activate fish

# mise's prompt check costs ~5 ms on Enter and ~35 ms after a cd, because it
# re-reads every installed tool whenever the directory changes. That is deliberate
# (jdx/mise#15293): a project's hooks and templates may depend on the directory.
# Outside a project only the global config applies, so the check is skipped there
# until something it reads changes. Inside a project mise runs as it always does.
function __initd_mise_state --description 'What mise reads outside a project; empty when it has to run'
    set -l global ~/.config/mise
    set -l dir $PWD
    while true
        set -l found $dir/{,.}mise*.toml $dir/{,.}mise{,/conf.d}/*.toml \
            $dir/.config/mise*.toml $dir/.config/mise{,/conf.d}/*.toml
        set -q found[1]; and string match -qv -- "$global/*" $found; and return
        path is $dir/.tool-versions; and return
        test $dir = /; and break
        set dir (path dirname $dir)
    end
    set -l files $global/{,conf.d/}*.toml ~/.local/share/mise/installs/*/
    path mtime -- $files
    for name in (set -nx | string match 'MISE_*')
        echo $name=$$name
    end
end
if functions -q __mise_env_eval
    functions -e __initd_mise_env_eval
    functions -c __mise_env_eval __initd_mise_env_eval
    function __mise_env_eval
        set -l state (__initd_mise_state)
        if test -n "$state"; and test "$state" = "$__initd_mise_seen"
            return
        end
        __initd_mise_env_eval $argv
        # mtimes are whole seconds, so a file changed just now may change again
        # unseen. Remember nothing yet: the next prompt checks once more.
        set -g __initd_mise_seen (__initd_mise_state)
        contains -- (date +%s) $__initd_mise_seen; and set -g __initd_mise_seen
    end
    set -g __initd_mise_seen (__initd_mise_state)
end

__initd_tool_init zoxide init fish
__initd_tool_init starship init fish --print-full-init
# starship.toml sets no right_format, but starship's init always defines
# fish_right_prompt, which launched a whole second starship process on every
# prompt to print nothing: ~31ms per prompt, measured. An empty function keeps
# fish from autoloading anything in its place. If starship.toml ever gains a
# right_format, delete this line.
function fish_right_prompt; end

# Wrap Ctrl+L (`clear-screen`) in DEC Mode 2026 synchronized output so tmux and
# kitty hold the intermediate blank clear frame until the fresh Starship prompt
# is ready, painting the cleared screen and prompt in one atomic frame.
if functions -q fish_prompt
    if not string match -q '*__initd_fish_prompt*' -- (functions fish_prompt)
        functions -e __initd_fish_prompt
        functions -c fish_prompt __initd_fish_prompt
    end
    function fish_prompt
        __initd_fish_prompt $argv
        if set -q __initd_sync_clear
            set -e __initd_sync_clear
            printf '\e[?2026l'
        end
    end
    for mode in insert default visual
        bind -M $mode ctrl-l 'set -g __initd_sync_clear 1; printf "\e[?2026h" >/dev/tty 2>/dev/null' clear-screen
    end
end

# ── Local overrides (machine-specific, not committed) ─────────────────────────
if test -f $__fish_config_dir/local.fish
    source $__fish_config_dir/local.fish
end
