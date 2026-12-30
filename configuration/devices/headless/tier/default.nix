{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [
    ./arr
    ./authelia
    ./backup.nix
    ./bookorbit
    ./couchdb.nix
    ./fancontrol.nix
    ./grafana
    ./hindsight
    ./home-assistant
    ./jellyfin.nix
    ./llama-cpp.nix
    ./loki.nix
    ./mal-export
    ./mealie
    ./netdata.nix
    ./nix-cache.nix
    ./nix-remote-builder.nix
    ./nvidia-quadro-rtx-5000.nix
    ./open-webui
    ./plex
    ./prometheus.nix
    ./rustdesk.nix
    ./strata.nix
    ./tempo.nix
    ./tvtracktime
    ./tvtracktime-export
    ./webdav.nix

    ./hardware-configuration.nix
  ];

  time.timeZone = "Europe/Zurich";

  boot = {
    loader.grub = {
      enable = true;

      efiSupport = true;
      efiInstallAsRemovable = true;

      devices = lib.mkForce [ ];
      mirroredBoots = [
        {
          devices = [ "nodev" ];
          path = "/boot1";
        }
        {
          devices = [ "nodev" ];
          path = "/boot2";
        }
      ];
    };

    kernelPackages = pkgs.linuxPackages;
  };

  networking = {
    hostId = "c270d3cf";
    hostName = "XXLPitu-Tier";

    interfaces = {
      enp11s0.useDHCP = true;
      wlp9s0.useDHCP = true;
    };

    firewall.allowedTCPPorts = [
      config.services.nginx.defaultHTTPListenPort
      config.services.nginx.defaultSSLListenPort
    ];
  };

  services.custom-syncthing.syncDir = "/mnt/Data/Sync";
}
