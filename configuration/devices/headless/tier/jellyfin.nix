{
  config,
  lib,
  libCustom,
  pkgs,
  ...
}:
let
  rootBindmountDir = "/mnt/bindmount/jellyfin";
  syncSeriesBindmountDir = "${rootBindmountDir}/sync-Series";
  diskMoviesBindmountDir = "${rootBindmountDir}/disk-Movies";
  diskSeriesBindmountDir = "${rootBindmountDir}/disk-Series";

  transcodeDir = "/run/jellyfin/transcode";

  autheliaUsers = import (
    libCustom.relativeToRoot "configuration/devices/headless/tier/authelia/users.nix"
  );
in
{
  sops.secrets = {
    "services/authelia/oidc/clientSecrets/jellyfin/secret".restartUnits = [
      config.systemd.services.jellyfin-setup.name
    ];

    "services/jellyfin/users/admin" = {
      owner = config.services.jellyfin.user;
      group = config.services.jellyfin.group;

      restartUnits = [ config.systemd.services.jellyfin.name ];
    };
    "services/jellyfin/users/samsung_tv" = {
      owner = config.services.jellyfin.user;
      group = config.services.jellyfin.group;

      restartUnits = [ config.systemd.services.jellyfin.name ];
    };

    "jellyfin+services/jellyfin/apiKeys/bazarr" = {
      key = "services/jellyfin/apiKeys/bazarr";

      owner = config.services.jellyfin.user;
      group = config.services.jellyfin.group;

      restartUnits = [ config.systemd.services.jellyfin.name ];
    };

    "jellyfin+services/jellyfin/apiKeys/cleanupEmptyDirs" = {
      key = "services/jellyfin/apiKeys/cleanupEmptyDirs";

      owner = config.services.jellyfin.user;
      group = config.services.jellyfin.group;

      restartUnits = [ config.systemd.services.jellyfin.name ];
    };

    "jellyfin+services/jellyfin/apiKeys/radarr" = {
      key = "services/jellyfin/apiKeys/radarr";

      owner = config.services.jellyfin.user;
      group = config.services.jellyfin.group;

      restartUnits = [ config.systemd.services.jellyfin.name ];
    };

    "jellyfin+services/jellyfin/apiKeys/sonarr" = {
      key = "services/jellyfin/apiKeys/sonarr";

      owner = config.services.jellyfin.user;
      group = config.services.jellyfin.group;

      restartUnits = [ config.systemd.services.jellyfin.name ];
    };
  };

  system.fsPackages = [ pkgs.bindfs ];
  fileSystems = {
    "${syncSeriesBindmountDir}" = {
      depends = [ config.services.syncthing.dataDir ];
      device = "${config.services.syncthing.dataDir}/Series";
      fsType = "fuse.bindfs";
      noCheck = true;
      options = [
        # tmpfiles `d` on the mount point would otherwise chmod the disk root through bindfs
        "chmod-ignore"
        "perms=0550"
        "map=${
          lib.concatStringsSep ":" [
            "${config.services.syncthing.user}/${config.services.jellyfin.user}"
            "@${config.services.syncthing.group}/@${config.services.jellyfin.group}"
          ]
        }"
      ];
    };

    "${diskMoviesBindmountDir}" = {
      depends = [ "/mnt/Data/Movies" ];
      device = "/mnt/Data/Movies";
      fsType = "fuse.bindfs";
      noCheck = true;
      options = [
        # tmpfiles `d` on the mount point would otherwise chmod the disk root through bindfs
        "chmod-ignore"
        "perms=0550"
        "map=${
          lib.concatStringsSep ":" [
            "root/${config.services.jellyfin.user}"
            "@root/@${config.services.jellyfin.group}"
          ]
        }"
      ];
    };

    "${diskSeriesBindmountDir}" = {
      depends = [ "/mnt/Data/Series" ];
      device = "/mnt/Data/Series";
      fsType = "fuse.bindfs";
      noCheck = true;
      options = [
        # tmpfiles `d` on the mount point would otherwise chmod the disk root through bindfs
        "chmod-ignore"
        "perms=0550"
        "map=${
          lib.concatStringsSep ":" [
            "root/${config.services.jellyfin.user}"
            "@root/@${config.services.jellyfin.group}"
          ]
        }"
      ];
    };
  };

  systemd = {
    tmpfiles.rules = [
      "d ${rootBindmountDir} 0550 ${config.services.jellyfin.user} ${config.services.jellyfin.group}"
      "d ${syncSeriesBindmountDir} 0550 ${config.services.jellyfin.user} ${config.services.jellyfin.group}"
      "d ${diskMoviesBindmountDir} 0550 ${config.services.jellyfin.user} ${config.services.jellyfin.group}"
      "d ${diskSeriesBindmountDir} 0550 ${config.services.jellyfin.user} ${config.services.jellyfin.group}"

      "d /run/jellyfin 0750 ${config.services.jellyfin.user} ${config.services.jellyfin.group}"
      "d ${transcodeDir} 0750 ${config.services.jellyfin.user} ${config.services.jellyfin.group}"
    ];

    services.jellyfin-setup = {
      enable = config.services.jellyfin.enable;

      after = [ config.systemd.services.jellyfin.name ];
      wants = [ config.systemd.services.jellyfin.name ];
      wantedBy = [ "multi-user.target" ];

      script = ''
        reload=0

        mediaBarFile="${config.services.jellyfin.dataDir}/plugins/configurations/Jellyfin.Plugin.MediaBar.xml"
        if [ -f "$mediaBarFile" ]; then
          old_hash="$(sha256sum "$mediaBarFile" | ${pkgs.gawk}/bin/awk '{print $1}')"

          ${pkgs.xmlstarlet}/bin/xmlstarlet ed -L \
            -u "/PluginConfiguration/WebConfig/EnableTrailers" \
              -v "false" \
            -u "/PluginConfiguration/WebConfig/MaxItems" \
              -v "10" \
            "$mediaBarFile"

          new_hash="$(sha256sum "$mediaBarFile" | ${pkgs.gawk}/bin/awk '{print $1}')"

          if [ "$old_hash" != "$new_hash" ]; then
              reload=1
          fi
        fi

        ssoAuthFile="${config.services.jellyfin.dataDir}/plugins/configurations/SSO-Auth.xml"
        if [ -f "$ssoAuthFile" ]; then
          old_hash="$(sha256sum "$ssoAuthFile" | ${pkgs.gawk}/bin/awk '{print $1}')"

          ${pkgs.xmlstarlet}/bin/xmlstarlet ed -L \
            -d "/PluginConfiguration/OidConfigs/item" \
            -s "/PluginConfiguration/OidConfigs" -t elem -n "item" \
            -s "/PluginConfiguration/OidConfigs/item" -t elem -n "key" \
            -s "/PluginConfiguration/OidConfigs/item/key" -t elem -n "string" \
              -v "authelia" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']" -t elem -n "value" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value" -t elem -n "PluginConfiguration" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration" -t elem -n "Enabled" \
              -v "true" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration" -t elem -n "OidEndpoint" \
              -v "https://authelia.00a.ch" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration" -t elem -n "OidClientId" \
              -v "jellyfin" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration" -t elem -n "OidSecret" \
              -v "$(cat ${
                config.sops.secrets."services/authelia/oidc/clientSecrets/jellyfin/secret".path
              })" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration" -t elem -n "SchemeOverride" \
              -v "https" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration" -t elem -n "DisablePushedAuthorization" \
              -v "true" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration" -t elem -n "OidScopes" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration/OidScopes" -t elem -n "string" \
              -v "groups" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration" -t elem -n "EnableAuthorization" \
              -v "true" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration" -t elem -n "RoleClaim" \
              -v "groups" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration" -t elem -n "EnableAllFolders" \
              -v "true" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration" -t elem -n "AdminRoles" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration/AdminRoles" -t elem -n "string" \
              -v "admin" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration" -t elem -n "Roles" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration/Roles" -t elem -n "string" \
              -v "admin" \
            -s "/PluginConfiguration/OidConfigs/item[key/string='authelia']/value/PluginConfiguration/Roles" -t elem -n "string" \
              -v "jellyfin" \
            "$ssoAuthFile"

          new_hash="$(sha256sum "$ssoAuthFile" | ${pkgs.gawk}/bin/awk '{print $1}')"

          if [ "$old_hash" != "$new_hash" ]; then
              reload=1
          fi
        fi

        if [ "$reload" -eq 1 ]; then
          echo "Restarting ${config.systemd.services.jellyfin.name}"
          systemctl restart ${config.systemd.services.jellyfin.name}
        fi
      '';

      serviceConfig.Type = "oneshot";
    };
  };

  services = {
    declarative-jellyfin = {
      enable = true;

      serverId = "56833fc00b574f6f9b9b51e30673ff02";

      logDir = "/var/log/jellyfin";

      apikeys = {
        Bazarr.keyPath = config.sops.secrets."jellyfin+services/jellyfin/apiKeys/bazarr".path;
        CleanupEmptyDirs.keyPath =
          config.sops.secrets."jellyfin+services/jellyfin/apiKeys/cleanupEmptyDirs".path;
        Radarr.keyPath = config.sops.secrets."jellyfin+services/jellyfin/apiKeys/radarr".path;
        Sonarr.keyPath = config.sops.secrets."jellyfin+services/jellyfin/apiKeys/sonarr".path;
      };

      users = {
        admin = {
          mutable = false;
          hashedPasswordFile = config.sops.secrets."services/jellyfin/users/admin".path;

          permissions = {
            isAdministrator = true;
            isHidden = true;
          };
        };

        samsung_tv = {
          mutable = false;
          hashedPasswordFile = config.sops.secrets."services/jellyfin/users/samsung_tv".path;

          loginAttemptsBeforeLockout = null;

          permissions = {
            isAdministrator = false;
            isHidden = true;
          };
        };
      }
      // lib.pipe autheliaUsers [
        (lib.filterAttrs (
          _: value:
          lib.any (group: lib.elem group value.groups) [
            "admin"
            "jellyfin"
          ]
        ))

        (lib.mapAttrs (
          _: value: {
            mutable = false;
            hashedPassword = "*";

            authenticationProviderId = "Jellyfin.Plugin.SSO_Auth.Api.SSOController";
            loginAttemptsBeforeLockout = null;

            permissions = {
              isAdministrator = lib.elem "admin" value.groups;
              isHidden = true;
            };
          }
        ))
      ];

      network = {
        localNetworkAddresses = [ "127.0.0.1" ];
        localNetworkSubnets = [
          "10.0.0.0/8"
          "172.16.0.0/12"
          "192.168.0.0/16"
        ]
        ++ lib.mapAttrsToList (_: value: value.localAddress) config.containers;
        enableRemoteAccess = false;
      };

      encoding = {
        hardwareAccelerationType =
          if lib.elem "nvidia" config.services.xserver.videoDrivers then "nvenc" else "none";

        transcodingTempPath = transcodeDir;
        enableSegmentDeletion = true;
        enableThrottling = true;
      };

      system = {
        serverName = "Jellyfin";

        pluginRepositories =
          lib.mapAttrsToList
            (key: value: {
              content = {
                Enabled = true;
                Name = key;
                Url = value;
              };
              tag = "RepositoryInfo";
            })
            {
              "Jellyfin Stable" = "https://repo.jellyfin.org/files/plugin/manifest.json";

              "IAmParadox27" = "https://www.iamparadox.dev/jellyfin/plugins/manifest.json";
              "Intro Skipper" = "https://intro-skipper.org/manifest.json";
              "Jellyfin SSO" =
                "https://raw.githubusercontent.com/9p4/jellyfin-plugin-sso/manifest-release/manifest.json";
            };
      };

      libraries =
        lib.mapAttrs
          (
            _: value:
            value
            // {
              automaticRefreshIntervalDays = 30;
              enableChapterImageExtraction = true;
              extractChapterImagesDuringLibraryScan = true;
            }
            // lib.optionalAttrs (value.contentType == "tvshows") {
              enableAutomaticSeriesGrouping = true;
            }
          )
          {
            "Movies" = {
              contentType = "movies";
              pathInfos = [
                "${diskMoviesBindmountDir}/Movies"
              ];
            };
            "Anime Movies" = {
              contentType = "movies";
              pathInfos = [
                "${diskMoviesBindmountDir}/Anime"
              ];

              typeOptions.Movie = {
                metadataFetchers = [
                  "AniDB"
                  "TheMovieDb"
                  "The Open Movie Database"
                ];
                imageFetchers = [
                  "AniDB"
                  "TheMovieDb"
                  "The Open Movie Database"
                  "Embedded Image Extractor"
                  "Screen Grabber"
                ];
              };
            };

            "TV Shows" = {
              contentType = "tvshows";
              pathInfos = [
                "${syncSeriesBindmountDir}/Tv Shows"
                "${diskSeriesBindmountDir}/Tv Shows"
              ];
            };
            "Anime" = {
              contentType = "tvshows";
              pathInfos = [
                "${syncSeriesBindmountDir}/Anime"
                "${diskSeriesBindmountDir}/Anime"
              ];

              typeOptions = {
                Series = {
                  metadataFetchers = [
                    "AniDB"
                    "TheMovieDb"
                    "The Open Movie Database"
                  ];
                  imageFetchers = [
                    "AniDB"
                    "TheMovieDb"
                  ];
                };
                Season = {
                  metadataFetchers = [
                    "AniDB"
                    "TheMovieDb"
                  ];
                  imageFetchers = [
                    "AniDB"
                    "TheMovieDb"
                  ];
                };
                Episode = {
                  metadataFetchers = [
                    "AniDB"
                    "TheMovieDb"
                    "The Open Movie Database"
                  ];
                  imageFetchers = [
                    "TheMovieDb"
                    "The Open Movie Database"
                    "Embedded Image Extractor"
                    "Screen Grabber"
                  ];
                };
              };
            };
          };

      livetv.tunerHosts = [
        {
          # id = "57da0a2466504591b07e6aa1a352bfa1";
          url = "https://api.init7.net/tvchannels.m3u";
          type = "m3u";

          readAtNativeFramerate = true;
        }
      ];

      branding = {
        loginDisclaimer = ''
          <form action="https://jellyfin.00a.ch/sso/OID/start/authelia">
            <button class="raised block emby-button button-submit">
              Sign in with SSO
            </button>
          </form>
        '';

        customCss = ''
          a.raised.emby-button {
            padding: 0.9em 1em;
            color: inherit !important;
          }

          .disclaimerContainer {
            display: block;
          }
        '';
      };
    };

    infomaniak = {
      enable = true;

      hostnames = [ "jellyfin.00a.ch" ];
    };

    nginx = {
      enable = true;

      virtualHosts."jellyfin.00a.ch" = {
        enableACME = true;
        forceSSL = true;

        locations = lib.mkMerge [
          {
            "/" = {
              proxyPass = "http://127.0.0.1:${toString config.services.declarative-jellyfin.network.internalHttpPort}";

              proxyWebsockets = true;

              extraConfig = ''
                proxy_buffering off;
              '';
            };

            "/web/index.html" = {
              proxyPass = "http://127.0.0.1:${toString config.services.declarative-jellyfin.network.internalHttpPort}";

              extraConfig = ''
                # Needed for OIDC Authentication
                more_set_headers 'X-Frame-Options: SAMEORIGIN';
              '';
            };
          }

          (lib.genAttrs [ "/api-docs" "/metrics" ] (_: {
            return = 444;
          }))
        ];
      };
    };
  };

  networking.firewall.allowedUDPPorts = [ 7359 ];
}
