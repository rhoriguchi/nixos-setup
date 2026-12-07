{
  config,
  lib,
  pkgs,
  ...
}:
let
  socketDirectory = "/run/ai-jail-docker";

  socket = "${socketDirectory}/docker.sock";

  containerUid = 8 * 65536;

  dockerEnabled = config.virtualisation.docker.enable;

  podmanEnabled = !dockerEnabled && config.virtualisation.podman.enable;

  hostStorageBindmountDir = "/mnt/bindmount/ai-jail";

  hostStorageDirectories = [
    "overlay"
    "overlay-images"
    "overlay-layers"
  ];
in
{
  imports = [ ./containers ];

  config = lib.mkMerge [
    (lib.mkIf (dockerEnabled || podmanEnabled) {
      systemd.tmpfiles.rules = [
        "d ${socketDirectory} 0770 nobody users"
        "a+ ${socketDirectory} - - - - u:${toString containerUid}:rwx"
      ];

      containers.ai-jail = {
        autoStart = true;
        ephemeral = true;

        privateUsers = containerUid;

        additionalCapabilities = [
          "CAP_BPF"
          "CAP_SYS_ADMIN"
        ];

        extraFlags = [
          "--system-call-filter=bpf"
        ];

        privateNetwork = true;
        hostAddress = "169.254.1.1";
        localAddress = "169.254.1.189";

        bindMounts."${socketDirectory}" = {
          isReadOnly = false;
          hostPath = socketDirectory;
        };

        config.virtualisation.docker.listenOptions = [ socket ];
      };
    })

    (lib.mkIf dockerEnabled {
      systemd.tmpfiles.rules = [
        "d /var/lib/ai-jail-docker 0710 ${toString containerUid} ${toString containerUid}"
      ];

      containers.ai-jail = {
        bindMounts."/var/lib/docker" = {
          isReadOnly = false;
          hostPath = "/var/lib/ai-jail-docker";
        };

        config = {
          virtualisation.docker = {
            enable = true;

            enableOnBoot = false;
          };

          systemd.sockets.docker.socketConfig.SocketMode = lib.mkForce "0666";
        };
      };
    })

    (lib.mkIf podmanEnabled {
      system.fsPackages = [ pkgs.bindfs ];
      fileSystems = lib.listToAttrs (
        map (
          directory:
          lib.nameValuePair "${hostStorageBindmountDir}/${directory}" {
            device = "/var/lib/containers/storage/${directory}";
            fsType = "fuse.bindfs";
            noCheck = true;
            options = [
              "nofail"
              "ro"
              "chmod-ignore"
              "perms=a+rD"
              "map=${
                lib.concatStringsSep ":" [
                  "root/${toString containerUid}"
                  "@root/@${toString containerUid}"
                ]
              }"
            ];
          }
        ) hostStorageDirectories
      );

      systemd.tmpfiles.rules = [
        "d /var/lib/ai-jail-podman 0710 ${toString containerUid} ${toString containerUid}"
        "d /var/lib/containers/storage 0700 root root"
        "d ${hostStorageBindmountDir} 0550 ${toString containerUid} ${toString containerUid}"
      ]
      ++ map (
        directory: "d /var/lib/containers/storage/${directory} 0700 root root"
      ) hostStorageDirectories
      ++ map (
        directory:
        "d ${hostStorageBindmountDir}/${directory} 0550 ${toString containerUid} ${toString containerUid}"
      ) hostStorageDirectories;

      containers.ai-jail = {
        bindMounts = {
          "/var/lib/containers/storage" = {
            isReadOnly = false;
            hostPath = "/var/lib/ai-jail-podman";
          };

          "/var/lib/host-containers-storage" = {
            isReadOnly = true;
            hostPath = hostStorageBindmountDir;
          };
        };

        config = {
          virtualisation = {
            podman.enable = true;

            containers.storage.rootful.settings.storage.options.additionalimagestores = [
              "/var/lib/host-containers-storage"
            ];
          };

          systemd.sockets.podman = {
            listenStreams = [
              ""
              socket
            ];

            socketConfig.SocketMode = "0666";
          };
        };
      };
    })
  ];
}
