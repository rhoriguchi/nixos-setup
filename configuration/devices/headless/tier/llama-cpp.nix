{
  config,
  lib,
  pkgs,
  ...
}:
let
  port = 11435;

  # https://huggingface.co/ggml-org/gemma-3-1b-it-GGUF
  model = pkgs.fetchurl {
    url = "https://huggingface.co/ggml-org/gemma-3-1b-it-GGUF/resolve/f9c28bcd85737ffc5aef028638d3341d49869c27/gemma-3-1b-it-Q4_K_M.gguf";
    hash = "sha256-jMxc0fGzYCVIcVriWmbtc/1dxoohBBLupkPrIOt1oTU=";
  };
in
{
  assertions = [
    {
      assertion = lib.elem "nvidia" config.services.xserver.videoDrivers;
      message = "llama.cpp requires the nvidia video driver";
    }
  ];

  sops.secrets."llama-cpp+services/llm/apiKey" = {
    key = "services/llm/apiKey";
    restartUnits = [ config.systemd.services.llama-cpp.name ];
  };

  services = {
    llama-cpp = {
      enable = true;

      package = pkgs.llama-cpp.override { cudaSupport = true; };

      settings = {
        inherit model port;
        host = "0.0.0.0";
        alias = "gemma3:1b";
        ctx-size = 1024 * 32;
        parallel = 1;
        n-gpu-layers = 99;
        sleep-idle-seconds = 60 * 5;
        api-key-file = "%d/apiKey";
        metrics = true;
      };
    };

    custom-netdata.extraPrometheusJobs = [
      {
        name = "LlamaCpp";
        url = "http://127.0.0.1:${toString port}/metrics";
        bearerTokenFile = config.sops.secrets."netdata+services/llm/apiKey".path;
      }
    ];
  };

  systemd.services.llama-cpp.serviceConfig = {
    LoadCredential = [ "apiKey:${config.sops.secrets."llama-cpp+services/llm/apiKey".path}" ];
    # CUDA reads /proc/meminfo
    ProcSubset = lib.mkForce "all";
  };

  networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
    port
  ];
}
