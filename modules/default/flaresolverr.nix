{
  config,
  lib,
  modulesPath,
  ...
}:
let
  cfg = config.services.flaresolverr.instances;
in
{
  # TODO switch to nix package and module once no more broken

  disabledModules = [ "${modulesPath}/services/misc/flaresolverr.nix" ];

  options.services.flaresolverr.instances = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          port = lib.mkOption {
            type = lib.types.port;
          };
          prometheusExporter = lib.mkOption {
            type = lib.types.submodule {
              options = {
                enable = lib.mkOption {
                  type = lib.types.bool;
                  default = false;
                };
                port = lib.mkOption {
                  type = lib.types.port;
                };
              };
            };
            default = { };
          };
        };
      }
    );
    default = { };
  };

  config = {
    # https://hub.docker.com/r/flaresolverr/flaresolverr
    virtualisation.oci-containers.containers = lib.mapAttrs' (
      name: instance:
      lib.nameValuePair "flaresolverr-${name}" {
        image = "docker.io/flaresolverr/flaresolverr:v3.5.2";

        ports = [
          "127.0.0.1:${toString instance.port}:8191"
        ]
        ++ lib.optional instance.prometheusExporter.enable "127.0.0.1:${toString instance.prometheusExporter.port}:8192";

        environment = {
          TZ = config.time.timeZone;
          PROMETHEUS_ENABLED = lib.mkIf instance.prometheusExporter.enable "true";
        };
      }
    ) cfg;
  };
}
