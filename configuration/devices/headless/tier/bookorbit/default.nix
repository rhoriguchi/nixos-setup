{
  config,
  lib,
  libCustom,
  pkgs,
  ...
}:
let
  kokoroPort = 8880;

  rootBindmountDir = "/mnt/bindmount/bookorbit";
  syncBooksBindmountDir = "${rootBindmountDir}/sync-Books";
  diskDelugeBindmountDir = "${rootBindmountDir}/disk-Deluge";

  requesterPermission = "book_request_access";

  autheliaUsers = import (
    libCustom.relativeToRoot "configuration/devices/headless/tier/authelia/users.nix"
  );

  adminPermissions =
    let
      restrictionPermission = "demo_restricted";

      source = lib.readFile "${config.services.bookorbit.package.src}/packages/types/src/permissions.ts";

      permissions = lib.pipe source [
        (lib.splitString "export enum Permission {")
        (parts: lib.elemAt parts 1)
        (lib.splitString "\n}")
        lib.head
        (lib.splitString "\n")
        (map (line: lib.match "[[:space:]]*[A-Za-z]+ = \"([a-z_]+)\",.*" line))
        (lib.filter (match: match != null))
        lib.concatLists
      ];
    in
    assert lib.assertMsg (
      lib.elem restrictionPermission permissions && lib.elem "manage_app_settings" permissions
    ) "Failed to extract the BookOrbit permissions, review ${config.services.bookorbit.package.src}";
    lib.remove restrictionPermission permissions;

  libraries = [
    {
      name = "Books";
      icon = "BookOpen";
      folders = [ syncBooksBindmountDir ];

      # immutable after creation
      organizationMode = "book_per_file";

      # series and number come from the path: Author/Series/NN. Title.ext.
      # The rule only sets those two fields, and ranks first so embedded and
      # provider values cannot override the folder layout
      metadataPrecedence = [
        "regex"
        "folderStructure"
        "embedded"
        "nfoFile"
        "opfFile"
        "sidecar"
      ];

      regexMetadata.rules = [
        {
          pattern = "^(?:.*/)?(?<series>[^/]+)/(?<seriesIndex>\\d+(?:\\.\\d+)?)\\s*[-.]\\s*[^/]+$";
          flags = "u";
        }
      ];

      watch = true;
      autoScanCronExpression = "0 * * * *";
      fileRenameEnabled = true;
      fileWriteEnabled = true;
      fileWriteKindleEnabled = true;
    }
  ];

  setupPythonScript =
    pkgs.writers.writePython3 "bookorbit-setup"
      {
        libraries = [ pkgs.python3Packages.requests ];
        flakeIgnore = [ "E501" ];
      }
      (
        lib.readFile (
          pkgs.replaceVars ./setup.py {
            baseUrl = "http://127.0.0.1:${toString config.services.bookorbit.environment.PORT}";

            adminUsername = "admin";
            adminName = "Admin";
            adminEmail = config.security.acme.defaults.email;

            adminUsernames = lib.pipe autheliaUsers [
              (lib.filterAttrs (_: value: lib.elem "admin" value.groups))
              lib.attrNames
              lib.toJSON
            ];
            adminPermissions = lib.toJSON adminPermissions;
            inherit requesterPermission;

            oidcProvider = lib.toJSON {
              slug = "authelia";
              displayName = "Authelia";
              issuerUri = "https://authelia.00a.ch";
              clientId = "bookorbit";
              scopes = "openid profile email groups";

              claimMapping = {
                username = "preferred_username";
                name = "name";
                email = "email";
                groups = "groups";
              };

              # applied once when a user is provisioned on first login; read-only access
              autoProvision = {
                enabled = true;
                allowLocalLinking = true;
                defaultPermissionNames = [
                  "library_download"
                  "opds_access"
                  requesterPermission
                ];
              };

              # BookOrbit allows exactly one permission per OIDC group
              groupMappings.admin = "manage_app_settings";
            };

            libraries = lib.toJSON libraries;
            defaultEbookLibrary = (lib.head libraries).name;

            indexerManager = lib.toJSON {
              name = "Prowlarr";
              type = "prowlarr";
              baseUrl = "http://127.0.0.1:${toString config.services.prowlarr.settings.server.port}";
              allowPrivateAddress = true;
              syncNewIndexers = false;
            };
            bookSources = lib.pipe config.services.declarr.config.prowlarr.indexer [
              (lib.filterAttrs (_: indexer: lib.elem "books" indexer.tags))
              lib.attrNames
              lib.toJSON
            ];

            downloadClients = lib.toJSON [
              {
                name = "Deluge";
                adapterType = "deluge";
                category = "bookorbit";

                baseUrl = "http://${config.containers.deluge.localAddress}:${toString config.containers.deluge.config.services.deluge.web.port}";
                password = "deluge";
                allowPrivateAddress = true;

                useHardlinks = false;
                pathMappings = [
                  {
                    remotePath = "/mnt/Data/Deluge";
                    localPath = diskDelugeBindmountDir;
                  }
                ];
              }
            ];

            ttsProvider = lib.toJSON {
              name = "Kokoro";
              baseUrl = "http://127.0.0.1:${toString kokoroPort}/v1";
              defaultModel = "kokoro";
              supportsVoiceDiscovery = true;
            };
          }
        )
      );

  hindsightSyncPythonScript =
    pkgs.writers.writePython3 "bookorbit-hindsight-sync"
      {
        libraries = [
          pkgs.python3Packages.psycopg2
          pkgs.python3Packages.hindsight-sync
        ];

        flakeIgnore = [
          "E501"
          "W503"
        ];
      }
      (
        lib.readFile (
          pkgs.replaceVars ./hindsight-sync/hindsight-sync.py {
            databaseUrl = config.services.bookorbit.environment.DATABASE_URL;
            hindsightApiUrl = "http://127.0.0.1:${config.systemd.services.hindsight.environment.HINDSIGHT_API_PORT}";
            strategy = lib.toJSON {
              retain_extraction_mode = "chunks";
              retain_chunk_size = 1500;
            };

            chapterSummariesQuery = lib.toJSON (lib.readFile ./hindsight-sync/chapter-summaries-query.md);
            charactersQuery = lib.toJSON (lib.readFile ./hindsight-sync/characters-query.md);
            factionsQuery = lib.toJSON (lib.readFile ./hindsight-sync/factions-query.md);
            glossaryQuery = lib.toJSON (lib.readFile ./hindsight-sync/glossary-query.md);
            locationsQuery = lib.toJSON (lib.readFile ./hindsight-sync/locations-query.md);
            openQuestionsQuery = lib.toJSON (lib.readFile ./hindsight-sync/open-questions-query.md);
            quotesQuery = lib.toJSON (lib.readFile ./hindsight-sync/quotes-query.md);
            relationshipsQuery = lib.toJSON (lib.readFile ./hindsight-sync/relationships-query.md);
            rulesQuery = lib.toJSON (lib.readFile ./hindsight-sync/rules-query.md);
            summaryQuery = lib.toJSON (lib.readFile ./hindsight-sync/summary-query.md);
            takeawaysQuery = lib.toJSON (lib.readFile ./hindsight-sync/takeaways-query.md);
            themesQuery = lib.toJSON (lib.readFile ./hindsight-sync/themes-query.md);
            timelineQuery = lib.toJSON (lib.readFile ./hindsight-sync/timeline-query.md);
            seriesNote = lib.toJSON (lib.readFile ./hindsight-sync/series-note.md);
          }
        )
      );
