{ config, lib, ... }:
let
  llmModel = "qwen4-35b-a3b-compact";

  strataService =
    config.systemd.services.${config.virtualisation.oci-containers.containers.strata.serviceName}.name;
in
{
  imports = [ ./ai-harness ];

  sops = {
    secrets."hindsight+services/llm/apiKey".key = "services/llm/apiKey";

    templates."services.hindsight.environmentFile" = {
      content = ''
        HINDSIGHT_API_LLM_API_KEY=${config.sops.placeholder."hindsight+services/llm/apiKey"}
      '';

      restartUnits = [ config.systemd.services.hindsight.name ];
    };
  };

  systemd.services.hindsight = {
    wants = [ strataService ];
    after = [ strataService ];
  };

  services = {
    hindsight = {
      enable = true;

      llm = {
        model = llmModel;
        baseUrl = "http://127.0.0.1:${toString config.services.strata.port}/v1";
      };

      environmentFile = config.sops.templates."services.hindsight.environmentFile".path;

      environment = {
        # Strata may still be downloading or loading the model when the unit starts
        HINDSIGHT_API_SKIP_LLM_VERIFICATION = "true";

        HINDSIGHT_API_LLM_MAX_CONCURRENT = "1";
        # In JSON mode Strata answers a truncated reply with 502, so hindsight
        # never splits the chunk
        HINDSIGHT_API_LLM_OPENAI_COMPATIBLE_JSON_MODE = "false";

        # Calls are serialized (MAX_CONCURRENT=1), so mental-model refreshes
        # exceed the default 300s wall-clock limit and get cancelled
        HINDSIGHT_API_LLM_TIMEOUT = toString (60 * 5);
        HINDSIGHT_API_REFLECT_WALL_TIMEOUT = toString (60 * 30);

        # Unset by default; caps turn a looping call into a fast failure
        HINDSIGHT_API_CONSOLIDATION_MAX_COMPLETION_TOKENS = toString (1024 * 8);
        HINDSIGHT_API_REFLECT_MAX_COMPLETION_TOKENS = toString (1024 * 8);
        # Defaults to 64000. Startup rejects values of 3000 or less.
        HINDSIGHT_API_RETAIN_MAX_COMPLETION_TOKENS = toString (1024 * 3);

        # The 0.1 default decodes almost greedily, so a looping chunk loops
        # again on every retry
        HINDSIGHT_API_LLM_TEMPERATURE_RETAIN = "0.4";

        # extra_body overrides the 3072 cap that hindsight enforces as a minimum
        HINDSIGHT_API_RETAIN_LLM_EXTRA_BODY = lib.toJSON {
          max_tokens = 1024;
          frequency_penalty = 0.5;
          presence_penalty = 0.3;
        };

        # With 10 slots, queued retains hit the 1h wall-clock limit while still
        # waiting. 2 of the 4 slots are reserved for consolidation.
        HINDSIGHT_API_WORKER_MAX_SLOTS = "4";
        HINDSIGHT_API_RETAIN_WALL_TIMEOUT = toString (60 * 60 * 2);

        HINDSIGHT_API_LLM_TEMPERATURE_REFLECT = "0.2";
      };
    };

    custom-netdata.extraPrometheusJobs = [
      {
        name = "Hindsight";
        url = "http://127.0.0.1:${toString config.services.hindsight.port}/metrics";
      }
    ];

    infomaniak = {
      enable = true;

      hostnames = [ "hindsight.00a.ch" ];
    };

    nginx = {
      enable = true;

      virtualHosts."hindsight.00a.ch" = {
        enableACME = true;
        forceSSL = true;

        extraConfig = ''
          include /run/nginx-authelia/location.conf;
        '';

        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString config.services.hindsight.controlPlanePort}";

          extraConfig = ''
            include /run/nginx-authelia/auth.conf;

            proxy_buffering off;
          '';
        };
      };
    };
  };

  networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
    config.services.hindsight.port
  ];
}
