{
  config,
  lib,
  pkgs,
  ...
}:
let
  rootBindmountDir = "/mnt/bindmount/plex";
  syncSeriesBindmountDir = "${rootBindmountDir}/sync-Series";
  diskMoviesBindmountDir = "${rootBindmountDir}/disk-Movies";
  diskSeriesBindmountDir = "${rootBindmountDir}/disk-Series";
in
{
  imports = [ ./tautulli.nix ];

  system.fsPackages = [ pkgs.bindfs ];
  fileSystems = {
    "${syncSeriesBindmountDir}" = {
      depends = [ config.services.syncthing.dataDir ];
      device = "${config.services.syncthing.dataDir}/Series";
      fsType = "fuse.bindfs";
      noCheck = true;
      options = [
        # tmpfiles `d` on the mount point would otherwise chmod the disk root through bindfs
        "chmod-ignore"
        "perms=0550"
        "map=${
          lib.concatStringsSep ":" [
            "${config.services.syncthing.user}/${config.services.plex.user}"
            "@${config.services.syncthing.group}/@${config.services.plex.group}"
          ]
        }"
      ];
    };

    "${diskMoviesBindmountDir}" = {
      depends = [ "/mnt/Data/Movies" ];
      device = "/mnt/Data/Movies";
      fsType = "fuse.bindfs";
      noCheck = true;
      options = [
        # tmpfiles `d` on the mount point would otherwise chmod the disk root through bindfs
        "chmod-ignore"
        "perms=0550"
        "map=${
          lib.concatStringsSep ":" [
            "root/${config.services.plex.user}"
            "@root/@${config.services.plex.group}"
          ]
        }"
      ];
    };

    "${diskSeriesBindmountDir}" = {
      depends = [ "/mnt/Data/Series" ];
      device = "/mnt/Data/Series";
      fsType = "fuse.bindfs";
      noCheck = true;
      options = [
        # tmpfiles `d` on the mount point would otherwise chmod the disk root through bindfs
        "chmod-ignore"
        "perms=0550"
        "map=${
          lib.concatStringsSep ":" [
            "root/${config.services.plex.user}"
            "@root/@${config.services.plex.group}"
          ]
        }"
      ];
    };
  };

  systemd.tmpfiles.rules = [
    "d ${rootBindmountDir} 0550 ${config.services.plex.user} ${config.services.plex.group}"
    "d ${syncSeriesBindmountDir} 0550 ${config.services.plex.user} ${config.services.plex.group}"
    "d ${diskMoviesBindmountDir} 0550 ${config.services.plex.user} ${config.services.plex.group}"
    "d ${diskSeriesBindmountDir} 0550 ${config.services.plex.user} ${config.services.plex.group}"
  ];

  services.plex = {
    enable = true;

    openFirewall = true;

    extraPlugins = [
      (builtins.path {
        name = "MyAnimeList.bundle";
        path = pkgs.fetchFromGitHub {
          owner = "Fribb";
          repo = "MyAnimeList.bundle";
          tag = "v7.4.2";
          hash = "sha256-g2VEsJaVucWk2jwm6EStuq5Age8aqpn/EiMupU3i7Hw=";
        };
      })
    ];
    extraScanners = [
      (pkgs.fetchFromGitHub {
        owner = "ZeroQI";
        repo = "Absolute-Series-Scanner";
        rev = "b6bfa300332369062b48d17e2277207d1da0a6cd";
        hash = "sha256-eHtCVwYDzvw+cT93sWLvuv1BcChYHyPSlP2+NFhE7Vc=";
      })
    ];
  };
}
