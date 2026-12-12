{
  description = "Pinned nixpkgs snapshots for unmerged module PRs";

  inputs = {
    "nixos/ollama-exporter" = {
      url = "github:NixOS/nixpkgs/pull/595163/head";
      flake = false;
    };
    "nixos/headplane" = {
      url = "github:NixOS/nixpkgs/pull/555876/head";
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
        # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=595163
        ollama-exporter =
          mkOverride "services/monitoring/prometheus/exporters"
            inputs."nixos/ollama-exporter";

        # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=555876
        headplane = mkOverride "services/networking/headplane" inputs."nixos/headplane";
      };
    };
}
