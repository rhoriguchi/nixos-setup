{
  config,
  lib,
  pkgs,
  ...
}:
let
  rootBindmountDir = "/mnt/bindmount/webdav";
  syncSignalBackupBindmountDir = "${rootBindmountDir}/sync-Signal-backup";
in
{
  system.fsPackages = [ pkgs.bindfs ];
  fileSystems.${syncSignalBackupBindmountDir} = {
    depends = [ config.services.syncthing.dataDir ];
    device = "${config.services.syncthing.dataDir}/Storage/Signal backup";
    fsType = "fuse.bindfs";
    noCheck = true;
    options = [
      # tmpfiles `d` on the mount point would otherwise chmod the syncthing
      # folder root through bindfs, making it read-only for syncthing
      "chmod-ignore"
      "map=${
        lib.concatStringsSep ":" [
          "${config.services.syncthing.user}/${config.services.webdav.user}"
          "@${config.services.syncthing.group}/@${config.services.webdav.group}"
        ]
      }"
    ];
  };

  systemd.tmpfiles.rules = [
    "d ${rootBindmountDir} 0750 ${config.services.webdav.user} ${config.services.webdav.group}"
    "d ${syncSignalBackupBindmountDir} 0750 ${config.services.webdav.user} ${config.services.webdav.group}"
  ];

  sops = {
    secrets."services/webdav/users/admin" = { };

    templates."services.webdav.environmentFile" = {
      restartUnits = [ config.systemd.services.webdav.name ];

      content = ''
        WEBDAV_ADMIN_PASSWORD=${config.sops.placeholder."services/webdav/users/admin"}
      '';
    };
  };

  services = {
    webdav = {
      enable = true;

      environmentFile = config.sops.templates."services.webdav.environmentFile".path;

      settings = {
        address = "127.0.0.1";
        port = 6065;

        behindProxy = true;

        directory = syncSignalBackupBindmountDir;
        permissions = "CRUD";

        users = [
          {
            username = "admin";
            password = "{env}WEBDAV_ADMIN_PASSWORD";
          }
        ];
      };
    };

    infomaniak = {
      enable = true;

      hostnames = [
        "webdav.00a.ch"
      ];
    };

    nginx = {
      enable = true;

      virtualHosts."webdav.00a.ch" = {
        enableACME = true;
        forceSSL = true;

        extraConfig = ''
          client_max_body_size 2G;
        '';

        locations."/".proxyPass = "http://127.0.0.1:${toString config.services.webdav.settings.port}";
      };
    };
  };
}
