{
  imports = [
    ./_common.nix
    ./headless-common.nix

    ./alloy
    ./authelia.nix
    ./chrony.nix
    ./containers
    ./fail2ban
    ./grafana.nix
    ./infomaniak.nix
    ./loki.nix
    ./netdata
    ./nginx.nix
    ./oci-container-auto-prune
  ];
}
