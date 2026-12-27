{
  description = "Local package overlays";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs?ref=nixos-unstable";

    bazecor = {
      url = "github:NixOS/nixpkgs/pull/603418/head";
      flake = false;
    };

    bookorbit = {
      url = "github:NixOS/nixpkgs/pull/600080/head";
      flake = false;
    };

    gamedig = {
      url = "github:NixOS/nixpkgs/pull/467867/head";
      flake = false;
    };

    headplane = {
      url = "github:NixOS/nixpkgs/pull/607863/head";
      flake = false;
    };

    "home-assistant-custom-lovelace-modules.easy-floorplan" = {
      url = "github:NixOS/nixpkgs/pull/606643/head";
      flake = false;
    };

    "home-assistant-custom-lovelace-modules.mini-graph-card" = {
      url = "github:NixOS/nixpkgs/pull/607853/head";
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

    prowlarr = {
      url = "github:NixOS/nixpkgs/pull/605247/head";
      flake = false;
    };

    radarr = {
      url = "github:NixOS/nixpkgs/pull/606659/head";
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
    let
      preferNewer =
        prev: name: override:
        if
          prev ? ${name}
          # Nix only sorts "pre" before a release, "-dev" would count as newer
          && nixpkgs.lib.versionAtLeast (nixpkgs.lib.replaceStrings [ "-dev" ] [ "pre" ]
            prev.${name}.version
          ) override.version
        then
          throw "${name} ${prev.${name}.version} in nixpkgs is at least ${override.version}; remove this override"
        else
          override;

      # nixos-unstable still ships .NET SDK 10.0.404
      applyPatchesOlderDotnet =
        prev: args:
        prev.applyPatches (
          args
          // {
            postPatch = args.postPatch + ''
              substituteInPlace global.json --replace-fail '10.0.405' '10.0.404'
            '';
          }
        );
    in
    {
      overlays.default = nixpkgs.lib.composeManyExtensions [
        (_: prev: {
          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=603418
          bazecor = preferNewer prev "bazecor" (
            prev.callPackage (import "${inputs.bazecor}/pkgs/by-name/ba/bazecor/package.nix") { }
          );

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=600080
          bookorbit = preferNewer prev "bookorbit" (
            prev.callPackage (import "${inputs.bookorbit}/pkgs/by-name/bo/bookorbit/package.nix") { }
          );

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=467867
          gamedig = preferNewer prev "gamedig" (
            prev.callPackage (import "${inputs.gamedig}/pkgs/by-name/ga/gamedig/package.nix") { }
          );

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=607863
          headplane = preferNewer prev "headplane" (
            prev.callPackage (import "${inputs.headplane}/pkgs/by-name/he/headplane/package.nix") { }
          );

          home-assistant-custom-lovelace-modules = prev.home-assistant-custom-lovelace-modules // {
            # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=606643
            easy-floorplan = preferNewer prev.home-assistant-custom-lovelace-modules "easy-floorplan" (
              prev.callPackage (import "${
                inputs."home-assistant-custom-lovelace-modules.easy-floorplan"
              }/pkgs/servers/home-assistant/custom-lovelace-modules/easy-floorplan/package.nix") { }
            );

            # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=607853
            mini-graph-card = preferNewer prev.home-assistant-custom-lovelace-modules "mini-graph-card" (
              prev.callPackage (import "${
                inputs."home-assistant-custom-lovelace-modules.mini-graph-card"
              }/pkgs/servers/home-assistant/custom-lovelace-modules/mini-graph-card/package.nix") { }
            );
          };

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=590575
          netdata = preferNewer prev "netdata" (
            prev.callPackage (import "${inputs.netdata}/pkgs/tools/system/netdata") { }
          );

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=595163
          ollama-exporter = preferNewer prev "ollama-exporter" (
            prev.callPackage (import "${inputs.ollama-exporter}/pkgs/by-name/ol/ollama-exporter/package.nix")
              { }
          );

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=605247
          prowlarr = preferNewer prev "prowlarr" (
            prev.callPackage (import "${inputs.prowlarr}/pkgs/by-name/pr/prowlarr/package.nix") {
              applyPatches = applyPatchesOlderDotnet prev;
            }
          );

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=606659
          radarr = preferNewer prev "radarr" (
            prev.callPackage (import "${inputs.radarr}/pkgs/by-name/ra/radarr/package.nix") {
              applyPatches = applyPatchesOlderDotnet prev;
            }
          );

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=591404
          superfile = preferNewer prev "superfile" (
            prev.callPackage (import "${inputs.superfile}/pkgs/by-name/su/superfile/package.nix") { }
          );

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=601112
          tautulli = preferNewer prev "tautulli" (
            prev.callPackage (import "${inputs.tautulli}/pkgs/by-name/ta/tautulli/package.nix") { }
          );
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
