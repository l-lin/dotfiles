#!/usr/bin/env zsh

emulate -L zsh
setopt pipe_fail no_aliases
[[ -n "$REX_BIN_DIR" ]] && export PATH="$REX_BIN_DIR:$PATH"

local script="${0:A}" lua="${0:A:h}/tabs.lua"
local server_key=$(print -r -- "${REX_SERVER:-local}" | cksum) || exit 1
local state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/rex/fzf-tabs/${server_key%% *}"

visit() {
    local window="$1"
    [[ "$window" =~ '^window:[[:alnum:]-]+$' ]] || return 1
    zmodload zsh/datetime || return
    # Replace the timestamp so readers never see a partial write.
    print -r -- "$EPOCHREALTIME" > "$state_dir/.$window.$$" &&
        mv -f -- "$state_dir/.$window.$$" "$state_dir/$window"
}

list_tabs() {
    printf '%s\n' $'-\t-\t-\tSession\tTab'
    rex do "$lua" --json "current=$1" "history=$state_dir" | jq -r '.rows[]?'
}

case "$1" in
    track)
        zmodload zsh/system || exit 1
        # One tracker per server. The lock is released if the tracker stops.
        zsystem flock -t 0 "$state_dir/tracker.lock" || exit 0
        rex events --all --json --autostart=false |
            jq --unbuffered -r 'select(.type == "session_event") | .payload.event |
                select(.type == "active_window_changed" or .type == "window_closed") |
                [.type, .payload.window_id] | @tsv' |
            while IFS=$'\t' read -r event window; do
                [[ "$window" =~ '^window:[[:alnum:]-]+$' ]] || continue
                if [[ "$event" == active_window_changed ]]; then
                    visit "$window"
                else
                    rm -f -- "$state_dir/$window"
                fi
            done
        ;;
    list) list_tabs "$2" ;;
    preview)
        if [[ "$3" == - ]]; then
            print 'No terminal pane in this tab.'
        else
            rex capture -s "$2" -b "$3" --trim | tail -n 100
        fi
        ;;
    close)
        [[ -n "$4" && "$3" != "$4" ]] || exit 1
        rex window close -s "$2" "$3"
        ;;
    select)
        local -a client=()
        [[ -n "$2" ]] && client=(-C "$2")
        rex "${client[@]}" do session.select "session_id=$3" "window_id=$4" && visit "$4"
        ;;
    pick)
        local current="$2" rows tabstop selected code
        mkdir -p -- "$state_dir" || exit 1
        touch -- "$state_dir/tracker.lock" || exit 1
        rex do "$lua" "start=$script" >/dev/null
        visit "$current"
        rows=$(list_tabs "$current") || exit $?
        # Use the byte count as an upper bound for the displayed session width.
        tabstop=$(LC_ALL=C awk -F '\t' 'length($4) > max { max = length($4) } END { print max + 2 }' <<< "$rows")
        selected=$(printf '%s\n' "$rows" |
            fzf --no-tmux --height=100% --layout=default --no-sort +m +0 +1 \
                --delimiter=$'\t' --with-nth=4,5 --accept-nth=1,2 \
                --header-lines=1 --tabstop="$tabstop" --bind=ctrl-z:ignore \
                --header='Enter: switch | Ctrl-d: close | Alt-p: toggle preview' \
                --preview="zsh ${(qq)script} preview {1} {3}" \
                --preview-window='up:65%:border-bottom' \
                --bind="ctrl-d:execute-silent(zsh ${(qq)script} close {1} {2} ${(qq)current})+reload(zsh ${(qq)script} list ${(qq)current})")
        code=$?
        case "$code" in
            0) print -r -- "$selected" ;;
            1|130) exit 0 ;;
            *) exit "$code" ;;
        esac
        ;;
    *) exit 2 ;;
esac
