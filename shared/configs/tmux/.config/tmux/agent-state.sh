#!/usr/bin/env bash
# Per-pane agent state for the tmux tabs, C-a a and C-a g.
#
#   agent-state.sh working|blocked|done|clear   Claude Code hooks (settings.json)
#   agent-state.sh settle                       idle_prompt hook: working -> done
#   agent-state.sh next <client> <pane>         C-a a: oldest blocked agent
#   agent-state.sh list                         table for the C-a g picker
#   agent-state.sh pick                         C-a g: fzf over that table
#   agent-state.sh preview <pane> <here>        what the picker shows of a pane
#
# State is two pane options, @agent-state and @agent-since (epoch seconds of the
# last transition). Every reader also requires #{pane_current_command} to be
# claude, so a pane whose agent crashed before SessionEnd shows nothing rather
# than a stale dot.
#
# Hooks inherit $TMUX/$TMUX_PANE from the claude process, so they address their
# own pane with no process walking; outside tmux they are a no-op. They must
# stay silent: UserPromptSubmit and SessionStart stdout becomes model context.
set -u

agent_filter='#{==:#{pane_current_command},claude}'

# Colours come from tmux.conf's @c-* palette - the one place they are defined -
# read in a single call rather than copied here.
palette() {
    read -r c_red c_amber c_green c_muted c_text c_fg c_purple c_green_bg c_border <<< \
        "$(tmux display-message -p '#{@c-red} #{@c-amber} #{@c-green} #{@c-muted} #{@c-text} #{@c-fg} #{@c-purple} #{@c-green-bg} #{@c-border}')"
}
# rgb '#f7768e' -> 247;118;142, for a truecolor escape (macOS awk has no strtonum).
rgb() {
    printf '%d;%d;%d' "0x${1:1:2}" "0x${1:3:2}" "0x${1:5:2}" 2>/dev/null
}

# True when a client showing the given session has terminal focus (tmux tracks
# it with focus-events on).
session_focused() {
    tmux list-clients -t "$1" -F '#{client_flags}' 2>/dev/null | grep -q 'focused'
}

