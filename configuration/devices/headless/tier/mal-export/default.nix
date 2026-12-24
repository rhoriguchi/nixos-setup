{
  config,
  lib,
  pkgs,
  ...
}:
let
  rootBindmountDir = "/mnt/bindmount/mal-export";
  syncExportBindmountDir = "${rootBindmountDir}/sync-mal-export";

  exportDir = "${config.services.syncthing.dataDir}/Storage/mal_export";

  pythonScript =
    pkgs.writers.writePython3 "mal-export"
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
            userId = "6368105";
            userName = "XXLPitu";
          }
        )
      );
in
{
  sops.secrets."services/malExport/clientId" = { };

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
          "${config.services.syncthing.user}/mal-export"
          "@${config.services.syncthing.group}/@mal-export"
        ]
      }"
    ];
  };

  users = {
    users.mal-export = {
      isSystemUser = true;
      group = "mal-export";
    };

    groups.mal-export = { };
  };

  systemd = {
    tmpfiles.rules = [
      "d ${exportDir} 0750 ${config.services.syncthing.user} ${config.services.syncthing.group}"
      "d ${rootBindmountDir} 0550 mal-export mal-export"
      "d ${syncExportBindmountDir} 0750 mal-export mal-export"
    ];

    services.mal-export = {
      after = [ "network.target" ];

      unitConfig.RequiresMountsFor = syncExportBindmountDir;

      script = "${pythonScript}";

      startAt = "daily";

      serviceConfig = {
        User = "mal-export";
        Group = "mal-export";
        Restart = "on-abort";
        Type = "oneshot";

        LoadCredential = [
          "malClientId:${config.sops.secrets."services/malExport/clientId".path}"
        ];
      };
    };

    timers.mal-export.timerConfig.Persistent = true;
  };
}
