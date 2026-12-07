{ pkgs, ... }:
{
  # Home configuration
  home = {
    # Add ~/.local/bin to PATH for user-installed binaries (e.g., claude CLI)
    sessionPath = [
      "$HOME/.local/bin"
    ];

    # Shell-agnostic aliases that apply to all shells
    shellAliases = {
      # Navigation
      ".." = "cd ..";
      "..." = "cd ../..";
      "...." = "cd ../../..";

      # Git shortcuts
      g = "git";
      gs = "git status";
      ga = "git add";
      gc = "git commit";
      gp = "git push";
      gl = "git log --oneline --graph";

      # Better defaults
      cat = "bat -pp";
      grep = "grep --color=auto";
      df = "df -h";
      du = "du -h";
      dd = "dd status=progress";

      # Nix shortcuts
      nfu = "nix flake update";
      ncg = "nix-collect-garbage -d";

      # Single-trunk fleet workflow (`od` is a Fish abbreviation below)
      owg = "onix-worktree-gc";
      doc = "onix-doctor";

      # Hermes shortcuts
      hh = "hermes --yolo --tui";
    };

    # Shell utilities used by aliases
    packages = with pkgs; [
      autossh
      bat
      eza
      fzf
      delta
      jq
      yq
      lazygit
      xkcdpass
    ];
  };

  # Fish shell configuration
  programs.fish = {
    enable = true;
    plugins = [
      {
        name = "autopair";
        inherit (pkgs.fishPlugins.autopair) src;
      }
    ];
    # An abbreviation rather than an alias: `od` would otherwise shadow
    # coreutils od(1) silently; the expansion stays visible before Enter,
    # and `command od` still reaches the octal dump.
    shellAbbrs.od = "onix-deploy";
    interactiveShellInit = ''
      # Remove fish 4.3 frozen theme/keybinding migration files
      for f in $__fish_config_dir/conf.d/fish_frozen_theme.fish $__fish_config_dir/conf.d/fish_frozen_key_bindings.fish
        test -f $f; and rm -f $f
      end

      set fish_greeting # Disable greeting
    '';
  };
}
