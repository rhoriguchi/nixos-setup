{
  config,
  lib,
  pkgs,
  ...
}:
let
  hindsightSyncScript =
    pkgs.writers.writePython3 "ai-harness-hindsight-sync"
      {
        libraries = [ pkgs.python3Packages.hindsight-common ];

        flakeIgnore = [ "E501" ];
      }
      (
        lib.readFile (
          pkgs.replaceVars ./hindsight-sync/script.py {
            hindsightApiUrl = "http://127.0.0.1:${config.systemd.services.hindsight.environment.HINDSIGHT_API_PORT}";

            projects = lib.toJSON [
              "nixos-setup"
              "tvtracktime"
            ];

            guardrailsQuery = lib.toJSON (
              lib.removeSuffix "\n" (lib.readFile ./hindsight-sync/guardrails-query.md)
            );
            rejectedIdeasQuery = lib.toJSON (
              lib.removeSuffix "\n" (lib.readFile ./hindsight-sync/rejected-ideas-query.md)
            );
            troubleshootingQuery = lib.toJSON (
              lib.removeSuffix "\n" (lib.readFile ./hindsight-sync/troubleshooting-query.md)
            );
          }
        )
      );
in
{
  systemd.services.ai-harness-hindsight-sync = {
    wants = [ config.systemd.services.hindsight.name ];
    after = [ config.systemd.services.hindsight.name ];

    script = "${hindsightSyncScript}";

    startAt = "*:0/15";

    serviceConfig = {
      Type = "oneshot";
      DynamicUser = true;

      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      RestrictAddressFamilies = [
        "AF_UNIX"
        "AF_INET"
        "AF_INET6"
      ];
    };
  };
}
