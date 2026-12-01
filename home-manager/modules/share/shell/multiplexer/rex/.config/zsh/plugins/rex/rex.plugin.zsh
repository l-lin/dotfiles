#!/usr/bin/env zsh
#
# Content of the command: eval "$(mise activate zsh)"
# `eval` is quite slow. Instead, we can just copy the content to improve the prompt performance.
# src: https://www.dribin.org/dave/blog/archives/2024/01/01/zsh-performance/
#

if [ -n "$REX_BIN_DIR" ]; then
    export PATH="$REX_BIN_DIR:$PATH"
fi

if [[ -o interactive && -n $REX_BLOCK ]]; then
  autoload -Uz add-zsh-hook

  _rex_mise_task_start() {
    local -a words
    words=( ${(z)1} )
    [[ $words[1] == mise && $words[2] == run ]] || return 0

    # The prompt reports the status of the whole command line, not each task.
    local word
    for word in "${words[@]}"; do
      case $word in
        ('&'|'&!'|'&|'|'&&'|'||'|'|'|'|&'|';'|$'\n') return 0 ;;
      esac
    done

    _rex_mise_task_active=1
    printf '\e]7501;state=working:id=mise-task:app=mise\a'
  }

  _rex_mise_task_finish() {
    local task_status=$?
    [[ ${_rex_mise_task_active:-0} == 1 ]] || return 0
    unset _rex_mise_task_active

    local state
    case $task_status in
      (0) state=done ;;
      (130) state=idle ;;
      (*) state=error ;;
    esac
    printf '\e]7501;state=%s:id=mise-task:app=mise\a' "$state"
  }

  add-zsh-hook preexec _rex_mise_task_start
  add-zsh-hook precmd _rex_mise_task_finish
fi
