#
# Install all apps and packages here.
#

{ userSettings, ... }: {

  # Install packages from nix's official package repository.
  #
  # The packages installed here are available to all users, and are reproducible across machines, and are rollbackable.
  # But on macOS, it's less stable than homebrew.
  #
  # Related Discussion: https://discourse.nixos.org/t/darwin-again/29331
  # environment.systemPackages = with pkgs; [
  #   neovim
  #   git
  #   just
  # ];
  environment.variables.EDITOR = userSettings.editor;

  # To make this work, homebrew need to be installed manually, see https://brew.sh
  #
  # The apps installed by homebrew are not managed by nix, and not reproducible!
  # But on macOS, homebrew has a much larger selection of apps than nixpkgs, especially for GUI apps!
  homebrew = {
    enable = true;

    onActivation = {
      autoUpdate = true; # Fetch the newest stable branch of Homebrew's git repo
      upgrade = true; # Upgrade outdated casks, formulae, and App Store apps
      # - "none" (the default): formulae not present in the generated Brewfile are left installed.
      # - "uninstall": nix-darwin invokes brew bundle [install] with the --cleanup flag.
      #   - This uninstalls all formulae not listed in generated Brewfile, i.e., brew uninstall is run for those formulae.
      # - "zap": nix-darwin invokes brew bundle [install] with the --cleanup --zap flags.
      #   - This uninstalls all formulae not listed in the generated Brewfile, and if the formula is a cask, removes all files associated with that cask.
      #   - In other words, brew uninstall --zap is run for all those formulae.
      # Do not cleanup, because some formulae are automatically installed by company dev tools.
      cleanup = "none";
      extraEnv = {
        # Need this extra env because otherwise, homebrew won't know which taps/casks are trusted
        # as it will not look at ~/.config/homebrew/trust.json file but elsewhere.
        # We cannot use `config.xdg.configHome` because it seems this file is evaluated earlier.
        XDG_CONFIG_HOME = "/Users/${userSettings.username}/.config";
      };
    };

    taps = [
      # For acli: https://developer.atlassian.com/cloud/acli/guides/install-macos/
      "atlassian/homebrew-acli"
      # For dox: https://github.com/bgreenwell/doxx
      #"bgreenwell/doxx"
      # For splash: https://github.com/incoai/splash
      "incoai/tap"
      # For numr: https://github.com/nasedkinpv/numr
      "nasedkinpv/tap"
      # For aerospace: https://github.com/nikitabobko/AeroSpace
      "nikitabobko/tap"
      # For xcodes: https://github.com/XcodesOrg/xcodes
      "xcodesorg/made"
    ];

    # `brew install`
    # To get the list of installed apps with brew: `brew list`
    brews = [
      # Atlassian CLI: https://developer.atlassian.com/cloud/acli/guides/introduction/
      "acli"
      # Automate deployment, configuration, and upgrading: https://www.ansible.com/
      "ansible"
      # Get stuff done with container-native workflows for Kubernetes: https://argoproj.io/
      "argo"
      # Use AWS IAM credentials to authenticate to Kubernetes: https://github.com/kubernetes-sigs/aws-iam-authenticator
      "aws-iam-authenticator"
      # Securely store and access AWS credentials in development environments: https://github.com/ByteNess/aws-vault
      "aws-vault"
      # Terminal epub reader: https://bugzmanov.github.io/bookokrat/index.html
      #"bookokrat"
      # Elegant Lua unit testing: https://lunarmodules.github.io/busted/
      "busted"
      # Give your AI agent a Pup — a CLI companion with 200+ commands across 33+ Datadog products: https://github.com/datadog-labs/pup
      #"datadog-labs/pack/pup"
      # Pack, ship and run any application as a lightweight container: https://www.docker.com/
      "docker"
      # Expose the contents of .docx files without leaving your terminal. Fast, safe, and smart — no Office required! https://github.com/bgreenwell/doxx
      #"doxx"
      # Interpreter for PostScript and PDF: https://www.ghostscript.com/
      "ghostscript"
      # LLM inference in C/C++: https://github.com/ggml-org/llama.cpp
      "llama.cpp"
      # The front-end to your dev env: https://mise.jdx.dev/
      "mise"
      # 🐹 Deep clean and optimize your Mac: https://github.com/tw93/mole
      "mole"
      # Natural-language text calculator with TUI/CLI: variables, units, currencies, and live exchange rates:https://github.com/nasedkinpv/numr 
      "numr"
      # A local inference engine for Apple silicon, built around the model: https://inco.ai/blog/splash/
      "splash"
      # Customize themes, inject extensions, and unlock the full potential of your Spotify client: https://spicetify.app/
      "spicetify-cli"
      # Install and switch between multiple versions of Xcode: https://github.com/XcodesOrg/xcodes
      #"xcodes"
      # General-purpose programming language: https://ziglang.org/
      #"zig"
    ];

    # `brew install --cask`
    # To get the list of installed apps with brew casks: `brew list --casks`
    casks = [
      # i3-like tiling window manager for macOS: https://github.com/nikitabobko/AeroSpace
      "nikitabobko/tap/aerospace"
      # Tools for building Android applications: https://developer.android.com/studio/
      #"android-studio"
      # Web security testing toolkit: https://portswigger.net/burp/
      #"burp-suite"
      # Web debugging Proxy application: https://www.charlesproxy.com/
      #"charles"
      # PDF reader and editor: https://anoma.ly/darkline/
      "darkline"
      # Agentic coding tool that lives in your terminal: https://github.com/anthropics/claude-code
      "claude-code@latest"
      # 👻 Ghostty is a fast, feature-rich, and cross-platform terminal emulator that uses platform-native UI and GPU acceleration: https://ghostty.org/
      "ghostty"
      # Free and open-source image editor: https://www.gimp.org/
      "gimp"
      # Java IDE by Jetbrains: https://www.jetbrains.com/idea/
      #"intellij-idea"
      # Jellyfin is the volunteer-built media solution that puts you in control of your media: https://jellyfin.org/
      #"jellyfin"
      # Share files without the cloud: https://localsend.org/
      "localsend"
      # Free cross-platform office suite, fresh version: https://www.libreoffice.org/
      "libreoffice"
      # MacOS menu bar app for launching iOS  and Android 🤖 emulators: https://github.com/okwasniewski/minisim
      #"minisim"
      # Knowledge base that works on top of a local folder of plain text Markdown files: https://obsidian.md/
      "obsidian"
      # Get up and running with large language models locally: https://github.com/ollama/ollama
      #"ollama-app"
      # Open-source colour picker app for macOS: https://superhighfives.com/pika
      "pika"
      # Music streaming service: https://www.spotify.com/https://www.spotify.com/
      "spotify"
      # macOS system monitor in your menu bar: https://github.com/exelban/stats
      #"stats"
      # 🌀 Experience tranquillity while browsing the web without people tracking you: https://zen-browser.app/
      "zen"
    ];
  };
}
