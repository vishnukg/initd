#!/bin/sh
# What every kitty window runs (`shell` in kitty.conf): tmux straight away,
# without loading fish first just to start it. Falls back to fish when tmux is
# missing, fails, or is turned off with INITD_TMUX_AUTO_ATTACH=0 (in the
# environment or in ~/.config/fish/local.env.fish).

# kitty starts without a login shell, so add these when they exist.
for dir in "$HOME/.local/bin" /opt/homebrew/sbin /opt/homebrew/bin; do
    [ -d "$dir" ] && PATH="$dir:$PATH"
done
export PATH

turned_off() {
    [ "${INITD_TMUX_AUTO_ATTACH:-1}" = 0 ] && return 0
    [ -f "$HOME/.config/fish/local.env.fish" ] &&
        grep -Eq '^[[:space:]]*set[[:space:]].*INITD_TMUX_AUTO_ATTACH[[:space:]]+0([[:space:]#]|$)' \
            "$HOME/.config/fish/local.env.fish" 2>/dev/null
}

# Take over a session no window is showing, else make a new one.
if ! turned_off && command -v tmux >/dev/null 2>&1; then
    tmux start-server \; if-shell -F '#{S:#{?session_attached,,1}}' attach-session new-session && exit 0
fi
exec fish -l
