{
  config,
  lib,
  pkgs,
  ...
}:
let
  chatModel = "gemma4:12b";
  taskModel = "gemma3:1b";

  webuiPort = 8780;
  hindsightProxyPort = 8781;
  nixosMcpPort = 8782;
  webLoaderPort = 8783;
  searxngPort = 8784;
  flaresolverrPort = 8785;

  hindsightApiUrl = "http://127.0.0.1:${config.systemd.services.hindsight.environment.HINDSIGHT_API_PORT}";

  hindsightBankPrefix = "open-webui-";
  hindsightBooksBank = "books";

  hindsightUserNamePattern = "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$";

  # The books bank is shared and written by the sync only, so the MCP is limited to read tools
  hindsightBooksReadTools =
    let
      readOnlyPrefixes = [
        "list_"
        "get_"
        "search_"
      ];

      readOnlyTools = [
        "recall"
        "reflect"
      ];

      source = lib.readFile "${pkgs.llm-agents.hindsight.src}/hindsight-api-slim/hindsight_api/api/mcp.py";

      tools = lib.pipe source [
        (lib.splitString "_SINGLE_BANK_TOOLS: frozenset[str] = frozenset(")
        (parts: lib.elemAt parts 1)
        (lib.splitString "\n    )")
        lib.head
        (lib.splitString "\n")
        (map (line: lib.match "[[:space:]]*\"([a-z_]+)\",.*" line))
        (lib.filter (match: match != null))
        lib.concatLists
      ];
    in
    assert lib.assertMsg (lib.all (tool: lib.elem tool tools)
      readOnlyTools
    ) "Failed to extract the Hindsight MCP tools, review ${pkgs.llm-agents.hindsight.src}";
    lib.filter (
      tool: lib.elem tool readOnlyTools || lib.any (prefix: lib.hasPrefix prefix tool) readOnlyPrefixes
    ) tools;

  publicAccessGrants = [
    {
      principal_type = "user";
      principal_id = "*";
      permission = "read";
    }
  ];

  defaultSelectedMcps = [
    "memories"
    "github"
    "nixos"
  ];

  disabledBuiltinTools =
    let
      enabledCategories = [
        "code_interpreter"
        "files"
        "subagents"
        "time"
        "web_search"
      ];

      source = lib.readFile "${config.services.open-webui.package.src}/backend/open_webui/utils/tools.py";

      categories = lib.pipe source [
        (lib.splitString "is_builtin_tool_enabled('")
        lib.tail
        (map (part: lib.head (lib.splitString "'" part)))
        lib.unique
      ];
    in
    assert lib.assertMsg (lib.all (category: lib.elem category categories) enabledCategories)
      "Failed to extract the Open WebUI builtin tool categories, review ${config.services.open-webui.package.src}";
    lib.pipe categories [
      (lib.filter (category: !(lib.elem category enabledCategories)))
      (categories: lib.genAttrs categories (_: false))
    ];

  mcps = {
    memories = {
      type = "mcp";
      url = "http://127.0.0.1:${toString hindsightProxyPort}/mcp/";
      path = "";

      auth_type = "none";
      key = "";
      headers."X-Open-WebUI-User-Name" = "{{USER_NAME}}";

      config = {
        enable = true;

        access_grants = publicAccessGrants;
      };

      info = {
        id = "memories";
        name = "Memories";
        description = "Your personal long-term memory (retain/recall/reflect)";
      };
    };

    books = {
      type = "mcp";
      url = "${hindsightApiUrl}/mcp/${hindsightBooksBank}/";
      path = "";

      auth_type = "none";
      key = "";

      config = {
        enable = true;
        function_name_filter_list = lib.concatStringsSep "," hindsightBooksReadTools;

        access_grants = publicAccessGrants;
      };

      info = {
        id = "books";
        name = "Books";
        description = "Ask questions about the books currently being read";
      };
    };

    github = {
      type = "mcp";
      url = "https://api.githubcopilot.com/mcp/readonly";
      path = "";

      auth_type = "bearer";
      key = config.sops.placeholder."services/open-webui/githubToken";

      config = {
        enable = true;

        access_grants = publicAccessGrants;
      };

      info = {
        id = "github";
        name = "GitHub";
        description = "Read-only access to public GitHub repositories";
      };
    };

    nixos = {
      type = "mcp";
      url = "http://127.0.0.1:${toString nixosMcpPort}/mcp";
      path = "";

      auth_type = "none";
      key = "";

      config = {
        enable = true;

        access_grants = publicAccessGrants;
      };

      info = {
        id = "nixos";
        name = "NixOS";
        description = "Search NixOS packages, options, Home Manager and nixpkgs docs";
      };
    };
  };

  hindsightSyncScript =
    pkgs.writers.writePython3 "open-webui-hindsight-sync"
      {
        libraries = [ pkgs.python3Packages.hindsight-common ];

        flakeIgnore = [ "E501" ];
      }
      (
        lib.readFile (
          pkgs.replaceVars ./hindsight-sync/script.py {
            databasePath = "${config.services.open-webui.stateDir}/data/webui.db";
            inherit hindsightApiUrl;

            bankPrefix = hindsightBankPrefix;
            userNamePattern = hindsightUserNamePattern;

            profileQuery = lib.toJSON (lib.removeSuffix "\n" (lib.readFile ./hindsight-sync/profile-query.md));
          }
        )
      );

  webLoaderScript =
    pkgs.writers.writePython3 "open-webui-web-loader"
      {
        libraries = [ pkgs.python3Packages.trafilatura ];

        flakeIgnore = [ "E501" ];
      }
      (
        lib.readFile (
          pkgs.replaceVars ./web-loader/script.py {
            listenPort = toString webLoaderPort;
            flaresolverrUrl = "http://127.0.0.1:${toString flaresolverrPort}/v1";
          }
        )
      );

  pyodideLock = lib.importJSON "${config.services.open-webui.package.frontend}/share/open-webui/pyodide/pyodide-lock.json";

  setupScript =
    pkgs.writers.writePython3 "open-webui-setup"
      {
        flakeIgnore = [ "E501" ];
      }
      (
        lib.readFile (
          pkgs.replaceVars ./setup.py {
            databasePath = "${config.services.open-webui.stateDir}/data/webui.db";
            modelId = chatModel;

            systemPrompt = lib.toJSON (
              lib.removeSuffix "\n" (
                lib.readFile (
                  pkgs.replaceVars ./system-prompt.md {
                    pythonVersion = lib.versions.majorMinor pyodideLock.info.python;
                    pythonPackages = lib.pipe pyodideLock.packages [
                      lib.attrValues
                      (lib.filter (package: package.package_type == "package" && !(lib.hasSuffix "-tests" package.name)))
                      (lib.sortOn (package: lib.toLower package.name))
                      (lib.concatMapStringsSep "\n" (package: "- ${package.name} ${package.version}"))
                    ];
                  }
                )
              )
            );
          }
        )
      );
