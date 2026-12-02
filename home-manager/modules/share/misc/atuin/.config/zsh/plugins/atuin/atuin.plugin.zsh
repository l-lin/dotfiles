#!/usr/bin/env zsh
# Copied and adapted from https://github.com/atuinsh/atuin/blob/main/atuin.plugin.zsh.
# Check PATH directly because the command hash can be empty during startup.
if whence -p atuin >/dev/null; then
  source <(atuin init zsh --disable-up-arrow)
fi
