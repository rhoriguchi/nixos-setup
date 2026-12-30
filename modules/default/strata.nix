{ config, lib, ... }:
let
  cfg = config.services.strata;

  launchSuffix = lib.concatMapStrings (argument: " ${argument}") cfg.launchArguments;
in
{
  options.services.strata = {
    enable = lib.mkEnableOption "Strata";
    port = lib.mkOption {
      type = lib.types.port;
    };
    apiKeyFile = lib.mkOption {
      type = lib.types.path;
    };
    family = lib.mkOption {
      type = lib.types.nonEmptyStr;
    };
    model = lib.mkOption {
      type = lib.types.nonEmptyStr;
    };
    environment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
    };
    launchArguments = lib.mkOption {
      type = lib.types.listOf lib.types.nonEmptyStr;
      default = [ ];
    };
    prometheusExporter = {
      enable = lib.mkEnableOption "Strata Prometheus exporter";
      apiKeyFile = lib.mkOption {
        type = lib.types.path;
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.elem "nvidia" config.services.xserver.videoDrivers;
        message = "Strata requires the nvidia video driver";
      }
    ];

    hardware.nvidia-container-toolkit.enable = true;

    systemd.tmpfiles.rules = [ "d /var/lib/strata 0755 root root" ];

    virtualisation.oci-containers.containers.strata = {
      # https://github.com/Niko1221/Strata/pkgs/container/strata
      image = "ghcr.io/niko1221/strata:0.2.46-cuda13";

      devices = [ "nvidia.com/gpu=all" ];

      volumes = [
        "/var/lib/strata:/data"
        "${cfg.apiKeyFile}:/run/secrets/api-key:ro"
      ];

      environment = lib.mkMerge [
        {
          TZ = config.time.timeZone;
          PORT = toString cfg.port;
          FAMILY = cfg.family;
          MODEL = cfg.model;
          API_KEY_FILE = "/run/secrets/api-key";
        }

        cfg.environment
      ];

      entrypoint = "/usr/bin/tini";
      # The image entrypoint has no variable for extra launch flags
      cmd = [
        "--"
        "/bin/sh"
        "-c"
        ''
          set -eu
          # Strata replays saved settings, so removed ones would stay active
          rm -rf /data/config/strata/launch-presets /data/state/strata/launch
          sed 's|set -- launch --no-tui|&${launchSuffix}|' /opt/strata/entrypoint.sh > /tmp/entrypoint.sh
          grep -qF -- 'set -- launch --no-tui${launchSuffix}' /tmp/entrypoint.sh
          # The server logs to a file, not to the container output
          tail -n 0 -F /data/state/strata/runtime/launch-docker.server.log &
          exec /bin/sh /tmp/entrypoint.sh
        ''
      ];

      extraOptions = [
        "--network=host"
        "--ulimit=memlock=-1:-1"
        "--shm-size=2g"
        "--stop-timeout=120"
      ];
    };
  };
}