in
{
  assertions = [
    {
      assertion = lib.elem chatModel config.services.ollama.loadModels;
      message = "open-webui chat model ${chatModel} is not in services.ollama.loadModels";
    }
    {
      assertion = lib.elem taskModel config.services.ollama.loadModels;
      message = "open-webui task model ${taskModel} is not in services.ollama.loadModels";
    }
  ];

  sops = {
    secrets = {
      "services/authelia/oidc/clientSecrets/open-webui/secret" = { };
      "services/open-webui/githubToken" = { };
      "services/searx/secretKey" = { };

      "searx+services/searx/metricsPassword".key = "services/searx/metricsPassword";

      "netdata+services/searx/metricsPassword" = {
        key = "services/searx/metricsPassword";

        owner = config.services.netdata.user;

        restartUnits = [ config.systemd.services.netdata.name ];
      };
    };

    templates = {
      "services.open-webui.environmentFile" = {
        content = ''
          OAUTH_CLIENT_SECRET=${
            config.sops.placeholder."services/authelia/oidc/clientSecrets/open-webui/secret"
          }

          TOOL_SERVER_CONNECTIONS='${lib.toJSON (lib.attrValues mcps)}'
        '';

        restartUnits = [ config.systemd.services.open-webui.name ];
      };

      "services.searx.environmentFile" = {
        content = ''
          SEARX_SECRET_KEY=${config.sops.placeholder."services/searx/secretKey"}
          SEARX_METRICS_PASSWORD=${config.sops.placeholder."searx+services/searx/metricsPassword"}
        '';

        restartUnits = [
          config.systemd.services.searx-init.name
          config.systemd.services.searx.name
        ];
      };
    };
  };

  services = {
    open-webui = {
      enable = true;

      environmentFile = config.sops.templates."services.open-webui.environmentFile".path;

      port = webuiPort;

      environment = {
        ENABLE_OLLAMA_API = "True";
        OLLAMA_BASE_URL = "http://127.0.0.1:${toString config.services.prometheus.exporters.ollama.port}";
        ENABLE_OPENAI_API = "False";
        DEFAULT_MODELS = chatModel;

        DEFAULT_MODEL_METADATA = lib.toJSON {
          defaultFeatureIds = [
            "code_interpreter"
            "web_search"
          ];

          toolIds = lib.pipe defaultSelectedMcps [
            (map (name: mcps.${name}.info.id))
            (map (id: "server:mcp:${id}"))
          ];

          builtinTools = disabledBuiltinTools;
        };

        ENABLE_PERSISTENT_CONFIG = "False";

        WEBUI_URL = "https://chat.00a.ch";

        ENABLE_OAUTH_SIGNUP = "True";
        OAUTH_MERGE_ACCOUNTS_BY_EMAIL = "True";
        OAUTH_CLIENT_ID = "open-webui";
        OPENID_PROVIDER_URL = "https://authelia.00a.ch/.well-known/openid-configuration";
        OAUTH_PROVIDER_NAME = "Authelia";
        OAUTH_SCOPES = lib.concatStringsSep " " [
          "openid"
          "email"
          "profile"
          "groups"
        ];
        OAUTH_CODE_CHALLENGE_METHOD = "S256";
        OAUTH_USERNAME_CLAIM = "preferred_username";
        OAUTH_UPDATE_NAME_ON_LOGIN = "True";
        ENABLE_OAUTH_ROLE_MANAGEMENT = "True";
        OAUTH_ROLES_CLAIM = "groups";
        OAUTH_ALLOWED_ROLES = "open-webui,admin";
        OAUTH_ADMIN_ROLES = "admin";
        OAUTH_AUTO_REDIRECT = "True";

        ENABLE_LOGIN_FORM = "False";
        ENABLE_PASSWORD_AUTH = "False";
        DEFAULT_USER_ROLE = "user";

        ENABLE_WEB_SEARCH = "True";
        WEB_SEARCH_ENGINE = "searxng";
        SEARXNG_QUERY_URL = "http://127.0.0.1:${toString searxngPort}/search";
        WEB_LOADER_ENGINE = "external";
        EXTERNAL_WEB_LOADER_URL = "http://127.0.0.1:${toString webLoaderPort}/";
        BYPASS_WEB_SEARCH_EMBEDDING_AND_RETRIEVAL = "True";

        ENABLE_CODE_INTERPRETER = "True";
        CODE_INTERPRETER_ENGINE = "pyodide";

        ENABLE_CODE_EXECUTION = "False";
        ENABLE_MEMORIES = "False";
        ENABLE_NOTES = "False";
        ENABLE_CALENDAR = "False";
        ENABLE_AUTOMATIONS = "False";
        ENABLE_IMAGE_GENERATION = "False";
        ENABLE_COMMUNITY_SHARING = "True";

        TASK_MODEL = taskModel;
        ENABLE_TITLE_GENERATION = "True";
        ENABLE_TAGS_GENERATION = "True";
        ENABLE_FOLLOW_UP_GENERATION = "True";
        ENABLE_AUTOCOMPLETE_GENERATION = "False";

        SCARF_NO_ANALYTICS = "True";
        DO_NOT_TRACK = "True";
        ANONYMIZED_TELEMETRY = "False";

        ENABLE_VERSION_UPDATE_CHECK = "False";
      };
    };

    custom-netdata.extraPrometheusJobs = [
      {
        name = "SearXNG";
        url = "http://127.0.0.1:${toString searxngPort}/metrics";
        password = "\${file:${config.sops.secrets."netdata+services/searx/metricsPassword".path}}";
      }
    ];

    flaresolverr.instances.open-webui.port = flaresolverrPort;

    searx = {
      enable = true;

      environmentFile = config.sops.templates."services.searx.environmentFile".path;

      settings = {
        general.open_metrics = "$SEARX_METRICS_PASSWORD";

        server = {
          bind_address = "127.0.0.1";
          port = searxngPort;
          secret_key = "$SEARX_SECRET_KEY";
        };

        search.formats = [
          "html"
          "json"
        ];

        engines = [
          {
            name = "brave";
            disabled = false;
          }
          {
            name = "bing";
            disabled = false;
          }
        ];
      };
    };

    infomaniak = {
      enable = true;

      hostnames = [ "chat.00a.ch" ];
    };

    nginx.virtualHosts = {
      "chat.00a.ch" = {
        enableACME = true;
        forceSSL = true;

        locations = {
          "/" = {
            proxyPass = "http://127.0.0.1:${toString webuiPort}";

            proxyWebsockets = true;

            extraConfig = ''
              proxy_buffering off;
              proxy_read_timeout ${toString (60 * 5)}s;
            '';
          };

          "/api/v1/auths/update/profile".return = 403;
        };
      };

      "open-webui-hindsight" = {
        listen = [
          {
            addr = "127.0.0.1";
            port = hindsightProxyPort;
          }
        ];

        extraConfig = ''
          access_log off;
        '';

        locations = {
          "/mcp/" = {
            proxyPass = "${hindsightApiUrl}/mcp/$hindsight_bank/";

            extraConfig = ''
              if ($http_x_open_webui_user_name !~ "${hindsightUserNamePattern}") {
                return 403;
              }
              set $hindsight_bank "${hindsightBankPrefix}$http_x_open_webui_user_name";

              proxy_http_version 1.1;
              proxy_buffering off;
              proxy_read_timeout ${toString (60 * 5)}s;
            '';
          };

          "/".return = 404;
        };
      };
    };
  };

  systemd.services = {
    open-webui-mcp-nixos = {
      wantedBy = [ "multi-user.target" ];

      environment = {
        MCP_NIXOS_TRANSPORT = "http";
        MCP_NIXOS_HOST = "127.0.0.1";
        MCP_NIXOS_PORT = toString nixosMcpPort;
        MCP_NIXOS_STATELESS_HTTP = "true";
      };

      serviceConfig = {
        ExecStart = "${pkgs.mcp-nixos}/bin/mcp-nixos";

        DynamicUser = true;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };

    open-webui-web-loader = {
      wantedBy = [ "multi-user.target" ];

      wants = [
        "${config.virtualisation.oci-containers.containers.flaresolverr-open-webui.serviceName}.service"
      ];
      after = [
        "${config.virtualisation.oci-containers.containers.flaresolverr-open-webui.serviceName}.service"
      ];

      script = "${webLoaderScript}";

      serviceConfig = {
        DynamicUser = true;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
      };
    };

    open-webui-hindsight-sync = {
      wants = [ config.systemd.services.hindsight.name ];
      after = [ config.systemd.services.hindsight.name ];

      script = "${hindsightSyncScript}";

      startAt = "*:0/5";

      serviceConfig = {
        Type = "oneshot";

        StateDirectory = "open-webui-hindsight-sync";

        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "full";
        ProtectHome = true;
      };
    };

    open-webui-setup = {
      wants = [ config.systemd.services.open-webui.name ];
      after = [ config.systemd.services.open-webui.name ];

      script = "${setupScript}";

      startAt = "*:0/5";

      serviceConfig = {
        Type = "oneshot";

        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "full";
        ProtectHome = true;
      };
    };
  };
}
