#!/bin/sh
# The dev box in a terminal window (kitty on SUPER+t on Linux, Ghostty on a Mac):
# `ssh dev`, reconnecting when the connection drops. It runs ssh directly, so the
# laptop's fish and tmux never start. Background: docs/remote-dev-box.md.

delay=1
while :; do
    started=$(date +%s)
    ssh dev
    # 255 means the connection dropped. Anything else was meant: close the window.
    status=$?
    # Turn off the terminal modes the box's tmux had no chance to turn off.
    printf '\033[?1000l\033[?1002l\033[?1003l\033[?1006l\033[?1004l\033[?2004l\033[>4;0m\033[<u\033[?1049l\033[?25h'
    [ "$status" -eq 255 ] || break
    # Wait 1 s, doubling to 30 s; back to 1 s once a session has lasted a minute.
    [ $(($(date +%s) - started)) -gt 60 ] && delay=1
    echo "dev box: reconnecting in ${delay}s"
    sleep "$delay" || break
    delay=$((delay * 2))
    [ "$delay" -gt 30 ] && delay=30
done