in
{
  assertions = [
    {
      assertion = lib.elem "nvidia" config.services.xserver.videoDrivers;
      message = "Kokoro requires the nvidia video driver";
    }
  ];

  system.fsPackages = [ pkgs.bindfs ];

  hardware.nvidia-container-toolkit.enable = true;

  fileSystems = {
    ${syncBooksBindmountDir} = {
      depends = [ config.services.syncthing.dataDir ];
      device = "${config.services.syncthing.dataDir}/Books";
      fsType = "fuse.bindfs";
      noCheck = true;
      options = [
        # tmpfiles `d` on the mount point would otherwise chmod the disk root through bindfs
        "chmod-ignore"
        "map=${
          lib.concatStringsSep ":" [
            "${config.services.syncthing.user}/${config.services.bookorbit.user}"
            "@${config.services.syncthing.group}/@${config.services.bookorbit.group}"
          ]
        }"
      ];
    };

    ${diskDelugeBindmountDir} = {
      depends = [ "/mnt/Data/Deluge" ];
      device = "/mnt/Data/Deluge";
      fsType = "fuse.bindfs";
      noCheck = true;
      options = [
        # tmpfiles `d` on the mount point would otherwise chmod the disk root through bindfs
        "chmod-ignore"
        "map=${
          lib.concatStringsSep ":" [
            "${toString config.ids.uids.deluge}/${config.services.bookorbit.user}"
            "@${toString config.ids.gids.deluge}/@${config.services.bookorbit.group}"
          ]
        }"
      ];
    };
  };

  systemd = {
    tmpfiles.rules = [
      "d ${rootBindmountDir} 0550 ${config.services.bookorbit.user} ${config.services.bookorbit.group}"
      "d ${syncBooksBindmountDir} 0550 ${config.services.bookorbit.user} ${config.services.bookorbit.group}"
      "d ${diskDelugeBindmountDir} 0550 ${config.services.bookorbit.user} ${config.services.bookorbit.group}"
    ];

    services.bookorbit-setup =
      let
        requiredUnits = [
          config.systemd.services.bookorbit.name
          config.systemd.services.prowlarr.name
          config.systemd.services.declarr.name
          config.systemd.services."container@deluge".name
          "${config.virtualisation.oci-containers.containers.kokoro.serviceName}.service"
        ];
      in
      {
        enable = config.services.bookorbit.enable;

        wants = requiredUnits;
        after = requiredUnits;
        wantedBy = [ "multi-user.target" ];

        script = "${setupPythonScript}";

        serviceConfig = {
          DynamicUser = true;
          Type = "oneshot";
          RemainAfterExit = true;

          LoadCredential = [
            "bookorbitAdminPassword:${config.sops.secrets."services/bookorbit/users/admin".path}"
            "bookorbitSetupBootstrapToken:${config.sops.secrets."services/bookorbit/setupBootstrapToken".path}"
            "bookorbitProwlarrApiKey:${config.sops.secrets."bookorbit+services/prowlarr/apiKey".path}"
          ];
        };
      };

    services.bookorbit-hindsight-sync = {
      wants = [ config.systemd.services.hindsight.name ];
      after = [
        config.systemd.services.bookorbit.name
        config.systemd.services.hindsight.name
        config.systemd.services.postgresql.name
      ];

      script = "${hindsightSyncPythonScript}";

      startAt = "*:0/15";

      serviceConfig = {
        Type = "oneshot";
        User = config.services.bookorbit.user;
        Group = config.services.bookorbit.group;

        StateDirectory = "bookorbit-hindsight-sync";

        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
        ];
      };
    };
  };

  sops = {
    secrets = {
      "services/bookorbit/jwtSecret" = { };
      "services/bookorbit/requestEncryptionKey" = { };

      "bookorbit+services/prowlarr/apiKey" = {
        key = "services/prowlarr/apiKey";

        restartUnits = [ config.systemd.services.bookorbit-setup.name ];
      };

      "services/bookorbit/setupBootstrapToken".restartUnits = [
        config.systemd.services.bookorbit-setup.name
      ];

      "services/bookorbit/users/admin".restartUnits = [
        config.systemd.services.bookorbit-setup.name
      ];
    };

    templates."services.bookorbit.environmentFile" = {
      content = ''
        JWT_SECRET=${config.sops.placeholder."services/bookorbit/jwtSecret"}
        SETUP_BOOTSTRAP_TOKEN=${config.sops.placeholder."services/bookorbit/setupBootstrapToken"}
        BOOK_REQUEST_ENCRYPTION_KEY=${config.sops.placeholder."services/bookorbit/requestEncryptionKey"}
      '';

      restartUnits = [ config.systemd.services.bookorbit.name ];
    };
  };

  # https://github.com/remsky/Kokoro-FastAPI
  virtualisation.oci-containers.containers.kokoro = {
    image = "ghcr.io/remsky/kokoro-fastapi-gpu:v0.10.0";

    devices = [ "nvidia.com/gpu=all" ];

    ports = [ "127.0.0.1:${toString kokoroPort}:${toString kokoroPort}" ];

    environment = {
      TZ = config.time.timeZone;

      PORT = toString kokoroPort;

      API_LOG_LEVEL = "INFO";
    };
  };

  services = {
    bookorbit = {
      enable = true;

      environmentFile = config.sops.templates."services.bookorbit.environmentFile".path;

      environment = {
        PORT = 6070;
        APP_URL = "https://bookorbit.00a.ch";
        LIBRARY_BROWSE_ROOT = rootBindmountDir;
        OIDC_ALLOW_LOCAL_ISSUERS = "true";
      };
    };

    infomaniak = {
      enable = true;

      hostnames = [ "bookorbit.00a.ch" ];
    };

    nginx = {
      enable = true;

      virtualHosts."bookorbit.00a.ch" = {
        enableACME = true;
        forceSSL = true;

        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString config.services.bookorbit.environment.PORT}";

          proxyWebsockets = true;

          extraConfig = ''
            proxy_buffering off;
          '';
        };
      };
    };
  };
}
