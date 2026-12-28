#
# Simple terminal UI for git commands.
# src: https://github.com/jesseduffield/lazygit
#

{ config, pkgs, ... }: {
  home.packages = with pkgs; [ lazygit ];

  # Symlink to ~/.config/lazygit/config.yml
  xdg.configFile."lazygit/config.yml".text = ''
# https://github.com/jesseduffield/lazygit/blob/master/docs/Config.md
gui:
  border: "rounded"
  showBottomLine: false
  showRandomTip: false
  # Nerd fonts version to use.
  # One of: '2' | '3' | empty string (default)
  # If empty, do not show icons.
  nerdFontsVersion: "3"
  # If true, display the files in the file views as a tree. If false, display the files as a flat list.
  # This can be toggled from within Lazygit with the '`' key, but that will not change the default.
  showFileTree: true
  # If true, show the number of lines changed per file in the Files view
  showNumstatInFilesView: true
git:
  mainBranches: [master, main, develop]
  diffRenderers:
    - command: delta --${config.theme.polarity} --paging=never
  # If true, parse emoji strings in commit messages e.g. render :rocket: as 🚀
  # (This should really be under 'gui', not 'git')
  parseEmoji: true
keybinding:
  universal:
    quit: "<ctrl-c>"
    return: [q, <esc>]
    prevPage: "<ctrl-u>"
    nextPage: "<ctrl-d>"
    gotoTop: "g"
    gotoBottom: "G"

    prevScreenMode: "-"
# Periodic update checks
update:
  # One of: 'prompt' (default) | 'background' | 'never'
  # 'prompt': check for updates regularly, and remind you when there is one.
  # 'background': like 'prompt', but if lazygit was installed from one of our
  # release archives, install updates without asking.
  # 'never': check for updates, and show a note in the bottom-right corner when
  # there is one, but don't remind you of it. To turn off the checks, set 'days'
  # to 0.
  method: never
  '';
}
