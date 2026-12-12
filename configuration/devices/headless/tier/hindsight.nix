{ config, lib, ... }:
let
  llmModel = "gemma4:12b";
in
{
  assertions = [
    {
      assertion = lib.elem llmModel config.services.ollama.loadModels;
      message = "hindsight LLM model ${llmModel} is not in services.ollama.loadModels";
    }
  ];

  systemd.services.hindsight = {
    wants = [ config.systemd.services.ollama.name ];
    after = [ config.systemd.services.ollama.name ];
  };

  services = {
    hindsight = {
      enable = true;

      llm = {
        model = llmModel;
        baseUrl = "http://127.0.0.1:${toString config.services.prometheus.exporters.ollama.port}/v1";
      };

      environment = {
        HINDSIGHT_API_LLM_MAX_CONCURRENT = "1";

        # gemma4:12b needs 65-110s per reflect call and the unit serializes
        # calls (MAX_CONCURRENT=1), so mental-model refreshes
        # exceed the default 300s wall-clock limit and get cancelled, leaving
        # every mental model empty. Individual calls come close to the default
        # 120s LLM timeout too.
        HINDSIGHT_API_LLM_TIMEOUT = toString (60 * 5);
        HINDSIGHT_API_REFLECT_WALL_TIMEOUT = toString (60 * 30);

        # Unset by default, so a gemma4:12b consolidation call that loops (same
        # JSON array element repeated until the LLM timeout, ~28k tokens) blocks
        # the single ollama slot for minutes and starves retain. Valid outputs
        # stay under ~4k tokens; the cap turns a loop into a fast failure that
        # hindsight marks consolidation_failed_at and moves past.
        HINDSIGHT_API_CONSOLIDATION_MAX_COMPLETION_TOKENS = toString (1024 * 8);

        # Unset by default; mental-model refresh calls (retraction/delta ops)
        # read this cap. A looping gemma4:12b call otherwise generates until the
        # LLM timeout (~30k tokens, 5 min), blocking the single ollama slot and
        # starving retain.
        HINDSIGHT_API_REFLECT_MAX_COMPLETION_TOKENS = toString (1024 * 8);

        # The 0.9 default makes gemma4:12b stop after the first section of a
        # page or report nothing found, so pages come out as a bare overview.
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
