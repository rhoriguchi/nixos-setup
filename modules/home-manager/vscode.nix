{
  colors,
  config,
  lib,
  osConfig,
  pkgs,
  ...
}:
{
  home.packages = lib.mkIf config.programs.vscode.enable [
    pkgs.nerd-fonts.jetbrains-mono
    pkgs.nerd-fonts.roboto-mono
  ];

  programs.vscode = {
    enable = true;

    mutableExtensionsDir = false;

    argvSettings.enable-crash-reporter = false;

    profiles.default = {
      enableUpdateCheck = false;
      enableExtensionUpdateCheck = false;

      enableMcpIntegration = true;

      extensions = [
        # General editing and formatting tools
        pkgs.vscode-extensions.adpyke.codesnap
        pkgs.vscode-extensions.alexdima.copy-relative-path
        pkgs.vscode-extensions.davidanson.vscode-markdownlint
        pkgs.vscode-extensions.dotjoshjohnson.xml
        pkgs.vscode-extensions.editorconfig.editorconfig
        pkgs.vscode-extensions.formulahendry.auto-close-tag
        pkgs.vscode-extensions.formulahendry.auto-rename-tag
        pkgs.vscode-extensions.foxundermoon.shell-format
        pkgs.vscode-extensions.gruntfuggly.todo-tree
        pkgs.vscode-extensions.iliazeus.vscode-ansi
        pkgs.vscode-extensions.jock.svg
        pkgs.vscode-extensions.rubymaniac.vscode-paste-and-indent
        pkgs.vscode-extensions.ryu1kn.partial-diff
        pkgs.vscode-extensions.streetsidesoftware.code-spell-checker
        pkgs.vscode-extensions.timonwong.shellcheck
        pkgs.vscode-extensions.tomoki1207.pdf
        pkgs.vscode-extensions.tyriar.sort-lines
        pkgs.vscode-extensions.usernamehw.errorlens
        pkgs.vscode-extensions.vincaslt.highlight-matching-tag

        # UI and theming
        pkgs.vscode-extensions.ibm.output-colorizer
        pkgs.vscode-extensions.johnpapa.vscode-peacock
        pkgs.vscode-extensions.pkief.material-icon-theme
        pkgs.vscode-extensions.spywhere.guides

        # Git and GitHub integration
        pkgs.vscode-extensions.eamodio.gitlens
        pkgs.vscode-extensions.github.vscode-github-actions
        pkgs.vscode-extensions.github.vscode-pull-request-github

        # Structured data and templating (YAML, JSON, TOML, Jinja)
        pkgs.vscode-extensions.redhat.vscode-yaml
        pkgs.vscode-extensions.tamasfe.even-better-toml
        pkgs.vscode-extensions.wholroyd.jinja
        pkgs.vscode-extensions.zainchen.json

        # Nix
        pkgs.vscode-extensions.jnoortheen.nix-ide

        # direnv
        pkgs.vscode-extensions.mkhl.direnv

        # Python
        pkgs.vscode-extensions.cameron.vscode-pytest
        pkgs.vscode-extensions.ms-python.black-formatter
        pkgs.vscode-extensions.ms-python.isort
        pkgs.vscode-extensions.ms-python.python
        pkgs.vscode-extensions.ms-python.vscode-pylance
      ]
      ++ lib.optional osConfig.programs.java.enable pkgs.vscode-extensions.redhat.java
      ++ lib.optionals osConfig.programs.npm.enable [
        pkgs.vscode-extensions.dbaeumer.vscode-eslint
        pkgs.vscode-extensions.esbenp.prettier-vscode
      ]
      ++ lib.optional (
        osConfig.virtualisation.docker.enable || osConfig.virtualisation.podman.enable
      ) pkgs.vscode-extensions.docker.docker;

      userTasks = {
        version = "2.0.0";
        tasks = [
          {
            type = "shell";
            label = "deadnix file";
            command = ''${pkgs.deadnix}/bin/deadnix "''${file}"'';
            presentation = {
              clear = true;
              focus = true;
              panel = "dedicated";
              reveal = "always";
            };
            group = "none";
            problemMatcher = [ ];
          }
          {
            type = "shell";
            label = "deadnix workspace";
            command = lib.concatStringsSep " | " [
              "${pkgs.findutils}/bin/find \"\${workspaceFolder}\" -name '*.nix' -and ! -name 'hardware-configuration.nix'"
              "${pkgs.findutils}/bin/xargs ${pkgs.deadnix}/bin/deadnix"
            ];
            presentation = {
              clear = true;
              focus = true;
              panel = "dedicated";
              reveal = "always";
            };
            group = "none";
            problemMatcher = [ ];
          }
          {
            type = "shell";
            label = "nixfmt workspace";
            command = ''${pkgs.nixfmt-tree}/bin/treefmt "''${workspaceFolder}"'';
            presentation = {
              clear = true;
              close = true;
              panel = "dedicated";
              reveal = "silent";
            };
            group = "none";
            problemMatcher = [ ];
          }
        ];
      };

      userSettings = lib.mkMerge [
        {
          "cSpell.enabledFileTypes"."*" = true;
          "cSpell.userWords" = [
            "horiguchi"
            "rhoriguchi"
            "xxlpitu"
          ];
          "editor.bracketPairColorization.enabled" = true;
          "editor.defaultColorDecorators" = "auto";
          "editor.fontFamily" = "JetBrainsMono Nerd Font";
          "editor.formatOnSave" = true;
          "editor.guides.bracketPairs" = true;
          "editor.insertSpaces" = true;
          "editor.linkedEditing" = true;
          "editor.renderWhitespace" = "trailing";
          "editor.suggestSelection" = "first";
          "editor.tabSize" = 4;
          "editor.tokenColorCustomizations".comments = colors.extra.comment;
          "editor.unicodeHighlight.includeComments" = true;
          "errorLens.excludeByMessage" = [
            "Unknown word"
          ];
          "explorer.compactFolders" = false;
          "explorer.confirmDelete" = false;
          "explorer.confirmDragAndDrop" = false;
          "explorer.confirmPasteNative" = false;
          "explorer.fileNesting.enabled" = true;
          "explorer.fileNesting.expand" = false;
          "files.associations" = {
            "*.hcl" = "terraform";
            "*.jinja2" = "jinja";
          };
          "files.autoSave" = "onFocusChange";
          "files.exclude" = {
            "**/__pychache__" = true;
            "**/.classpath" = true;
            "**/.deploy-gc" = true;
            "**/.DS_Store" = true;
            "**/.factorypath" = true;
            "**/.git-crypt" = true;
            "**/.git" = true;
            "**/.hg" = true;
            "**/.idea" = true;
            "**/.lycheecache" = true;
            "**/.pre-commit-config.yaml" = true;
            "**/.project" = true;
            "**/.settings" = true;
            "**/.svn" = true;
            "**/CVS" = true;
          };
          "files.insertFinalNewline" = true;
          "files.readonlyInclude" = {
            "**/.gen" = true;
            "**/flake.lock" = true;
            "**/node_modules" = true;
            "**/package-lock.json" = true;
            "**/pnpm-lock.yaml" = true;
            "**/poetry.lock" = true;
            "**/target" = true;
            "**/uv.lock" = true;
          };
          "files.trimTrailingWhitespace" = true;
          "git.autofetch" = "all";
          "githubPullRequests.terminalLinksHandler" = "github";
          "js/ts.inlayHints.parameterNames.enabled" = "all";
          "js/ts.updateImportsOnFileMove.enabled" = "always";
          "js/ts.updateImportsOnPaste.enabled" = true;
          "keyboard.dispatch" = "keyCode";
          "nix.formatterPath" = [
            "${pkgs.nixfmt}/bin/nixfmt"
            "-"
          ];
          "peacock.affectActivityBar" = true;
          "peacock.affectStatusBar" = true;
          "peacock.affectTitleBar" = false;
          "peacock.elementAdjustments" = {
            activityBar = "none";
            statusBar = "darken";
            titleBar = "none";
          };
          "peacock.favoriteColors" = [
            {
              name = "NixOS";
              value = "#82BFE0";
            }
          ]
          ++ lib.pipe colors.normal [
            (lib.mapAttrsToList (
              key: value: {
                name = lib.toSentenceCase key;
                inherit value;
              }
            ))

            (lib.sort (a: b: a.name < b.name))
          ];
          "peacock.showColorInStatusBar" = false;
          "security.workspace.trust.enabled" = false;
          "svg.preview.autoShow" = true;
          "telemetry.telemetryLevel" = "off";
          "terminal.integrated.defaultProfile.linux" = "zsh";
          "terminal.integrated.enableMultiLinePasteWarning" = "never";
          "terminal.integrated.fontFamily" = "RobotoMono Nerd Font";
          "terminal.integrated.profiles.linux" = {
            sh.path = "${pkgs.bashInteractive}/bin/sh";
            bash.path = "${config.programs.bash.package}/bin/bash";
            fish = lib.mkIf config.programs.fish.enable {
              path = "${config.programs.fish.package}/bin/fish";
            };
            zsh = lib.mkIf config.programs.zsh.enable {
              path = "${config.programs.zsh.package}/bin/zsh";
            };
          };
          "terminal.integrated.shellIntegration.enabled" = false;
          "terminal.integrated.smoothScrolling" = true;
          "todo-tree.highlights.customHighlight" = {
            "[ ]" = {
              "hideFromStatusBar" = true;
              "hideFromTree" = true;
              "type" = "none";
            };
            "[x]" = {
              "hideFromStatusBar" = true;
              "hideFromTree" = true;
              "type" = "none";
            };
          };
          "todo-tree.highlights.defaultHighlight" = {
            fontWeight = "bold";
            foreground = "${colors.normal.green}";
            type = "text-and-comment";
          };
          "todo-tree.general.tags" = [
            "[ ]"
            "[x]"
            "BUG"
            "FIXME"
            "HACK"
            "TODO"
            "XXX"
          ];
          "todo-tree.regex.regexCaseSensitive" = false;
          "todo-tree.tree.expanded" = true;
          "todo-tree.tree.showCountsInTree" = true;
          "update.showReleaseNotes" = false;
          "window.autoDetectColorScheme" = true;
          "window.newWindowDimensions" = "maximized";
          "window.openFoldersInNewWindow" = "on";
          "window.restoreFullscreen" = false;
          "window.zoomLevel" = 0;
          "workbench.colorTheme" = "Light+";
          "workbench.editor.highlightModifiedTabs" = true;
          "workbench.editor.restoreViewState" = true;
          "workbench.editorAssociations" = {
            "*.md" = "vscode.markdown.preview.editor";
            "git-rebase-todo" = "default";
          };
          "workbench.iconTheme" = "material-icon-theme";
          "workbench.list.smoothScrolling" = true;
          "workbench.preferredDarkColorTheme" = "Dark+";
          "workbench.preferredLightColorTheme" = "Light+";
          "workbench.startupEditor" = "none";
          "[html]"."editor.defaultFormatter" = "vscode.html-language-features";
          "[json]" = {
            "editor.defaultFormatter" = "vscode.json-language-features";
            "editor.tabSize" = 2;
          };
          "[jsonc]"."editor.defaultFormatter" = "vscode.json-language-features";
          "[latex]" = {
            "editor.wordWrap" = "wordWrapColumn";
            "editor.wordWrapColumn" = 120;
          };
          "[markdown]"."editor.tabSize" = 2;
          "[nix]" = {
            "editor.defaultFormatter" = "jnoortheen.nix-ide";
            "editor.tabSize" = 2;
          };
          "[python]"."editor.defaultFormatter" = "ms-python.black-formatter";
          "[terraform]"."editor.tabSize" = 2;
          "[typescript]"."editor.tabSize" = 2;
          "[yaml]" = {
            "editor.defaultFormatter" = "redhat.vscode-yaml";
            "editor.tabSize" = 2;
          };
        }
        (lib.mkIf osConfig.programs.npm.enable {
          "prettier.singleQuote" = true;
          "prettier.trailingComma" = "es5";
          "[javascript]"."editor.defaultFormatter" = "esbenp.prettier-vscode";
          "[typescript]" = {
            "editor.defaultFormatter" = "esbenp.prettier-vscode";
            "editor.tabSize" = 2;
          };
          "[typescriptreact]"."editor.defaultFormatter" = "esbenp.prettier-vscode";
        })
      ];

      keybindings = [
        {
          command = "editor.action.commentLine";
          key = "ctrl+numpad_divide";
          when = "editorTextFocus && !editorReadonly";
        }
        {
          command = "editor.action.commentLine";
          key = "ctrl+/";
          when = "editorTextFocus && !editorReadonly";
        }
        {
          command = "editor.action.copyLinesDownAction";
          key = "ctrl+d";
          when = "editorTextFocus && !editorReadonly";
        }
        {
          command = "editor.action.startFindReplaceAction";
          key = "ctrl+r";
          when = "editorFocus || editorIsOpen";
        }
        {
          command = "workbench.action.replaceInFiles";
          key = "ctrl+shift+r";
        }
        {
          command = "workbench.action.terminal.focusFind";
          key = "ctrl+shift+f";
          when = "terminalFindFocused && terminalHasBeenCreated || terminalFindFocused && terminalProcessSupported || terminalFocus && terminalHasBeenCreated || terminalFocus && terminalProcessSupported";
        }
        {
          command = "workbench.action.terminal.focusNext";
          key = "ctrl+shift+down";
          when = "terminalFocus && terminalHasBeenCreated && !terminalEditorFocus || terminalFocus && terminalProcessSupported && !terminalEditorFocus";
        }
        {
          command = "workbench.action.terminal.focusNextPane";
          key = "ctrl+shift+right";
          when = "terminalFocus && terminalHasBeenCreated || terminalFocus && terminalProcessSupported";
        }
        {
          command = "workbench.action.terminal.focusPrevious";
          key = "ctrl+shift+up";
          when = "terminalFocus && terminalHasBeenCreated && !terminalEditorFocus || terminalFocus && terminalProcessSupported && !terminalEditorFocus";
        }
        {
          command = "workbench.action.terminal.focusPreviousPane";
          key = "ctrl+shift+left";
          when = "terminalFocus && terminalHasBeenCreated || terminalFocus && terminalProcessSupported";
        }
        {
          command = "workbench.action.terminal.new";
          key = "ctrl+shift+t";
        }
        {
          command = "workbench.action.terminal.split";
          key = "ctrl+shift+t";
          when = "terminalFocus && terminalProcessSupported || terminalFocus && terminalWebExtensionContributedProfile";
        }

        {
          command = "-workbench.action.terminal.openNativeConsole";
          key = "";
        }
      ];
    };
  };
}
