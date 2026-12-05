{
  colors,
  config,
  lib,
  pkgs,
  ...
}:
let
  homeDirectory = config.home.homeDirectory;

  tmux = "${config.programs.tmux.package}/bin/tmux";
  tmuxp = "${pkgs.tmuxp}/bin/tmuxp";

  attachSession = "${tmux} has-session -t Default && ${tmux} attach-session -t Default || ${tmuxp} load Default";
in
{
  programs = {
    fzf.tmux.enableShellIntegration = true;

    zsh = lib.mkIf config.programs.tmux.enable {
      shellAliases = {
        attach = attachSession;
        clear = "${pkgs.ncurses}/bin/clear && ${tmux} clear-history 2> /dev/null";
        detach = "${tmux} detach-client";
      };

      initContent = ''
        if [[ -z "$TMUX" ]]; then
          if [[ -z "$SSH_CONNECTION" && "$TERM_PROGRAM" != "vscode" && "$TERMINAL_EMULATOR" != "JetBrains-JediTerm" ]]; then
            if [[ "$XDG_SESSION_TYPE" == "tty" ]]; then
              ${tmux} has-session -t "TTY $(basename $(tty))" && ${tmux} attach-session -t "TTY $(basename $(tty))" || ${tmux} new-session -s "TTY $(basename $(tty))"
            else
              ${attachSession}
            fi
          fi
        fi
      '';
    };

    tmux = {
      enable = true;

      tmuxp.enable = true;

      shortcut = "a";
      keyMode = "emacs";
      mouse = true;
      clock24 = true;
      historyLimit = 10 * 1000;
      terminal = "screen-256color";
      baseIndex = 1;

      extraConfig = ''
        unbind '"'
        bind v split-window

        unbind %
        bind h split-window -h

        unbind '0'
        bind 0 select-window -t :10

        bind g command-prompt -p index { select-window -t ":%%" }

        unbind p
        bind -n S-Left previous-window
        bind S-Left previous-window

        unbind n
        bind -n S-Right next-window
        bind S-Right next-window

        bind / copy-mode \; send-key C-r
        bind -n C-l send-keys C-l \; run 'sleep 0.2' \; clear-history

        unbind C

        set -s extended-keys on
        set -s extended-keys-format csi-u
        set -as terminal-features 'xterm*:extkeys'

        set -g clock-mode-colour '${colors.normal.accent}'
        set -g copy-mode-current-match-style bg=magenta,fg=black
        set -g copy-mode-match-style bg=cyan,fg=black
        set -g message-command-style bg='${colors.normal.black}',fg='${colors.normal.green}'
        set -g message-style bg='${colors.normal.green}',fg='${colors.normal.black}'
        set -g mode-style 'fg=default,bg=default,reverse'
        set -g pane-active-border-style fg='${colors.normal.accent}'
        set -g status-bg '${colors.extra.tmux.statusBackground}'
        set -g status-fg '${colors.normal.accent}'
        set -g status-interval 1
        set -g status-justify 'centre'
        set -g status-left '#{?#{==:#S,Default},,[#S]}'
        set -g status-left-length 20
        set -g status-right '''
        set -g window-status-current-format ' #I:#W '
        set -g window-status-current-style bg='${colors.normal.accent}',fg='${colors.extra.tmux.statusBackground}'
        set -g window-status-format ' #I:#W '
        set -g window-status-separator '''
        set -g window-status-style bg='${colors.extra.tmux.statusBackground}',fg='${colors.normal.accent}'
      '';
    };
  };

  home.file.".tmuxp/Default.yaml" = lib.mkIf config.programs.tmux.enable {
    source = pkgs.writers.writeYAML "Default.yaml" {
      session_name = "Default";
      start_directory = homeDirectory;

      windows = [
        {
          focus = true;
          start_directory = homeDirectory;
        }
        {
          window_name = "Nix config";
          start_directory = "${homeDirectory}/Sync/Git/nixos-setup";
          window_index = 9;
        }
      ];
    };
  };
}
