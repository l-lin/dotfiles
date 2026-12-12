#!/usr/bin/env zsh
#
# Open an fzf picker and send the selected paths to the source Rex block.
#

emulate -L zsh
setopt no_aliases
[[ -n "$REX_BIN_DIR" ]] && export PATH="$REX_BIN_DIR:$PATH"
local mode="$1" session_id="$2" block_id="$3" zoomed_block_id="${4-}"

# Rex clears zoom when focus moves to the picker.
# Restore focus before restoring zoom.
restore_focus() {
    rex focus -s "$session_id" "$block_id" >/dev/null
    [[ -n "$zoomed_block_id" ]] && rex zoom -s "$session_id" "$zoomed_block_id" --on >/dev/null
}
trap restore_focus EXIT

(( $+functions[__refresh_fzf_default_opts] )) && __refresh_fzf_default_opts

local -a fzf_args=(--no-tmux --height=100% --scheme=path --bind=ctrl-z:ignore)
local selected exit_code

# grep:  query -> rg -> fzf -> path:line:column:match
# files:          fd -> fzf -> path<NUL>path<NUL>...
# cd:             fd -> fzf -> path<NUL>path<NUL>...
case "$mode" in
    grep)
        # Let rg interpret the query. A query with no matches is not an error.
        local rg_command="${FZF_ALT_F_COMMAND:-rg --column --line-number --no-heading --color=always --smart-case --}"
        selected=$(
            FZF_DEFAULT_OPTS="${FZF_DEFAULT_OPTS-} ${FZF_ALT_F_OPTS-}" \
            fzf "${fzf_args[@]}" --ansi --disabled --query '' +m \
                --bind "start:reload:$rg_command '' || true" \
                --bind "change:reload:sleep 0.1; $rg_command {q} || true" \
                --delimiter : --with-nth 1,2,3 \
                --preview 'bat --color=always --highlight-line {2} -- {1} 2>/dev/null || cat -- {1}' \
                --preview-window 'up,60%,border-bottom,+{2}+3/3,~3' </dev/null
        )
        ;;
    files)
        selected=$(
            FZF_DEFAULT_COMMAND="${FZF_CTRL_T_COMMAND:-fd --type f --hidden --exclude .git}" \
            FZF_DEFAULT_OPTS="${FZF_DEFAULT_OPTS-} ${FZF_CTRL_T_OPTS-}" \
            fzf "${fzf_args[@]}" --multi --print0
        )
        ;;
    cd)
        selected=$(
            FZF_DEFAULT_COMMAND="${FZF_ALT_C_COMMAND:-fd --type d --hidden --exclude .git}" \
            FZF_DEFAULT_OPTS="${FZF_DEFAULT_OPTS-} ${FZF_ALT_C_OPTS-}" \
            fzf "${fzf_args[@]}" --multi --print0
        )
        ;;
    *)
        exit 2
        ;;
esac
exit_code=$?
case $exit_code in
    0) ;;
    1|130) exit 0 ;;  # No match or cancellation. Close without sending input.
    *) exit "$exit_code" ;;
esac

# Use the line and column in the picker only. Send the path to Rex.
[[ "$mode" == grep ]] && selected="${selected%%:*}"

# Split on NUL, not on spaces. Quote each path for the source shell.
local item input=""
selected="${selected%$'\0'}"
for item in "${(@0)selected}"; do
    input+="${(q)item}"
done
[[ -n "$input" ]] && rex send -s "$session_id" -b "$block_id" -- "$input"
