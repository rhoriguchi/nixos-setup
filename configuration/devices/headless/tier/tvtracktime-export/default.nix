{
  config,
  lib,
  pkgs,
  ...
}:
let
  rootBindmountDir = "/mnt/bindmount/tv-track-time-export";
  syncExportBindmountDir = "${rootBindmountDir}/sync-tv-track-time-export";

  exportDir = "${config.services.syncthing.dataDir}/Storage/tv_track_time_export";

  pythonScript =
    pkgs.writers.writePython3 "tv-track-time-export"
      {
        libraries = [
          pkgs.python3Packages.requests
        ];

        flakeIgnore = [ "E501" ];
      }
      (
        lib.readFile (
          pkgs.replaceVars ./export.py {
            exportDir = syncExportBindmountDir;
            tvTrackTimeApiUrl = "http://${config.containers.tvtracktime-application.localAddress}:8080";
          }
        )
      );
in
{
  system.fsPackages = [ pkgs.bindfs ];
  fileSystems.${syncExportBindmountDir} = {
    depends = [ config.services.syncthing.dataDir ];
    device = exportDir;
    fsType = "fuse.bindfs";
    noCheck = true;
    options = [
      # tmpfiles `d` on the mount point would otherwise chmod the disk root through bindfs
      "chmod-ignore"
      "map=${
        lib.concatStringsSep ":" [
          "${config.services.syncthing.user}/tv-track-time-export"
          "@${config.services.syncthing.group}/@tv-track-time-export"
        ]
      }"
    ];
  };

  sops.secrets."services/tvTrackTimeExport/apiKey" = { };

  users = {
    users.tv-track-time-export = {
      isSystemUser = true;
      group = "tv-track-time-export";
    };

    groups.tv-track-time-export = { };
  };

  systemd = {
    tmpfiles.rules = [
      "d ${exportDir} 0750 ${config.services.syncthing.user} ${config.services.syncthing.group}"
      "d ${rootBindmountDir} 0550 tv-track-time-export tv-track-time-export"
      "d ${syncExportBindmountDir} 0750 tv-track-time-export tv-track-time-export"
    ];

    services.tv-track-time-export = {
      after = [
        "network.target"
        config.systemd.services."container@tvtracktime-application".name
      ];

      unitConfig.RequiresMountsFor = syncExportBindmountDir;

      script = "${pythonScript}";

      startAt = "daily";

      serviceConfig = {
        User = "tv-track-time-export";
        Group = "tv-track-time-export";
        Restart = "on-abort";
        Type = "oneshot";

        LoadCredential = [
          "tvTrackTimeApiKey:${config.sops.secrets."services/tvTrackTimeExport/apiKey".path}"
        ];
      };
    };

    timers.tv-track-time-export.timerConfig.Persistent = true;
  };
}
