{
  config,
  lib,
  pkgs,
  ...
}:
let
  bazarrUid = 361;
  bazarrGid = 361;

  rootBindmountDir = "/mnt/bindmount/bazarr";
  syncSeriesBindmountDir = "${rootBindmountDir}/sync-series";
  diskSeriesBindmountDir = "${rootBindmountDir}/disk-series";
  diskMoviesBindmountDir = "${rootBindmountDir}/disk-movies";

  # https://github.com/jellyfin/jellyfin/blob/v12.2/Emby.Server.Implementations/Library/LibraryManager.cs#L792-L819
  # https://github.com/jellyfin/jellyfin/blob/v12.2/MediaBrowser.Common/Extensions/BaseExtensions.cs#L30-L35
  jellyfinLibraryId =
    name:
    lib.fileContents (
      pkgs.runCommand "jellyfin-library-id"
        {
          nativeBuildInputs = [
            pkgs.gawk
            pkgs.iconv
          ];
          libraryName = name;
        }
        ''
          md5hex="$(
            printf '%s' "MediaBrowser.Controller.Entities.CollectionFolderroot\\default\\$libraryName" \
              | iconv -f UTF-8 -t UTF-16LE \
              | md5sum \
              | awk '{print $1}'
          )"

          echo "''${md5hex:6:2}''${md5hex:4:2}''${md5hex:2:2}''${md5hex:0:2}-''${md5hex:10:2}''${md5hex:8:2}-''${md5hex:14:2}''${md5hex:12:2}-''${md5hex:16:4}-''${md5hex:20:12}" > $out
        ''
    );

  jellyfinLibraries = {
    anime = [
      "Anime"
      "Anime Movies"
    ];
    series-movies = [
      "TV Shows"
      "Movies"
    ];
  };

  jellyfinLibraryNames =
    type: contentType:
    lib.filter (
      name: config.services.declarative-jellyfin.libraries.${name}.contentType == contentType
    ) jellyfinLibraries.${type};

  getName =
    type:
    lib.pipe type [
      (lib.splitString "-")
      (map lib.toSentenceCase)
      (lib.concatStringsSep " ")
    ];

  getContainerCfg = type: config.containers."bazarr-${type}".config;
  containerCfg = getContainerCfg "anime";
  bazarrUserUid = toString containerCfg.users.users.${containerCfg.services.bazarr.user}.uid;
  bazarrGroupGid = toString containerCfg.users.groups.${containerCfg.services.bazarr.group}.gid;

  createContainer =
    type:
    let
      containerCfg = getContainerCfg type;
    in
    {
      autoStart = true;
      ephemeral = true;

      privateNetwork = true;
      hostAddress = "169.254.1.1";
      localAddress =
        {
          anime = "169.254.1.178";
          series-movies = "169.254.1.193";
        }
        .${type};

      bindMounts = {
        "${containerCfg.services.bazarr.dataDir}" = {
          isReadOnly = false;
          hostPath = "/var/lib/bazarr-${type}";
        };

        "${syncSeriesBindmountDir}" = {
          isReadOnly = false;
          hostPath = syncSeriesBindmountDir;
        };

        "${diskSeriesBindmountDir}" = {
          isReadOnly = false;
          hostPath = diskSeriesBindmountDir;
        };

        "${diskMoviesBindmountDir}" = {
          isReadOnly = false;
          hostPath = diskMoviesBindmountDir;
        };
      };

      sopsPaths = [
        config.sops.secrets."services/bazarr/anidb/apiClient".path
        config.sops.secrets."services/bazarr/apiKey".path
        config.sops.secrets."services/bazarr/jimaku/apiKey".path
        config.sops.secrets."services/bazarr/openSubtitles/password".path
        config.sops.secrets."services/bazarr/openSubtitles/username".path
        config.sops.secrets."bazarr+services/jellyfin/apiKeys/bazarr".path
        config.sops.secrets."bazarr+services/radarr/apiKey".path
        config.sops.secrets."bazarr+services/sonarr/apiKey".path
      ];

      config = {
        users = {
          users.${config.services.bazarr.user} = {
            group = config.services.bazarr.group;
            uid = bazarrUid;
          };

          groups.${config.services.bazarr.group}.gid = bazarrGid;
        };

        systemd.services.bazarr-setup = {
          enable = true;

          wants = [ containerCfg.systemd.services.bazarr.name ];
          after = [ containerCfg.systemd.services.bazarr.name ];
          wantedBy = [ "multi-user.target" ];

          script = ''
            dbFile="${containerCfg.services.bazarr.dataDir}/db/bazarr.db"
            if [ -f "$dbFile" ]; then
              ${pkgs.sqlite-interactive}/bin/sqlite3 "$dbFile" <<'EOF'
                DELETE FROM table_languages_profiles;

                INSERT OR REPLACE INTO table_languages_profiles (
                  profileId,
                  name,
                  items,
                  mustNotContain,
                  mustContain,
                  originalFormat
                )
                VALUES (
                  1,
                  'Default',
                  '[{"id": 1, "language": "en", "audio_exclude": "False", "audio_only_include": "False", "hi": "False", "forced": "False"}]',
                  '[]',
                  '[]',
                  0
                );
            EOF

              echo 'Restarting bazarr.service'
              systemctl restart bazarr.service
            fi
          '';

          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
          };
        };

        services = {
          bazarr = {
            enable = true;

            openFirewall = true;

            settings = {
              auth.apikey._secret = config.sops.secrets."services/bazarr/apiKey".path;

              general = {
                instance_name = "Bazarr ${getName type}";
                base_url = "/${type}";
                allowed_hosts = [ "bazarr.00a.ch" ];

                path_mappings = [
                  [
                    "/mnt/bindmount/sonarr/sync-Series"
                    syncSeriesBindmountDir
                  ]
                  [
                    "/mnt/bindmount/sonarr/disk-Series"
                    diskSeriesBindmountDir
                  ]
                ];

                path_mappings_movie = [
                  [
                    "/mnt/bindmount/radarr/disk-Movies"
                    diskMoviesBindmountDir
                  ]
                ];

                serie_default_enabled = true;
                serie_default_profile = 1;

                enabled_providers = [
                  "jimaku"
                  "opensubtitlescom"
                  "supersubtitles"
                  "tsukihime"
                  "tvsubtitles"
                  "yifysubtitles"

                  "whisperai"
                ];
                enabled_integrations = [ "anidb" ];

                use_whisper_fallback = true;
                use_whisper_fallback_series = true;
                parse_embedded_audio_track = true;

                use_jellyfin = true;
                use_radarr = true;
                use_sonarr = true;
              };

              opensubtitlescom = {
                username._secret = config.sops.secrets."services/bazarr/openSubtitles/username".path;
                password._secret = config.sops.secrets."services/bazarr/openSubtitles/password".path;
              };

              jimaku = {
                api_key._secret = config.sops.secrets."services/bazarr/jimaku/apiKey".path;
              };

              anidb = {
                api_client._secret = config.sops.secrets."services/bazarr/anidb/apiClient".path;
                api_client_ver = 1;
              };

              whisperai = {
                endpoint = "http://${
                  config.containers."bazarr-${type}".hostAddress
                }:${config.virtualisation.oci-containers.containers.subgen.environment.WEBHOOK_PORT}";

                pass_video_name = true;
              };

              # Never resync already timed Whisper output
              subsync.checker.blacklisted_providers = [ "whisperai" ];

              radarr =
                let
                  t = if type == "series-movies" then "movies" else type;
                in
                {
                  apikey._secret = config.sops.secrets."bazarr+services/radarr/apiKey".path;
                  ip = config.containers."radarr-${t}".localAddress;
                  port = config.containers."radarr-${t}".config.services.radarr.settings.server.port;
                  base_url = "/${t}";
                  sync_only_monitored_movies = true;
                  movies_sync = 15;
                };

              sonarr =
                let
                  t = if type == "series-movies" then "series" else type;
                in
                {
                  apikey._secret = config.sops.secrets."bazarr+services/sonarr/apiKey".path;
                  ip = config.containers."sonarr-${t}".localAddress;
                  port = config.containers."sonarr-${t}".config.services.sonarr.settings.server.port;
                  base_url = "/${t}";
                  sync_only_monitored_series = true;
                  series_sync = 15;
                };

              jellyfin = {
                url = "http://${
                  config.containers."bazarr-${type}".hostAddress
                }:${toString config.services.declarative-jellyfin.network.internalHttpPort}";
                apikey._secret = config.sops.secrets."bazarr+services/jellyfin/apiKeys/bazarr".path;

                update_series_library = true;
                series_library = jellyfinLibraryNames type "tvshows";
                series_library_ids = map jellyfinLibraryId (jellyfinLibraryNames type "tvshows");

                update_movie_library = true;
                movie_library = jellyfinLibraryNames type "movies";
                movie_library_ids = map jellyfinLibraryId (jellyfinLibraryNames type "movies");
              };
            };
          };
        };
      };
    };

  createNginxVirtualHostLocation =
    type:
    let
      containerCfg = getContainerCfg type;
    in
    {
      proxyPass = "http://${
        config.containers."bazarr-${type}".localAddress
      }:${toString containerCfg.services.bazarr.settings.general.port}";

      extraConfig = ''
        include /run/nginx-authelia/auth.conf;
      '';
    };
