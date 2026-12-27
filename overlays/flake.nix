{
  description = "Local package overlays";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs?ref=nixos-unstable";

    bazecor = {
      url = "github:NixOS/nixpkgs/pull/603418/head";
      flake = false;
    };

    deluge = {
      url = "github:NixOS/nixpkgs/pull/607276/head";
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

    prometheus-borgmatic-exporter = {
      url = "github:NixOS/nixpkgs/pull/608222/head";
      flake = false;
    };

    "python3Packages.chromadb" = {
      url = "github:NixOS/nixpkgs/pull/607414/head";
      flake = false;
    };

    "python3Packages.hid-parser" = {
      url = "github:NixOS/nixpkgs/pull/607160/head";
      flake = false;
    };

    "python3Packages.opentelemetry-instrumentation" = {
      url = "github:NixOS/nixpkgs/pull/607096/head";
      flake = false;
    };

    "python3Packages.tables" = {
      url = "github:NixOS/nixpkgs/pull/607424/head";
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
    in
    {
      overlays.default = nixpkgs.lib.composeManyExtensions [
        (final: prev: {
          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=603418
          bazecor = preferNewer prev "bazecor" (
            prev.callPackage (import "${inputs.bazecor}/pkgs/by-name/ba/bazecor/package.nix") { }
          );

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=607276
          deluge-2_x =
            nixpkgs.lib.throwIf
              (prev.deluge-2_x.pname != "deluge-gtk" || prev.deluge-2_x ? dontCheckPythonMetadata)
              "deluge in nixpkgs changed; remove this override"
              (prev.callPackages (import "${inputs.deluge}/pkgs/applications/networking/p2p/deluge") { })
              .deluge-gtk;

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=467867
          gamedig = preferNewer prev "gamedig" (
            prev.callPackage (import "${inputs.gamedig}/pkgs/by-name/ga/gamedig/package.nix") { }
          );

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=607863
          headplane = preferNewer prev "headplane" (
            prev.callPackage (import "${inputs.headplane}/pkgs/by-name/he/headplane/package.nix") { }
          );

          home-assistant-custom-lovelace-modules = prev.home-assistant-custom-lovelace-modules // {
            # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=607853
            mini-graph-card = preferNewer prev.home-assistant-custom-lovelace-modules "mini-graph-card" (
              prev.callPackage (import "${
                inputs."home-assistant-custom-lovelace-modules.mini-graph-card"
              }/pkgs/servers/home-assistant/custom-lovelace-modules/mini-graph-card/package.nix") { }
            );
          };

          # TODO remove when upstream supports SQLAlchemy 2.1, it makes psycopg the
          # default driver of postgresql:// URLs
          llm-agents = prev.llm-agents // {
            hindsight =
              let
                python = final.python3.override {
                  self = python;
                  packageOverrides = _: pythonPrev: {
                    sqlalchemy = pythonPrev.sqlalchemy.overridePythonAttrs (oldAttrs: {
                      version = "2.0.54";
                      src = oldAttrs.src.override {
                        tag = "rel_2_0_54";
                        hash = "sha256-sAVr3h7c+S30p4SVTmz/cWCKqMlDG+H33vPHIMMlEns=";
                      };
                      disabledTestPaths = oldAttrs.disabledTestPaths ++ [ "test/ext/mypy" ];
                    });
                    # Only rebuilt because of the sqlalchemy override, its tests are flaky
                    moto = pythonPrev.moto.overridePythonAttrs { doCheck = false; };
                    # The override only reaches its test dependencies, use the cached build
                    inherit (prev.python3Packages) sentence-transformers;
                  };
                };
              in
              (prev.llm-agents.hindsight.override { python3 = python; }).overridePythonAttrs {
                # The Python project is named hindsight-api-slim
                dontCheckPythonMetadata = true;
              };
          };

          pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
            (pythonFinal: pythonPrev: {
              # TODO remove when fixed in nixpkgs
              fastmcp =
                nixpkgs.lib.throwIf (nixpkgs.lib.versionOlder "3.4.7" pythonPrev.fastmcp.version)
                  "fastmcp ${pythonPrev.fastmcp.version} is newer than 3.4.7; remove this override"
                  (
                    pythonPrev.fastmcp.overridePythonAttrs (oldAttrs: {
                      # Snapshot lacks the fields added by mcp 2.x
                      disabledTests = oldAttrs.disabledTests ++ [ "test_storage_data_structure" ];
                    })
                  );

              # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=607160
              hid-parser =
                nixpkgs.lib.throwIf (nixpkgs.lib.hasInfix "flit_core" (pythonPrev.hid-parser.postPatch or ""))
                  "hid-parser in nixpkgs already relaxes the flit-core bound; remove this override"
                  (
                    pythonFinal.callPackage (import "${
                      inputs."python3Packages.hid-parser"
                    }/pkgs/development/python-modules/hid-parser") { }
                  );

              # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=607096
              opentelemetry-instrumentation-fastapi =
                let
                  package = pythonPrev.opentelemetry-instrumentation-fastapi;
                in
                nixpkgs.lib.throwIf
                  (nixpkgs.lib.versionOlder "0.64b0" package.version || (package.disabledTestPaths or [ ]) != [ ])
                  "opentelemetry-instrumentation-fastapi changed in nixpkgs; remove this override"
                  (
                    pythonFinal.callPackage (import "${
                      inputs."python3Packages.opentelemetry-instrumentation"
                    }/pkgs/development/python-modules/opentelemetry-instrumentation-fastapi") { }
                  );

              # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=607096
              opentelemetry-instrumentation-sqlalchemy =
                let
                  package = pythonPrev.opentelemetry-instrumentation-sqlalchemy;
                in
                nixpkgs.lib.throwIf
                  (
                    nixpkgs.lib.versionOlder "0.64b0" package.version
                    || nixpkgs.lib.elem "sqlalchemy" (package.pythonRelaxDeps or [ ])
                  )
                  "opentelemetry-instrumentation-sqlalchemy changed in nixpkgs; remove this override"
                  (
                    pythonFinal.callPackage (import "${
                      inputs."python3Packages.opentelemetry-instrumentation"
                    }/pkgs/development/python-modules/opentelemetry-instrumentation-sqlalchemy") { }
                  );

              # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=607414
              chromadb =
                let
                  package = pythonPrev.chromadb;
                in
                nixpkgs.lib.throwIf
                  (
                    nixpkgs.lib.versionOlder "1.5.9" package.version
                    || nixpkgs.lib.any (patch: nixpkgs.lib.hasSuffix "pytest-9-nodeid.patch" (toString patch)) (
                      package.patches or [ ]
                    )
                  )
                  "chromadb changed in nixpkgs; remove this override"
                  (
                    pythonFinal.callPackage
                      (import "${inputs."python3Packages.chromadb"}/pkgs/development/python-modules/chromadb")
                      {
                        zstd-c = prev.zstd;
                      }
                  );

              # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=607424
              tables =
                let
                  package = pythonPrev.tables;
                in
                nixpkgs.lib.throwIf
                  (
                    nixpkgs.lib.versionOlder "3.11.1" package.version
                    || nixpkgs.lib.any (
                      patch: nixpkgs.lib.hasSuffix "blosc2-filter-buffer-size.patch" (toString patch)
                    ) package.patches
                  )
                  "tables changed in nixpkgs; remove this override"
                  (
                    pythonFinal.callPackage (import "${
                      inputs."python3Packages.tables"
                    }/pkgs/development/python-modules/tables") { }
                  );
            })
          ];

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=590575
          netdata = preferNewer prev "netdata" (
            prev.callPackage (import "${inputs.netdata}/pkgs/tools/system/netdata") {
              # TODO remove when nixpkgs has CMake 4.6, older versions can read a
              # https://gitlab.kitware.com/utils/kwsys/-/merge_requests/396
              cmake =
                if nixpkgs.lib.versionAtLeast prev.cmake.version "4.6" then
                  nixpkgs.lib.warn "cmake ${prev.cmake.version} in nixpkgs includes the readdir errno fix; remove the netdata cmake patch" prev.cmake
                else if prev.stdenv.hostPlatform.isAarch64 then
                  prev.cmake.overrideAttrs (oldAttrs: {
                    patches = oldAttrs.patches ++ [
                      (prev.fetchpatch {
                        name = "cmake-kwsys-readdir-errno.patch";
                        url = "https://github.com/Kitware/CMake/commit/31bb7a02b577f641d0f74ab25c166e642b6d74d7.patch?full_index=1";
                        stripLen = 1;
                        extraPrefix = "Source/kwsys/";
                        includes = [ "Source/kwsys/Directory.cxx" ];
                        hash = "sha256-JoJaY7roUtRQ50SizwNNqzJDAawemAyzO0U9BsW75EI=";
                      })
                    ];
                  })
                else
                  prev.cmake;
            }
          );

          # TODO remove when fixed in nixpkgs
          prometheus-deluge-exporter = prev.prometheus-deluge-exporter.overridePythonAttrs (oldAttrs: {
            postPatch = (oldAttrs.postPatch or "") + ''
              substituteInPlace setup.py --replace-fail '2.4.0' '${oldAttrs.version}'
            '';
          });

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=608222
          prometheus-borgmatic-exporter = preferNewer prev "prometheus-borgmatic-exporter" (
            prev.callPackage
              (import "${inputs.prometheus-borgmatic-exporter}/pkgs/by-name/pr/prometheus-borgmatic-exporter/package.nix")
              { }
          );

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=595163
          ollama-exporter = preferNewer prev "ollama-exporter" (
            prev.callPackage (import "${inputs.ollama-exporter}/pkgs/by-name/ol/ollama-exporter/package.nix")
              { }
          );

          # TODO remove when merged https://nixpkgs-tracker.ocfox.me/?pr=606659
          radarr = preferNewer prev "radarr" (
            prev.callPackage (import "${inputs.radarr}/pkgs/by-name/ra/radarr/package.nix") { }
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
