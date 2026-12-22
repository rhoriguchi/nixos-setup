{ config, lib, ... }:
let
  llmModel = "gemma4:12b";
in
{
  imports = [ ./ai-harness ];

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

        # Defaults to 64000. A gemma4:12b retain chunk that loops (~28k tokens,
        # 5 min) blocks the single ollama slot. Valid extractions of a 1500
        # char chunk are ~500 tokens, so the cap turns a loop into a fast
        # failure, after which hindsight splits the chunk and retries.
        # Startup rejects values of 3000 or less.
        HINDSIGHT_API_RETAIN_MAX_COMPLETION_TOKENS = toString (1024 * 3);

        # The 0.1 default decodes almost greedily, so a chunk that is too
        # small to split loops again on every retry and fails the whole
        # document.
        HINDSIGHT_API_LLM_TEMPERATURE_RETAIN = "0.4";

        # With the default sampling 25-70% of gemma4:12b retain calls repeat
        # the same JSON element (usually the entities list) until the
        # completion cap, whatever the chunk size, and a chunk that is too
        # small to split then fails the whole document. Measured on 800 char
        # chunks: 0 of 12 loop with these penalties, 11 of 16 without; replies
        # average ~140 tokens. num_predict wins over the 3072 cap that
        # hindsight enforces as a minimum, so a loop that remains ends in ~10s.
        HINDSIGHT_API_RETAIN_LLM_EXTRA_BODY = lib.toJSON {
          options = {
            num_predict = 1024;
            frequency_penalty = 0.5;
            presence_penalty = 0.3;
          };
        };

        # With 10 slots, 8 retains queue behind the single ollama slot and hit
        # the 1h wall-clock limit while still waiting. 2 of the 4 slots are
        # reserved for consolidation.
        HINDSIGHT_API_WORKER_MAX_SLOTS = "4";
        HINDSIGHT_API_RETAIN_WALL_TIMEOUT = toString (60 * 60 * 2);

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