in
{
  assertions = [
    {
      assertion = !(lib.elem bazarrUid (lib.attrValues config.ids.uids));
      message = "Bazarr UID ${toString bazarrUid} is already in use in config.ids.uids";
    }
    {
      assertion = !(lib.elem bazarrGid (lib.attrValues config.ids.gids));
      message = "Bazarr GID ${toString bazarrGid} is already in use in config.ids.gids";
    }
  ];

  sops.secrets = {
    "services/bazarr/apiKey".restartUnits = [
      config.systemd.services."container@bazarr-anime".name
      config.systemd.services."container@bazarr-series-movies".name
    ];
    "services/bazarr/anidb/apiClient".restartUnits = [
      config.systemd.services."container@bazarr-anime".name
      config.systemd.services."container@bazarr-series-movies".name
    ];
    "services/bazarr/jimaku/apiKey".restartUnits = [
      config.systemd.services."container@bazarr-anime".name
      config.systemd.services."container@bazarr-series-movies".name
    ];
    "services/bazarr/openSubtitles/username".restartUnits = [
      config.systemd.services."container@bazarr-anime".name
      config.systemd.services."container@bazarr-series-movies".name
    ];
    "services/bazarr/openSubtitles/password".restartUnits = [
      config.systemd.services."container@bazarr-anime".name
      config.systemd.services."container@bazarr-series-movies".name
    ];
    "bazarr+services/jellyfin/apiKeys/bazarr" = {
      key = "services/jellyfin/apiKeys/bazarr";

      restartUnits = [
        config.systemd.services."container@bazarr-anime".name
        config.systemd.services."container@bazarr-series-movies".name
      ];
    };
    "bazarr+services/radarr/apiKey" = {
      key = "services/radarr/apiKey";

      restartUnits = [
        config.systemd.services."container@bazarr-anime".name
        config.systemd.services."container@bazarr-series-movies".name
      ];
    };
    "bazarr+services/sonarr/apiKey" = {
      key = "services/sonarr/apiKey";

      restartUnits = [
        config.systemd.services."container@bazarr-anime".name
        config.systemd.services."container@bazarr-series-movies".name
      ];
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
        "map=${
          lib.concatStringsSep ":" [
            "${config.services.syncthing.user}/${bazarrUserUid}"
            "@${config.services.syncthing.group}/@${bazarrGroupGid}"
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
        "map=${
          lib.concatStringsSep ":" [
            "root/${bazarrUserUid}"
            "@root/@${bazarrGroupGid}"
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
        "map=${
          lib.concatStringsSep ":" [
            "root/${bazarrUserUid}"
            "@root/@${bazarrGroupGid}"
          ]
        }"
      ];
    };
  };

  systemd.tmpfiles.rules = [
    "d /var/lib/bazarr-anime 0750 ${bazarrUserUid} ${bazarrGroupGid}"
    "d /var/lib/bazarr-series-movies 0750 ${bazarrUserUid} ${bazarrGroupGid}"

    "d ${rootBindmountDir} 0550 ${bazarrUserUid} ${bazarrGroupGid}"
    "d ${syncSeriesBindmountDir} 0550 ${bazarrUserUid} ${bazarrGroupGid}"
    "d ${diskSeriesBindmountDir} 0550 ${bazarrUserUid} ${bazarrGroupGid}"
    "d ${diskMoviesBindmountDir} 0550 ${bazarrUserUid} ${bazarrGroupGid}"
  ];

  containers = {
    bazarr-anime = createContainer "anime";
    bazarr-series-movies = createContainer "series-movies";
  };

  services = {
    infomaniak = {
      enable = true;

      hostnames = [ "bazarr.00a.ch" ];
    };

    nginx = {
      enable = true;

      virtualHosts."bazarr.00a.ch" = {
        enableACME = true;
        forceSSL = true;

        extraConfig = ''
          include /run/nginx-authelia/location.conf;
        '';

        locations = lib.mkMerge [
          {
            "/".return = "302 /anime";

            "/anime" = createNginxVirtualHostLocation "anime";
            "/series-movies" = createNginxVirtualHostLocation "series-movies";
          }

          (lib.genAttrs [ "/series" "/movies" ] (_: {
            return = "302 /series-movies";
          }))
        ];
      };
    };
  };
}
