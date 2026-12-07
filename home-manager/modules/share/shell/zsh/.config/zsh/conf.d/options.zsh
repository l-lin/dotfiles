#!/usr/bin/env zsh
#
# Zsh options that override plugin defaults
#

# zephyr's directory plugin sets NO_clobber:
# it writes with `>` into a file that `mktemp` already created.
setopt clobber
