{
  description = "Local package overlays";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs?ref=nixos-unstable";

    adguardhome = {
      url = "github:NixOS/nixpkgs/pull/598387/head";
      flake = false;
    };

    bazarr = {
      url = "github:NixOS/nixpkgs/pull/601872/head";
      flake = false;
    };

    battery-state-card = {
      url = "github:NixOS/nixpkgs/pull/600430/head";
      flake = false;
    };

    bookorbit = {
      url = "github:NixOS/nixpkgs/pull/600080/head";
      flake = false;
    };

    easy-floorplan = {
      url = "github:NixOS/nixpkgs/pull/600420/head";
      flake = false;
    };

    gamedig = {
      url = "github:NixOS/nixpkgs/pull/467867/head";
      flake = false;
    };

    netdata = {
      url = "github:NixOS/nixpkgs/pull/590575/head";
      flake = false;
    };

    ollama-exporter = {
      url = "github:NixOS/nixpkgs/pull/595163/head";
      flake = false;
    };

    superfile = {
      url = "github:NixOS/nixpkgs/pull/591404/head";
      flake = false;
    };

    tautulli = {
      url = "github:NixOS/nixpkgs/pull/601112/head";
      flake = false;
    };
  };

  outputs =
    { nixpkgs, ... }@inputs:
    {
      overlays.default = nixpkgs.lib.composeManyExtensions [
        (_: prev: {
          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=598387
          adguardhome =
            prev.callPackage (import "${inputs.adguardhome}/pkgs/by-name/ad/adguardhome/package.nix")
              { };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=601872
          bazarr = prev.callPackage (import "${inputs.bazarr}/pkgs/by-name/ba/bazarr/package.nix") { };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=600080
          bookorbit =
            prev.callPackage (import "${inputs.bookorbit}/pkgs/by-name/bo/bookorbit/package.nix")
              { };

          home-assistant-custom-lovelace-modules = prev.home-assistant-custom-lovelace-modules // {
            # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=600430
            battery-state-card =
              prev.callPackage
                "${inputs.battery-state-card}/pkgs/servers/home-assistant/custom-lovelace-modules/battery-state-card/package.nix"
                { };

            # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=600420
            easy-floorplan =
              prev.callPackage
                "${inputs.easy-floorplan}/pkgs/servers/home-assistant/custom-lovelace-modules/easy-floorplan/package.nix"
                { };
          };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=467867
          gamedig = prev.callPackage (import "${inputs.gamedig}/pkgs/by-name/ga/gamedig/package.nix") { };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=590575
          netdata = prev.callPackage (import "${inputs.netdata}/pkgs/tools/system/netdata") { };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=595163
          ollama-exporter =
            prev.callPackage (import "${inputs.ollama-exporter}/pkgs/by-name/ol/ollama-exporter/package.nix")
              { };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=591404
          superfile =
            prev.callPackage (import "${inputs.superfile}/pkgs/by-name/su/superfile/package.nix")
              { };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=601112
          tautulli = prev.callPackage (import "${inputs.tautulli}/pkgs/by-name/ta/tautulli/package.nix") { };
        })

        # TODO remove when resolved
        (_: prev: {
          # - This version of IDEA has multiple known security vulnerabilities, see NIXPKGS-2026-2269: https://tracker.security.nixos.org/issues/NIXPKGS-2026-2269.
          #   The package `jetbrains.idea-oss` is currently not receiving updates in nixpkgs, consider using `jetbrains.idea`.
          # - This version of PyCharm has multiple known security vulnerabilities, see NIXPKGS-2026-2269: https://tracker.security.nixos.org/issues/NIXPKGS-2026-2269.
          #   The package `jetbrains.pycharm-oss` is currently not receiving updates in nixpkgs, consider using `jetbrains.pycharm`.
          intellij-idea-oss = prev.intellij-idea;
          pycharm-oss = prev.pycharm;
        })

        (_: prev: {
          pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
            (pythonFinal: _: {
              hindsight-common = pythonFinal.callPackage ./hindsight-common { };
            })
          ];

          wallpaper = prev.callPackage ./wallpaper { };
        })
      ];
    };
}
