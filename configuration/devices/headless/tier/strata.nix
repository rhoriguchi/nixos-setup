{ config, ... }:
{
  sops.secrets = {
    "strata+services/llm/apiKey" = {
      key = "services/llm/apiKey";
      restartUnits = [
        config.systemd.services.${config.virtualisation.oci-containers.containers.strata.serviceName}.name
      ];
    };

    "netdata+services/llm/apiKey" = {
      key = "services/llm/apiKey";
      owner = config.services.netdata.user;
      restartUnits = [ config.systemd.services.netdata.name ];
    };
  };

  services = {
    strata = {
      enable = true;

      port = 11434;
      apiKeyFile = config.sops.secrets."strata+services/llm/apiKey".path;

      family = "qwen4-35b-a3b";
      model = "Compact";

      environment = {
        CONTEXT = "128k";
        PARALLEL = "1";
        VISION = "on";
        STRATA_SET = "idle-unload=${toString (60 * 5)} vram-reserve-mib=${toString (1024 * 6)}";
      };

      launchArguments = [
        # Without it, 61 GiB of RAM picks the 21.8 GB Q8 lookup table, not the 11.5 GB Q4 one
        "--ple"
        "q4"
        # The default is `high`, which eats Hindsight's max_tokens caps
        "--thinking"
        "off"
      ];

      prometheusExporter = {
        enable = true;
        apiKeyFile = config.sops.secrets."netdata+services/llm/apiKey".path;
      };
    };

    infomaniak = {
      enable = true;

      hostnames = [ "strata.00a.ch" ];
    };

    nginx = {
      enable = true;

      virtualHosts."strata.00a.ch" = {
        enableACME = true;
        forceSSL = true;

        extraConfig = ''
          include /run/nginx-authelia/location.conf;
        '';

        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString config.services.strata.port}";

          extraConfig = ''
            include /run/nginx-authelia/auth.conf;

            proxy_buffering off;
            # Reloading an idle-unloaded model exceeds the 60s default
            proxy_read_timeout 30m;
          '';
        };
      };
    };
  };

  networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
    config.services.strata.port
  ];
}
