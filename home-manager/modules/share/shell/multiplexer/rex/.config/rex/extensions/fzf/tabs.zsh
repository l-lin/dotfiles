#!/usr/bin/env zsh
#
# Open an fzf picker to switch or close Rex tabs across all sessions.
#

emulate -L zsh
setopt pipe_fail no_aliases
[[ -n "$REX_BIN_DIR" ]] && export PATH="$REX_BIN_DIR:$PATH"

local script="${0:A}"
local lua_script="${0:A:h}/tabs.lua"
local server_key=$(print -r -- "${REX_SERVER:-local}" | cksum) || exit 1
local state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/rex/fzf-tabs/${server_key%% *}"

is_window_id() {
    [[ "$1" =~ '^window:[[:alnum:]-]+$' ]]
}

record_visit() {
    local window_id="$1"
    is_window_id "$window_id" || return 1
    zmodload zsh/datetime || return
    # Replace the timestamp atomically so readers never see a partial write.
    print -r -- "$EPOCHREALTIME" > "$state_dir/.$window_id.$$" &&
        mv -f -- "$state_dir/.$window_id.$$" "$state_dir/$window_id"
}

restore_focus() {
    local session_id="$1" block_id="$2" zoomed_block_id="${3-}"
    rex focus -s "$session_id" "$block_id" >/dev/null
    [[ -n "$zoomed_block_id" ]] && rex zoom -s "$session_id" "$zoomed_block_id" --on >/dev/null
}

list_tabs() {
    local current_window="$1" start_script="${2-}"
    local -a args=("current=$current_window" "history=$state_dir")
    [[ -n "$start_script" ]] && args+=("start=$start_script")
    rex do "$lua_script" "${args[@]}"
}

track_visits() {
    zmodload zsh/system || exit 1
    # One tracker per server. The lock is released if the tracker stops.
    zsystem flock -t 0 "$state_dir/tracker.lock" || exit 0
    rex events --all --json --autostart=false |
        jq --unbuffered -r '
            select(.type == "session_event") | .payload.event |
            select(.type == "active_window_changed" or .type == "window_closed") |
            [.type, .payload.window_id] | @tsv
        ' |
        while IFS=$'\t' read -r event window_id; do
            is_window_id "$window_id" || continue
            if [[ "$event" == active_window_changed ]]; then
                record_visit "$window_id"
            else
                rm -f -- "$state_dir/$window_id"
            fi
        done
}

close_tab() {
    local session_id="$1" window_id="$2" current_window="$3"
    [[ -n "$current_window" && "$window_id" != "$current_window" ]] || exit 1
    rex window close -s "$session_id" "$window_id"
}

open_picker() {
    local session_id="$1" block_id="$2" zoomed_block_id="$3" current_window="$4" client_id="${5-}"
    # Rex clears zoom when focus moves to the picker.
    # Restore focus before restoring zoom.
    trap "restore_focus ${(qq)session_id} ${(qq)block_id} ${(qq)zoomed_block_id}" EXIT

    (( $+functions[__refresh_fzf_default_opts] )) && __refresh_fzf_default_opts

    if [[ ! -e "$state_dir/tracker.lock" ]]; then
        mkdir -p -- "$state_dir" || exit 1
        touch -- "$state_dir/tracker.lock" || exit 1
    fi
    record_visit "$current_window"

    local selected exit_code
    selected=$(
        list_tabs "$current_window" "$script" |
        fzf --no-tmux --height=100% --layout=default --no-sort +m +0 +1 \
            --no-preview --delimiter=$'\t' --with-nth=3 --accept-nth=1,2 \
            --header-lines=1 --bind=ctrl-z:ignore \
            --header='Enter: switch | Ctrl-d: close' \
            --bind="ctrl-d:execute-silent(zsh ${(qq)script} close {1} {2} ${(qq)current_window})+reload(zsh ${(qq)script} list ${(qq)current_window})"
    )
    exit_code=$?
    case "$exit_code" in
        0) ;;
        1|130) exit 0 ;; # No match or cancellation.
        *) exit "$exit_code" ;;
    esac
    [[ -n "$selected" ]] || exit 0

    local target_session="${selected%%$'\t'*}"
    local target_window="${selected#*$'\t'}"
    local -a client_flag=()
    [[ -n "$client_id" ]] && client_flag=(-C "$client_id")

    # Restore the source tab before switching to the destination.
    trap - EXIT
    restore_focus "$session_id" "$block_id" "$zoomed_block_id"
    rex "${client_flag[@]}" do session.select "session_id=$target_session" "window_id=$target_window" &&
        record_visit "$target_window"
}

local action="${1-}"
shift 2>/dev/null || true
case "$action" in
    open) open_picker "$@" ;;
    track) track_visits ;;
    list) list_tabs "$@" ;;
    close) close_tab "$@" ;;
    *) exit 2 ;;
esac
