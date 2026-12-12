{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.hindsight;

  controlPlane = pkgs.llm-agents.hindsight-control-plane;

  hardening = {
    User = "hindsight";
    Group = "hindsight";
    Restart = "on-failure";
    RestartSec = 5;

    CapabilityBoundingSet = "";
    AmbientCapabilities = "";
    NoNewPrivileges = true;
    LockPersonality = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    ProtectProc = "invisible";
    ProtectClock = true;
    ProtectControlGroups = true;
    ProtectHostname = true;
    ProtectKernelLogs = true;
    ProtectKernelModules = true;
    ProtectKernelTunables = true;
    RemoveIPC = true;
    RestrictAddressFamilies = [
      "AF_UNIX"
      "AF_INET"
      "AF_INET6"
    ];
    RestrictNamespaces = true;
    RestrictRealtime = true;
    RestrictSUIDSGID = true;
    SystemCallArchitectures = "native";
    SystemCallFilter = [
      "@system-service"
      "~@privileged"
    ];
    UMask = "0077";
  };

  bankValidators = pkgs.runCommand "hindsight-bank-validators" { } ''
    install -D ${./hindsight/bank-validators.py} $out/hindsight_bank_validators.py
  '';

  hindsight = pkgs.llm-agents.hindsight.overridePythonAttrs (old: {
    # Upstream leaves torch out of the default closure; the default `local`
    # embeddings/reranker providers need it.
    dependencies = old.dependencies ++ old.optional-dependencies.local-ml;
  });
in
{
  options.services.hindsight = {
    enable = lib.mkEnableOption "Hindsight";
    port = lib.mkOption {
      type = lib.types.port;
      default = 8888;
    };
    controlPlanePort = lib.mkOption {
      type = lib.types.port;
      default = 9999;
    };
    llm = lib.mkOption {
      type = lib.types.submodule {
        options = {
          model = lib.mkOption {
            type = lib.types.nonEmptyStr;
          };
          baseUrl = lib.mkOption {
            type = lib.types.nonEmptyStr;
          };
        };
      };
    };
    bankValidators = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = { };
      description = "Python file per Hindsight bank that defines a `Validator` class. Its `validate_mental_model_candidate(ctx)` accepts or rejects (with `retry = true` to redraft) the pages the bank generates";
    };
    environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
    };
  };

  config = lib.mkIf cfg.enable {
    users = {
      users.hindsight = {
        isSystemUser = true;
        group = "hindsight";
        home = "/var/lib/hindsight";
      };

      groups.hindsight = { };
    };

    services.postgresql = {
      enable = true;

      extensions = ps: [ ps.pgvector ];

      ensureDatabases = [ "hindsight" ];
      ensureUsers = [
        {
          name = "hindsight";
          ensureDBOwnership = true;
        }
      ];
    };

    systemd.services = {
      # pgvector's control file is not `trusted`, so the unprivileged hindsight
      # role cannot CREATE EXTENSION. Hindsight skips CREATE when pg_extension
      # already lists it (hindsight_api/_pg_extensions.py:create_extension).
      # postgresql-setup runs as the postgres superuser after
      # ensureDatabases/ensureUsers.
      postgresql-setup.script = lib.mkAfter ''
        psql -d hindsight -v ON_ERROR_STOP=1 -c 'CREATE EXTENSION IF NOT EXISTS vector' -c 'CREATE EXTENSION IF NOT EXISTS pg_trgm'
      '';

      hindsight = {
        wantedBy = [ "multi-user.target" ];
        requires = [ config.systemd.services.postgresql-setup.name ];
        after = [ config.systemd.services.postgresql-setup.name ];

        environment = {
          HINDSIGHT_API_HOST = "0.0.0.0";
          HINDSIGHT_API_PORT = toString cfg.port;

          HINDSIGHT_API_DATABASE_URL = "postgresql://hindsight@/hindsight?host=/run/postgresql";

          HINDSIGHT_API_LLM_PROVIDER = "ollama";
          HINDSIGHT_API_LLM_BASE_URL = cfg.llm.baseUrl;
          HINDSIGHT_API_LLM_MODEL = cfg.llm.model;

          PYTHONPATH = "${bankValidators}";
          HINDSIGHT_API_OPERATION_VALIDATOR_EXTENSION = "hindsight_bank_validators:BankValidators";
          HINDSIGHT_API_OPERATION_VALIDATOR_BANKS = lib.toJSON cfg.bankValidators;

          # Embeddings/reranker providers default to `local`.
          HF_HOME = "/var/cache/hindsight/huggingface";
          HOME = "/var/lib/hindsight";
        }
        // cfg.environment;

        serviceConfig = lib.mkMerge [
          hardening

          {
            ExecStart = "${hindsight}/bin/hindsight-api";
            StateDirectory = "hindsight";
            CacheDirectory = "hindsight";
            WorkingDirectory = "/var/lib/hindsight";
          }
        ];
      };

      hindsight-control-plane = {
        wantedBy = [ "multi-user.target" ];
        wants = [ config.systemd.services.hindsight.name ];
        after = [ config.systemd.services.hindsight.name ];

        environment = {
          HOSTNAME = "127.0.0.1";
          PORT = toString cfg.controlPlanePort;
          HINDSIGHT_CP_DATAPLANE_API_URL = "http://127.0.0.1:${toString cfg.port}";
        };

        serviceConfig = lib.mkMerge [
          hardening

          {
            ExecStart = "${controlPlane}/bin/hindsight-control-plane";
          }
        ];
      };
    };
  };
}
