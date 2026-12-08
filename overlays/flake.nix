{
  description = "Local package overlays";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs?ref=nixos-unstable";

    adguardhome = {
      url = "github:NixOS/nixpkgs/pull/598387/head";
      flake = false;
    };

    discord = {
      url = "github:NixOS/nixpkgs/pull/596428/head";
      flake = false;
    };

    easy-floorplan = {
      url = "github:NixOS/nixpkgs/pull/591874/head";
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

    open-webui = {
      url = "github:NixOS/nixpkgs/pull/596419/head";
      flake = false;
    };

    prowlarr = {
      url = "github:NixOS/nixpkgs/pull/595233/head";
      flake = false;
    };

    superfile = {
      url = "github:NixOS/nixpkgs/pull/591404/head";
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

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=596428
          discord = prev.callPackage (import "${inputs.discord}/pkgs/by-name/di/discord/package.nix") { };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=467867
          gamedig = prev.callPackage (import "${inputs.gamedig}/pkgs/by-name/ga/gamedig/package.nix") { };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=591874
          home-assistant-custom-lovelace-modules = prev.home-assistant-custom-lovelace-modules // {
            easy-floorplan =
              prev.callPackage
                (import "${inputs.easy-floorplan}/pkgs/servers/home-assistant/custom-lovelace-modules/easy-floorplan/package.nix")
                { };
          };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=590575
          netdata = prev.callPackage (import "${inputs.netdata}/pkgs/tools/system/netdata") { };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=595163
          ollama-exporter =
            prev.callPackage (import "${inputs.ollama-exporter}/pkgs/by-name/ol/ollama-exporter/package.nix")
              { };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=596419
          open-webui =
            prev.callPackage (import "${inputs.open-webui}/pkgs/by-name/op/open-webui/package.nix")
              { };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=595233
          prowlarr = prev.callPackage (import "${inputs.prowlarr}/pkgs/by-name/pr/prowlarr/package.nix") { };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=591404
          superfile =
            prev.callPackage (import "${inputs.superfile}/pkgs/by-name/su/superfile/package.nix")
              { };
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
          wallpaper = prev.callPackage ./wallpaper { };
        })
      ];
    };
}
