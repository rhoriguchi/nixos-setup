{
  config,
  lib,
  pkgs,
  ...
}:
let
  containerCfg = config.containers.tvtracktime-application.config;

  rootBindmountDir = "/mnt/bindmount/tvtracktime";
  seaweedfsBindmountDir = "${rootBindmountDir}/seaweedfs";

  version = "1.3.13";
in
{
  sops = {
    secrets = {
      "services/tvTrackTime/dockerRegistryPassword".restartUnits = [
        config.systemd.services."container@tvtracktime-application".name
      ];

      "tvtracktime-postgres+services/tvTrackTime/postgres/password" = {
        key = "services/tvTrackTime/postgres/password";

        owner = "postgres";
        group = "postgres";

        restartUnits = [ config.systemd.services."container@tvtracktime-application".name ];
      };

      "tvtracktime-backend+services/tvTrackTime/postgres/password" = {
        key = "services/tvTrackTime/postgres/password";
      };

      "services/tvTrackTime/seaweedfs/backendAccessKey" = { };
      "services/tvTrackTime/seaweedfs/backendSecretKey" = { };
      "services/tvTrackTime/seaweedfs/rendererAccessKey" = { };
      "services/tvTrackTime/seaweedfs/rendererSecretKey" = { };
      "services/tvTrackTime/seaweedfs/netdataAccessKey" = { };
      "services/tvTrackTime/seaweedfs/netdataSecretKey" = { };

      "services/tvTrackTime/backend/jwtSecret" = { };
      "services/tvTrackTime/backend/turnstileSecret" = { };
      "services/tvTrackTime/backend/tvdbApiKey" = { };
      "services/tvTrackTime/backend/tmdbAccessToken" = { };
      "services/tvTrackTime/backend/githubToken" = { };
      "services/tvTrackTime/backend/resendApiKey" = { };

      "services/tvTrackTime/demoApiKey" = { };
    };

    templates = {
      "services.tvtracktime.seaweedfs.s3ConfigFile" = {
        uid = 1000;
        gid = 1000;

        content = lib.toJSON {
          identities = [
            {
              name = "backend";

              credentials = [
                {
                  accessKey = config.sops.placeholder."services/tvTrackTime/seaweedfs/backendAccessKey";
                  secretKey = config.sops.placeholder."services/tvTrackTime/seaweedfs/backendSecretKey";
                }
              ];

              actions = [
                "List:tvtracktime"
              ]
              ++
                lib.concatMap
                  (prefix: [
                    "Read:tvtracktime/${prefix}/*"
                    "Write:tvtracktime/${prefix}/*"
                  ])
                  [
                    "series"
                    "series-preview"
                    "person"
                    "characters"
                    "watch-providers"
                  ];
            }

            {
              name = "renderer";

              credentials = [
                {
                  accessKey = config.sops.placeholder."services/tvTrackTime/seaweedfs/rendererAccessKey";
                  secretKey = config.sops.placeholder."services/tvTrackTime/seaweedfs/rendererSecretKey";
                }
              ];

              actions = [
                "Read:tvtracktime/previews/*"
                "Write:tvtracktime/previews/*"
              ];
            }

            {
              name = "netdata";

              credentials = [
                {
                  accessKey = config.sops.placeholder."services/tvTrackTime/seaweedfs/netdataAccessKey";
                  secretKey = config.sops.placeholder."services/tvTrackTime/seaweedfs/netdataSecretKey";
                }
              ];

              actions = [
                "Read:tvtracktime"
                "List:tvtracktime"
                "Write:tvtracktime/netdata-s3check/*"
              ];
            }

            {
              name = "anonymous";
              actions = [
                "Read"
              ];
            }
          ];
        };

        restartUnits = [ config.systemd.services."container@tvtracktime-application".name ];
      };

      "services.tvtracktime.backend.environmentFile" = {
        content = ''
          POSTGRES_PASSWORD=${
            config.sops.placeholder."tvtracktime-backend+services/tvTrackTime/postgres/password"
          }

          S3_ACCESS_KEY=${config.sops.placeholder."services/tvTrackTime/seaweedfs/backendAccessKey"}
          S3_SECRET_KEY=${config.sops.placeholder."services/tvTrackTime/seaweedfs/backendSecretKey"}

          DEMO_API_KEY=${config.sops.placeholder."services/tvTrackTime/demoApiKey"}

          JWT_SECRET=${config.sops.placeholder."services/tvTrackTime/backend/jwtSecret"}
          TURNSTILE_SECRET=${config.sops.placeholder."services/tvTrackTime/backend/turnstileSecret"}
          TVDB_API_KEY=${config.sops.placeholder."services/tvTrackTime/backend/tvdbApiKey"}
          TMDB_ACCESS_TOKEN=${config.sops.placeholder."services/tvTrackTime/backend/tmdbAccessToken"}
          GITHUB_TOKEN=${config.sops.placeholder."services/tvTrackTime/backend/githubToken"}
          RESEND_API_KEY=${config.sops.placeholder."services/tvTrackTime/backend/resendApiKey"}
        '';

        restartUnits = [ config.systemd.services."container@tvtracktime-application".name ];
      };

      "services.tvtracktime.renderer.environmentFile" = {
        content = ''
          DEMO_API_KEY=${config.sops.placeholder."services/tvTrackTime/demoApiKey"}
          S3_ACCESS_KEY=${config.sops.placeholder."services/tvTrackTime/seaweedfs/rendererAccessKey"}
          S3_SECRET_KEY=${config.sops.placeholder."services/tvTrackTime/seaweedfs/rendererSecretKey"}
        '';

        restartUnits = [ config.systemd.services."container@tvtracktime-application".name ];
      };

      "services.netdata.s3checkCollector" = lib.mkIf config.services.custom-netdata.enable {
        content = lib.toJSON {
          jobs = [
            {
              name = "SeaweedFS";
              mode_lifecycle = {
                source = {
                  endpoint = "http://${config.containers.tvtracktime-application.localAddress}:8333";
                  region = "us-east-1";
                  bucket = "tvtracktime";
                  credentials = {
                    access_key_id = config.sops.placeholder."services/tvTrackTime/seaweedfs/netdataAccessKey";
                    secret_access_key = config.sops.placeholder."services/tvTrackTime/seaweedfs/netdataSecretKey";
                  };
                };
              };
            }
          ];
        };

        owner = config.services.netdata.user;
        group = config.services.netdata.group;

        reloadUnits = [ config.systemd.services.netdata.name ];
      };
    };
  };

  system.fsPackages = [ pkgs.bindfs ];
  fileSystems.${seaweedfsBindmountDir} = {
    depends = [ "/var/lib/tvtracktime-seaweedfs" ];
    device = "/var/lib/tvtracktime-seaweedfs";
    fsType = "fuse.bindfs";
    noCheck = true;
    options = [
      "map=root/1000:@root/@1000"
    ];
  };

  systemd.tmpfiles.rules = [
    "d /var/lib/tvtracktime-postgresql 0750 ${toString containerCfg.users.users.postgres.uid} ${toString containerCfg.users.groups.postgres.gid}"
    "d /var/lib/tvtracktime-seaweedfs 0750 root root"

    "d ${rootBindmountDir} 0750 root root"
    "d ${seaweedfsBindmountDir} 0750 root root"
  ];

  services.custom-netdata.extraGoCollectors."go.d/s3check.conf" =
    lib.mkIf config.services.custom-netdata.enable
      config.sops.templates."services.netdata.s3checkCollector".path;

  containers.tvtracktime-application = {
    autoStart = true;
    ephemeral = true;

    # Allow BPF system calls and capabilities required by crun/podman inside systemd-nspawn.
    # Without these, crun fails with "crun: bpf create: Operation not permitted: OCI permission denied".
    additionalCapabilities = [
      "CAP_BPF"
      "CAP_SYS_ADMIN"
    ];

    extraFlags = [
      "--system-call-filter=bpf"
    ];

    privateNetwork = true;
    hostAddress = "169.254.1.1";
    localAddress = "169.254.1.150";

    sopsPaths = [
      config.sops.secrets."services/tvTrackTime/dockerRegistryPassword".path
      config.sops.secrets."tvtracktime-postgres+services/tvTrackTime/postgres/password".path

      config.sops.templates."services.tvtracktime.backend.environmentFile".path
      config.sops.templates."services.tvtracktime.seaweedfs.s3ConfigFile".path
      config.sops.templates."services.tvtracktime.renderer.environmentFile".path
    ];

    bindMounts = {
      "${containerCfg.services.postgresql.dataDir}" = {
        isReadOnly = false;
        hostPath = "/var/lib/tvtracktime-postgresql";
      };

      "/var/lib/seaweedfs" = {
        isReadOnly = false;
        hostPath = seaweedfsBindmountDir;
      };
    };

    config = {
      systemd.services.postgresql.postStart = ''
        password="$(cat ${
          config.sops.secrets."tvtracktime-postgres+services/tvTrackTime/postgres/password".path
        })"
        ${containerCfg.services.postgresql.package}/bin/psql -tAc "ALTER ROLE tvtracktime WITH PASSWORD '$password';"
      '';

      services = {
        postgresql = {
          enable = true;

          enableTCPIP = true;
          authentication = ''
            host tvtracktime tvtracktime 10.88.0.0/16 scram-sha-256
            host tvtracktime tvtracktime ${config.containers.tvtracktime-application.hostAddress}/32 scram-sha-256
          '';

          ensureDatabases = [ "tvtracktime" ];
          ensureUsers = [
            {
              name = "tvtracktime";
              ensureDBOwnership = true;
            }
          ];
        };

        custom-netdata.extraPrometheusJobs = [
          {
            name = "TvTrackTime";
            url = "http://127.0.0.1:8080/metrics";
          }
        ];
      };

      virtualisation = {
        podman.defaultNetwork.settings.dns_enabled = true;

        oci-containers.containers = {
          seaweedfs = {
            image = "docker.io/chrislusf/seaweedfs:4.48";

            ports = [ "8333:8333" ];

            cmd = [
              "server"

              "-s3"
              "-s3.config=/etc/seaweedfs/s3.json"
            ];

            volumes = [
              "${
                config.sops.templates."services.tvtracktime.seaweedfs.s3ConfigFile".path
              }:/etc/seaweedfs/s3.json:ro"
              "/var/lib/seaweedfs:/data"
            ];
          };

          backend = {
            image = "ghcr.io/rhoriguchi/tvtracktime/backend:${version}";

            login = {
              registry = "ghcr.io";
              username = "rhoriguchi";
              passwordFile = config.sops.secrets."services/tvTrackTime/dockerRegistryPassword".path;
            };

            ports = [ "8080:8080" ];

            environmentFiles = [
              config.sops.templates."services.tvtracktime.backend.environmentFile".path
            ];

            environment = {
              SPRING_PROFILES_ACTIVE = "prod";

              POSTGRES_HOST = "10.88.0.1";
              POSTGRES_PORT = toString containerCfg.services.postgresql.settings.port;
              POSTGRES_DB = "tvtracktime";
              POSTGRES_USER = "tvtracktime";

              S3_URL = "http://seaweedfs:8333";
              S3_BUCKET = "tvtracktime";

              TZ = config.time.timeZone;
            };
          };

          frontend = {
            image = "ghcr.io/rhoriguchi/tvtracktime/frontend:${version}";

            login = {
              registry = "ghcr.io";
              username = "rhoriguchi";
              passwordFile = config.sops.secrets."services/tvTrackTime/dockerRegistryPassword".path;
            };

            ports = [ "80:8080" ];
          };

          frontend-renderer = {
            image = "ghcr.io/rhoriguchi/tvtracktime/frontend-renderer:${version}";

            login = {
              registry = "ghcr.io";
              username = "rhoriguchi";
              passwordFile = config.sops.secrets."services/tvTrackTime/dockerRegistryPassword".path;
            };

            extraOptions = [
              "--add-host=tvtracktime.com:${config.containers.tvtracktime-application.hostAddress}"
            ];

            environmentFiles = [
              config.sops.templates."services.tvtracktime.renderer.environmentFile".path
            ];

            environment = {
              FRONTEND_URL = "http://tvtracktime.com";
              BACKEND_URL = "http://backend:8080";
              S3_URL = "http://seaweedfs:8333";
              S3_BUCKET = "tvtracktime";
            };
          };
        };
      };

      networking.firewall.allowedTCPPorts = [
        containerCfg.services.postgresql.settings.port
      ];
    };
  };
}