case "${1:-}" in
    working|blocked|done)
        [ -n "${TMUX_PANE:-}" ] || exit 0
        if [ "$1" = done ]; then
            read -r active session current <<< "$(tmux display-message -p -t "$TMUX_PANE" \
                '#{&&:#{pane_active},#{window_active}} #{session_id} #{@agent-state}' 2>/dev/null)"
            # "done" means finished and not yet looked at. An agent that finishes
            # in front of you has been looked at, so it goes straight to idle; one
            # that finishes elsewhere keeps its check until the pane-focus-in hook
            # in tmux.conf sees you arrive.
            if [ "$active" = 1 ] && [ -n "$session" ] && session_focused "$session"; then
                [ -z "$current" ] && exit 0
                tmux set-option -pu -t "$TMUX_PANE" @agent-state \; \
                    set-option -pu -t "$TMUX_PANE" @agent-since >/dev/null 2>&1
                exit 0
            fi
        else
            # PostToolUse fires on every tool call; only a real transition moves
            # @agent-since, so "blocked for 5m" means five minutes.
            current=$(tmux display-message -p -t "$TMUX_PANE" '#{@agent-state}' 2>/dev/null)
        fi
        [ "$current" = "$1" ] && exit 0
        tmux set-option -p -t "$TMUX_PANE" @agent-state "$1" \; \
            set-option -p -t "$TMUX_PANE" @agent-since "$(date +%s)" >/dev/null 2>&1
        ;;
    settle)
        # Esc interrupts a turn without firing Stop, which would leave the pane
        # "working" forever. Claude's idle_prompt notification (~60s at the
        # prompt) settles it - but only from working, so it can never hide a
        # blocked agent.
        [ -n "${TMUX_PANE:-}" ] || exit 0
        current=$(tmux display-message -p -t "$TMUX_PANE" '#{@agent-state}' 2>/dev/null)
        [ "$current" = working ] && exec "$0" done
        ;;
    clear)
        [ -n "${TMUX_PANE:-}" ] || exit 0
        tmux set-option -pu -t "$TMUX_PANE" @agent-state \; \
            set-option -pu -t "$TMUX_PANE" @agent-since >/dev/null 2>&1
        ;;
    next)
        client=$2 here=$3
        target=$(tmux list-panes -a \
            -f "#{&&:${agent_filter},#{==:#{@agent-state},blocked}}" \
            -F '#{@agent-since} #{pane_id}' | sort -n | awk -v here="$here" '$2 != here { print $2; exit }')
        if [ -n "$target" ]; then
            tmux switch-client -c "$client" -t "$target"
        else
            tmux display-message -c "$client" 'No agent is waiting on you'
        fi
        ;;
    list)
        # A header, then agents (blocked, working, done, idle; longest in that
        # state first), then sessions with no agent in them. Antigravity has no
        # hooks to report a state, so its rows come after Claude's with none.
        # tmux pads and trims the columns itself: it knows how wide a character
        # is, which awk does not. Tab-separated, since names may contain spaces.
        now=$(date +%s)
        tab=$'\t'
        palette
        is_agy="#{||:#{==:#{pane_current_command},agy},#{==:#{pane_current_command},antigravity}}"
        any_agent="#{||:${agent_filter},${is_agy}}"
        columns="#{p20:#{=/18/…:#{b:pane_current_path}}}${tab}#{p26:#{=/24/…:@initd-branch}}${tab}#{@initd-agent-data}"
        {
            tmux list-panes -a -f "$any_agent" \
                -F "#{?${is_agy},4,#{?#{==:#{@agent-state},blocked},0,#{?#{==:#{@agent-state},working},1,#{?#{==:#{@agent-state},done},2,3}}}}${tab}#{e|+:0,#{@agent-since}}${tab}#{pane_id}${tab}#{?${is_agy},-,#{?#{@agent-state},#{@agent-state},idle}}${tab}#{p18:#{=/16/…:#{session_name}:#{window_index}}}${tab}$columns"
            tmux list-sessions -f "#{==:#{W:#{P:#{?$any_agent,x,}}},}" \
                -F "5${tab}0${tab}#{pane_id}${tab}no agent${tab}#{p18:#{=/16/…:session_name}}${tab}$columns"
        } |
            sort -s -t "$tab" -k1,1n -k2,2n |
            awk -F '\t' -v now="$now" -v red="$(rgb "$c_red")" -v amber="$(rgb "$c_amber")" \
                -v green="$(rgb "$c_green")" -v muted="$(rgb "$c_muted")" -v text="$(rgb "$c_text")" \
                -v fg="$(rgb "$c_fg")" -v purple="$(rgb "$c_purple")" '
                function paint(colour, value) { return "\033[38;2;" colour "m" value "\033[0m" }
                BEGIN { printf "\t%s\n", paint(muted, sprintf("  %-10s%-6s%-18s%-20s%-26s%s", "state", "for", "project", "directory", "branch", "model")) }
                {
                    age = $2 ? now - $2 : 0
                    ago = !$2 ? "" : age >= 3600 ? int(age / 3600) "h" : age >= 60 ? int(age / 60) "m" : age "s"
                    # Same glyphs and palette colours as the tab icons in tmux.conf.
                    colour = $4 == "blocked" ? red : $4 == "working" ? amber : $4 == "done" ? green : muted
                    icon = $4 == "blocked" ? "\363\260\200\250" : $4 == "working" ? "\363\260\224\237" \
                        : $4 == "done" ? "\363\260\204\254" : "·"
                    # The model is in what the status-line hook left on the pane.
                    model = $1 < 5 && match($8, /"display_name":"[^"]*"/) ? substr($8, RSTART + 16, RLENGTH - 17) : ""
                    printf "%s\t%s %s%s%s%s%s%s\n", $3, paint(colour, icon), paint(colour, sprintf("%-10s", $4)), \
                        paint(muted, sprintf("%-6s", ago)), paint(fg, $5), paint(text, $6), paint(purple, $7), paint(muted, model)
                }'
        ;;
    preview)
        # Not the pane you opened the picker from: that is already on screen.
        if [ "$2" = "$3" ]; then
            palette
            printf '\033[38;2;%sm  You are in this one.\033[0m\n' "$(rgb "$c_muted")"
            exit 0
        fi
        # The end of the pane, less Claude's text box: a rule, a ❯ line, another
        # rule, and the status under it. A permission prompt has no such pair of
        # rules, so a blocked agent still shows its question.
        tmux capture-pane -ep -t "$2" | awk '
            {
                line[NR] = plain = $0
                gsub(/\033\[[0-9;:]*m/, "", plain)
                rule = index(plain, "──────────") == 1
                if (after_rule && index(plain, "❯") == 1) { box = NR - 1; closed = 0 }
                else if (rule && box) closed = 1
                after_rule = rule
                text[NR] = plain ~ /[^ ]/
            }
            END {
                last = box && closed ? box - 1 : NR
                while (last && !text[last]) last--
                for (i = 1; i <= last; i++) print line[i]
            }' | tail -n "${FZF_PREVIEW_LINES:-40}"
        ;;
    pick)
        # No client argument: display-popup does not expand formats in its
        # command, so #{client_name} would arrive literally. Without -c,
        # switch-client picks the most recently active client - the one that
        # just pressed C-a g.
        here=$(tmux display-message -p '#{pane_id}')
        palette
        # Selection is green on green-bg like the message bar, lines are the pane
        # border colour. tmux draws the outer border, so fzf draws none.
        target=$("$0" list | fzf --ansi --delimiter='\t' --with-nth=2 --header-lines=1 --no-sort \
            --reverse --no-scrollbar --bind=ctrl-n:down,ctrl-p:up --info=inline-right --prompt='❯ ' --pointer='▌' --gutter=' ' \
            --color="fg:$c_text,bg:-1,hl:$c_purple,fg+:$c_green,bg+:$c_green_bg,hl+:$c_purple,gutter:-1" \
            --color="query:$c_fg,prompt:$c_green,pointer:$c_green,info:$c_muted,spinner:$c_green" \
            --color="border:$c_border,separator:$c_border,preview-border:$c_border,label:$c_muted" \
            --preview="'$0' preview {1} '$here'" \
            --preview-window=down,65%,border-top | cut -f1)
        [ -n "$target" ] && tmux switch-client -t "$target"
        ;;
esac
exit 0
