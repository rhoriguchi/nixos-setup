{ config, lib, ... }:
let
  socketDirectory = "/run/ai-jail-docker";

  socket = "${socketDirectory}/docker.sock";

  containerUid = 8 * 65536;
in
{
  imports = [ ./containers ];

  config = lib.mkIf config.virtualisation.podman.enable {
    systemd.tmpfiles.rules = [
      "d ${socketDirectory} 0770 ${toString containerUid} users"
      "d /var/lib/ai-jail-podman 0710 ${toString containerUid} ${toString containerUid}"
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

      bindMounts = {
        "${socketDirectory}" = {
          isReadOnly = false;
          hostPath = socketDirectory;
        };

        "/var/lib/containers/storage" = {
          isReadOnly = false;
          hostPath = "/var/lib/ai-jail-podman";
        };
      };

      config = {
        virtualisation = {
          docker.listenOptions = [ socket ];

          podman.enable = true;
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
  };
}
