{
  description = "Pinned nixpkgs snapshots for unmerged module PRs";

  inputs = {
    "nixos/netdata" = {
      url = "github:NixOS/nixpkgs/pull/507414/head";
      flake = false;
    };

    "nixos/ollama-exporter" = {
      url = "github:NixOS/nixpkgs/pull/595163/head";
      flake = false;
    };
  };

  outputs =
    { ... }@inputs:
    let
      mkOverride =
        path: src:
        { modulesPath, ... }:
        {
          disabledModules = [ "${modulesPath}/${path}.nix" ];
          imports = [ "${src}/nixos/modules/${path}.nix" ];
        };
    in
    {
      nixosModules.default.imports = builtins.attrValues {
        # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=507414
        netdata = mkOverride "services/monitoring/netdata" inputs."nixos/netdata";

        # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=595163
        ollama-exporter =
          mkOverride "services/monitoring/prometheus/exporters"
            inputs."nixos/ollama-exporter";
      };
    };
}
