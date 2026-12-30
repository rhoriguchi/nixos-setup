{
  colors,
  config,
  lib,
  osConfig,
  pkgs,
  ...
}:
let
  jsonFormat = pkgs.formats.json { };
  yamlFormat = pkgs.formats.yaml { };

  homeDirectory = config.home.homeDirectory;

  lspPkgs = [
    pkgs.nixd
    pkgs.yaml-language-server
  ]
  ++ lib.optional osConfig.programs.java.enable pkgs.jdt-language-server
  ++ lib.optionals osConfig.programs.npm.enable [
    pkgs.typescript-language-server
    pkgs.angular-language-server
  ];

  agentJail = import ./jail.nix {
    inherit
      config
      lib
      osConfig
      pkgs
      ;
  };

  # Only the sloppy and magic edit modes reject calls spanning repositories.
  ompUnwrapped = pkgs.writeShellScriptBin "omp" ''
    PI_EDIT_VARIANT=hashline exec ${pkgs.llm-agents.omp}/bin/omp "$@"
  '';

  ompSandboxed = agentJail.mkJailedAgent {
    package = pkgs.llm-agents.omp;
    unwrappedPackage = ompUnwrapped;

    extraPkgs = lspPkgs ++ lib.optional config.programs.tmux.enable config.programs.tmux.package;

    extraPermissions =
      lib.optionals config.programs.tmux.enable [
        (agentJail.combinators.try-fwd-env "TMUX")
        (agentJail.combinators.try-fwd-env "TMUX_PANE")
        (agentJail.combinators.add-runtime ''
          if [ -n "''${TMUX-}" ] && [ -S "''${TMUX%%,*}" ]; then
            RUNTIME_ARGS+=(--bind "''${TMUX%%,*}" "''${TMUX%%,*}")
          fi
        '')
      ]
      ++ [
        (agentJail.combinators.try-readwrite "${homeDirectory}/.omp")
        (agentJail.combinators.tmpfs "${homeDirectory}/.omp/run/daemon")

        (agentJail.combinators.add-runtime ''
          case "$(realpath "$PWD")" in
            /tmp | /tmp/*)
              RUNTIME_ARGS+=(
                --setenv HINDSIGHT_AUTO_RETAIN 0
                --setenv HINDSIGHT_AUTO_RECALL 0
              )
              ;;
          esac
        '')
      ];
  };

  mcpServers = lib.optionalAttrs config.programs.mcp.enable (
    lib.pipe config.programs.mcp.servers [
      (lib.filterAttrs (name: _: name != "memories"))

      (lib.mapAttrs (
        _: server:
        lib.hm.mcp.transformMcpServer {
          inherit server;
          extraTransforms = [ lib.hm.mcp.addType ];
        }
      ))
    ]
  );

  themeName = "home-manager";

  theme = {
    name = themeName;

    colors = {
      accent = colors.normal.accent;
      border = colors.extra.terminal.border;
      borderAccent = colors.normal.accent;
      borderMuted = colors.bright.black;
      success = colors.normal.green;
      error = colors.normal.red;
      warning = colors.normal.yellow;
      muted = colors.extra.comment;
      dim = colors.bright.black;
      text = "";
      thinkingText = colors.extra.comment;

      selectedBg = colors.extra.tmux.statusBackground;
      userMessageBg = colors.extra.tmux.statusBackground;
      customMessageBg = colors.extra.terminal.background;
      toolPendingBg = colors.extra.terminal.background;
      toolSuccessBg = colors.extra.diff.added;
      toolErrorBg = colors.extra.diff.removed;
      statusLineBg = colors.extra.tmux.statusBackground;

      userMessageText = "";
      customMessageText = "";
      customMessageLabel = colors.normal.accent;
      toolTitle = "";
      toolOutput = colors.extra.comment;

      mdHeading = colors.normal.accent;
      mdLink = colors.normal.accent;
      mdLinkUrl = colors.extra.comment;
      mdCode = colors.normal.cyan;
      mdCodeBlock = colors.normal.cyan;
      mdCodeBlockBorder = colors.extra.terminal.border;
      mdQuote = colors.extra.comment;
      mdQuoteBorder = colors.extra.terminal.border;
      mdHr = colors.extra.terminal.border;
      mdListBullet = colors.normal.accent;

      toolDiffAdded = colors.normal.green;
      toolDiffRemoved = colors.normal.red;
      toolDiffContext = colors.extra.comment;
      syntaxComment = colors.extra.comment;
      syntaxKeyword = colors.normal.white;
      syntaxFunction = colors.normal.blue;
      syntaxVariable = colors.normal.gray;
      syntaxString = colors.normal.green;
      syntaxNumber = colors.normal.white;
      syntaxType = colors.normal.cyan;
      syntaxOperator = colors.normal.white;
      syntaxPunctuation = colors.normal.gray;

      thinkingOff = colors.bright.black;
      thinkingMinimal = colors.extra.terminal.border;
      thinkingLow = colors.normal.cyan;
      thinkingMedium = colors.normal.blue;
      thinkingHigh = colors.normal.accent;
      thinkingXhigh = colors.normal.red;
      thinkingMax = colors.bright.red;
      bashMode = colors.normal.cyan;
      pythonMode = colors.normal.green;
      btwMode = colors.normal.accent;

      statusLineSep = colors.extra.terminal.border;
      statusLineModel = colors.normal.yellow;
      statusLinePath = colors.normal.accent;
      statusLineGitClean = colors.normal.green;
      statusLineGitDirty = colors.normal.yellow;
      statusLineContext = colors.normal.cyan;
      statusLineSpend = colors.normal.cyan;
      statusLineStaged = colors.normal.green;
      statusLineDirty = colors.normal.yellow;
      statusLineUntracked = colors.extra.comment;
      statusLineOutput = "";
      statusLineCost = colors.bright.yellow;
      statusLineSubagents = colors.bright.accent;
    };
  };
in
{
  home = {
    packages = [
      ompSandboxed
    ];

    file = {
      "${homeDirectory}/.omp/agent/extensions/fork-tmux.ts" = lib.mkIf config.programs.tmux.enable {
        text = ''
          import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";

          const quote = (value: string) => "'" + value.replaceAll("'", "'\\'''") + "'";

          const omp = "${ompUnwrapped}/bin/omp";
          const tmux = "${config.programs.tmux.package}/bin/tmux";

          export default function (pi: ExtensionAPI) {
            if (!process.env.TMUX) return;

            pi.registerCommand("fork-tmux", {
              description: "Fork this session into a new tmux window.",
              async handler(_args, ctx) {
                await ctx.sessionManager.flush();

                // The tmux server runs outside any sandbox, so relaunch omp the same
                // way this process was started: jailed wrapper if jailed, else as-is.
                const sessionId = ctx.sessionManager.getSessionId();
                const executable = process.env.JAILED
                  ? "${ompSandboxed}/bin/omp"
                  : omp;
                const command = quote(executable) + " --fork " + quote(sessionId);

                const created = await pi.exec(tmux, [
                  "new-window",
                  "-c",
                  ctx.cwd,
                  command,
                ]);

                if (created.code !== 0) {
                  ctx.ui.notify(
                    "tmux new-window failed: " + created.stderr.trim(),
                    "error",
                  );
                  return;
                }
              },
            });
          }
        '';
      };

      "${homeDirectory}/.omp/agent/extensions/tmux-title.ts" = lib.mkIf config.programs.tmux.enable {
        text = ''
          import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";

          const tmux = "${config.programs.tmux.package}/bin/tmux";

          export default function (pi: ExtensionAPI) {
            const pane = process.env.TMUX_PANE;

            if (!process.env.TMUX || !pane) return;

            const update = async () => {
              const parts = [...(process.env.JAILED ? ["bwrap"] : []), "omp"];
              const title = pi.getSessionName()?.replace(/^\S+\s+[A-Z0-9]+:\s+/, "");
              if (title) parts.push(title);

              await pi.exec(tmux, ["rename-window", "-t", pane, parts.join(":")]);
            };

            for (const event of [
              "session_start",
              "session_switch",
              "agent_end",
            ] as const) {
              pi.on(event, update);
            }

            pi.on("session_shutdown", async () => {
              await pi.exec(tmux, [
                "set-option",
                "-w",
                "-t",
                pane,
                "automatic-rename",
                "on",
              ]);
            });
          }
        '';
      };

      "${homeDirectory}/.omp/agent/extensions/unwrap.ts" = lib.mkIf config.programs.tmux.enable {
        text = ''
          import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";

          const quote = (value: string) => "'" + value.replaceAll("'", "'\\'''") + "'";

          const omp = "${ompUnwrapped}/bin/omp";
          const tmux = "${config.programs.tmux.package}/bin/tmux";

          export default function (pi: ExtensionAPI) {
            if (!process.env.TMUX) return;

            pi.registerCommand("unwrap", {
              description: "Relaunch this session unjailed in the same tmux pane.",
              async handler(_args, ctx) {
                if (!process.env.JAILED) return;

                const pane = process.env.TMUX_PANE;
                if (!pane) return;

                await ctx.sessionManager.flush();

                const command =
                  quote(omp) + " --resume " + quote(ctx.sessionManager.getSessionId());

                const respawned = await pi.exec(tmux, [
                  "respawn-pane",
                  "-k",
                  "-t",
                  pane,
                  "-c",
                  ctx.cwd,
                  command,
                ]);

                if (respawned.code !== 0) {
                  ctx.ui.notify(
                    "tmux respawn-pane failed: " + respawned.stderr.trim(),
                    "error",
                  );
                }
              },
            });
          }
        '';
      };

      "${homeDirectory}/.omp/agent/extensions/private-judge-off.ts".text = ''
        import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
        import { getModelPreset } from "@oh-my-pi/pi-coding-agent/config/model-presets";
        import { lookup } from "@oh-my-pi/pi-coding-agent/config/registry";

        export default function (pi: ExtensionAPI) {
          const noJudge = lookup("models.noJudge");

          let applied = false;

          const isPrivate = () => {
            const privatePreset = getModelPreset(pi.pi.settings, "private");
            if (privatePreset.kind !== "found") return false;

            const activeRoles = pi.pi.settings.getModelRoles();

            return Object.entries(privatePreset.preset.modelRoles).every(
              ([role, model]) => role === "judge" || activeRoles[role] === model,
            );
          };

          const sync = () => {
            if (!noJudge) return;

            if (isPrivate()) {
              if (!applied) {
                if (noJudge.provenance(pi.pi.settings) === "runtime") return;

                noJudge.override(pi.pi.settings, true);
                applied = true;
              }
            } else if (applied) {
              noJudge.clearOverride(pi.pi.settings);
              applied = false;
            }
          };

          pi.on("session_start", async (_event, ctx) => {
            if (!noJudge) {
              ctx.ui.notify("private-judge-off: models.noJudge not found", "error");
              return;
            }

            sync();
          });
          pi.on("input", async () => sync());
          pi.on("before_agent_start", async () => sync());
          pi.on("turn_start", async () => sync());
        }
      '';

      "${homeDirectory}/.omp/agent/config.yml".source = yamlFormat.generate "config.yml" {
        setupVersion = 3;

        theme = {
          dark = themeName;
          light = themeName;
        };

        advisor.enabled = true;
        display.showTokenUsage = true;
        github.enabled = true;
        treeFilterMode = "all";
        startup.checkUpdate = false;
        retry.fallbackChains.judge = [ ];

        compaction.handoffSaveToDisk = true;

        memory.backend = "hindsight";
        hindsight = {
          apiUrl = "http://xxlpitu-tier.tailnet:8888";
          bankId = "ai-harness";
        };

        dev.autoqa = false;

        # Needs TypeSafe API key
        defaultThinkingLevel = "auto";
        prewalk.auto = "suggest";
        task = {
          autoParallel = "suggest";
          maxRecursionDepth = -1;
        };

        modelRoles = {
          default = "anthropic/claude-sonnet-5-6";
          commit = "anthropic/claude-haiku-5-5";
          advisor = "anthropic/claude-haiku-5-5";
          smol = "anthropic/claude-haiku-5-5";

          judge = "typesafe/jev-latest";
        };

        modelPresets.private = {
          defaultThinkingLevel = "medium";

          modelRoles = {
            default = "strata/qwen4-35b-a3b-compact";
            commit = "strata/qwen4-35b-a3b-compact";
            advisor = "llama-cpp/gemma3:1b";
            smol = "strata/qwen4-35b-a3b-compact";

            judge = "strata/qwen4-35b-a3b-compact";
          };
        };

        skills.customDirectories = [
          "${pkgs.skills.ponytail}/skills"
        ];
      };

      "${homeDirectory}/.omp/agent/models.yml".source = yamlFormat.generate "models.yml" {
        providers = {
          strata = {
            baseUrl = "http://xxlpitu-tier.tailnet:11434/v1";
            api = "openai-completions";
            apiKey = "!cat ${config.programs.llm.apiKeyFile}";

            compat = {
              supportsReasoningEffort = true;
              reasoningDisableMode = "none-effort";
            };

            models = [
              {
                id = "qwen4-35b-a3b-compact";
                name = "Qwen4 35B A3B";
                reasoning = true;
                input = [
                  "text"
                  "image"
                ];
                contextWindow = 128 * 1024;
                maxTokens = 16 * 1024;
              }
            ];
          };

          llama-cpp = {
            baseUrl = "http://xxlpitu-tier.tailnet:11435/v1";
            api = "openai-completions";
            apiKey = "!cat ${config.programs.llm.apiKeyFile}";
            models = [
              {
                id = "gemma3:1b";
                name = "Gemma 3 1B";
                input = [ "text" ];
                contextWindow = 32 * 1024;
                maxTokens = 4 * 1024;
              }
            ];
          };
        };
      };

      "${homeDirectory}/.omp/agent/themes/${themeName}.json".source =
        jsonFormat.generate "${themeName}.json" theme;

      "${homeDirectory}/.omp/agent/mcp.json" = lib.mkIf (mcpServers != { }) {
        source = jsonFormat.generate "mcp.json" { inherit mcpServers; };
      };

      "${homeDirectory}/.omp/agent/lsp.json".source = jsonFormat.generate "lsp.json" {
        servers = {
          # Cold nixd evaluation of a multi-input flake regularly exceeds the
          # default 5s startup warmup, dropping it from auto-detection.
          nixd.warmupTimeoutMs = 30 * 1000;
        }
        // lib.optionalAttrs osConfig.programs.npm.enable {
          angular-language-server = {
            command = "ngserver";
            args = [ "--stdio" ];
            fileTypes = [ ".html" ];
            rootMarkers = [ "angular.json" ];
          };
        };
      };
    };
  };
}
