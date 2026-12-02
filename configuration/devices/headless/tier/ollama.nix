{
  config,
  lib,
  pkgs,
  ...
}:
{
  services = {
    ollama = {
      enable = true;

      port = 11435;

      package =
        if lib.elem "nvidia" config.services.xserver.videoDrivers then pkgs.ollama-cuda else pkgs.ollama;

      environmentVariables = {
        OLLAMA_KEEP_ALIVE = "5m";

        OLLAMA_CONTEXT_LENGTH = toString (1024 * 128);
        OLLAMA_FLASH_ATTENTION = "1";
        OLLAMA_NUM_PARALLEL = "1";
      };

      syncModels = true;
      loadModels = [
        # https://ollama.com/library/gemma4:12b
        "gemma4:12b"

        # https://ollama.com/library/gemma3:1b
        # background task model for open-webui, keep last
        "gemma3:1b"
      ];
    };

    prometheus.exporters.ollama = {
      enable = true;

      port = 11434;

      ollamaHost = "http://127.0.0.1:${toString config.services.ollama.port}";
    };
  };

  networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
    config.services.prometheus.exporters.ollama.port
  ];
}
