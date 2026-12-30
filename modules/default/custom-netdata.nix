{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.custom-netdata;

  isFleetParent = cfg.claimTokenFile != null;

  autheliaEnabled = lib.any (instance: instance.enable) (
    lib.attrValues config.services.authelia.instances
  );

  keaEnabled = lib.any (service: service.enable) [
    config.services.kea.dhcp4
    config.services.kea.dhcp6
  ];

  redisEnabled = lib.any (server: server.enable) (lib.attrValues config.services.redis.servers);

  hasCerts = lib.attrNames config.security.acme.certs != [ ];

  arrApiKey =
    apikey:
    lib.optionalAttrs (apikey != null && !(lib.isString apikey)) { apiKeyFile = apikey._secret; }
    // lib.optionalAttrs (lib.isString apikey) { environment.API_KEY = apikey; };

  # Netdata's default is only a C literal and overriding replaces it, so
  # extract it from the source to track upstream.
  defaultCgroupSearchPaths =
    let
      source = lib.readFile "${config.services.netdata.package.src}/src/collectors/cgroups.plugin/sys_fs_cgroup.c";

      block = lib.pipe source [
        (lib.splitString ''"search for cgroups in subpaths matching",'')
        (parts: lib.elemAt parts 1)
        (lib.splitString "), NULL")
        lib.head
        (lib.splitString "\n")
        (map (line: lib.match "[[:space:]]*\"([^\"]*)\".*" line))
        (lib.filter (match: match != null))
        lib.concatLists
        (lib.concatMapStringsSep " " lib.trim)
      ];
    in
    assert lib.assertMsg (lib.hasSuffix "*" block)
      "Failed to extract the netdata cgroup search defaults, review ${config.services.netdata.package.src}";
    block;
in
{
  options = {
    services = {
      custom-netdata = {
        enable = lib.mkEnableOption "Monitoring with Netdata";
        parent.enable = lib.mkEnableOption "Accepting streams from child nodes";
        child = {
          enable = lib.mkEnableOption "Streaming to a parent node";

          parentHostname = lib.mkOption {
            type = lib.types.nullOr lib.types.nonEmptyStr;
            default = null;
          };
          parentAddress = lib.mkOption {
            type = lib.types.nullOr lib.types.nonEmptyStr;
            default = null;
          };
        };
        claimTokenFile = lib.mkOption {
          type = lib.types.nullOr lib.types.path;
          default = null;
        };
        webPort = lib.mkOption {
          type = lib.types.port;
          default = 19999;
        };
        streamPort = lib.mkOption {
          type = lib.types.port;
          default = 19996;
          readOnly = true;
        };
        localApiKey = lib.mkOption {
          type = lib.types.nonEmptyStr;
          default = "nspawn-local";
          readOnly = true;
        };
        extraPrometheusJobs = lib.mkOption {
          type = lib.types.listOf (
            lib.types.submodule {
              options = {
                name = lib.mkOption { type = lib.types.nonEmptyStr; };
                url = lib.mkOption { type = lib.types.nonEmptyStr; };
                password = lib.mkOption {
                  type = lib.types.nullOr lib.types.nonEmptyStr;
                  default = null;
                };
                bearerTokenFile = lib.mkOption {
                  type = lib.types.nullOr lib.types.nonEmptyStr;
                  default = null;
                };
              };
            }
          );
          default = [ ];
        };
        extraGoCollectors = lib.mkOption {
          type = lib.types.attrsOf lib.types.path;
          default = { };
        };
        streamConf = lib.mkOption {
          type = lib.types.submodule {
            options = {
              apiKey = lib.mkOption { type = lib.types.nonEmptyStr; };
              text = lib.mkOption {
                type = lib.types.str;
                internal = true;
              };
              file = lib.mkOption {
                type = lib.types.path;
              };
            };
          };
        };
        healthAlarmNotify = lib.mkOption {
          type = lib.types.submodule {
            options = {
              text = lib.mkOption {
                type = lib.types.str;
                internal = true;
              };
              file = lib.mkOption {
                type = lib.types.path;
              };
              discordWebhookUrl = lib.mkOption {
                type = lib.types.nullOr lib.types.nonEmptyStr;
                default = null;
              };
            };
          };
          default = { };
        };
        ephemeral = lib.mkEnableOption "Marking this node as ephemeral (no disconnect alerts, auto-cleanup on the parent)";
        debug = lib.mkOption {
          type = lib.types.submodule {
            options = {
              enable = lib.mkOption {
                type = lib.types.bool;
                default = false;
              };
            };
          };
          default = { };
        };
      };

      authelia.instances = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule {
            config.settings.telemetry.metrics.enabled = lib.mkIf cfg.enable true;
          }
        );
      };
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = isFleetParent -> config.services.tailscale.enable;
        message = "When claimTokenFile is set tailscale service must be enabled";
      }
      {
        assertion = isFleetParent -> cfg.healthAlarmNotify.discordWebhookUrl != null;
        message = "When claimTokenFile is set healthAlarmNotify.discordWebhookUrl must be set";
      }
      {
        assertion =
          cfg.child.enable -> (cfg.child.parentHostname != null) != (cfg.child.parentAddress != null);
        message = "When child.enable is set exactly one of child.parentHostname or child.parentAddress must be set";
      }
      {
        assertion =
          cfg.child.enable -> (cfg.child.parentHostname != null -> config.services.tailscale.enable);
        message = "When child.parentHostname is set tailscale service must be enabled";
      }
    ];

    services = {
      custom-netdata = {
        streamConf = {
          text = lib.concatStringsSep "\n" (
            lib.optional cfg.child.enable ''
              [stream]
              enabled = yes
              api key = ${cfg.streamConf.apiKey}
              destination = ${
                if cfg.child.parentAddress != null then
                  cfg.child.parentAddress
                else
                  "${cfg.child.parentHostname}.tailnet"
              }:${toString cfg.streamPort}
            ''
            ++ lib.optional cfg.parent.enable ''
              [${cfg.streamConf.apiKey}]
              enabled = yes

              [${cfg.localApiKey}]
              enabled = yes
            ''
          );

          file = lib.mkDefault (pkgs.writeText "stream.conf" cfg.streamConf.text);
        };

        healthAlarmNotify = {
          text =
            if isFleetParent then
              ''
                SEND_DISCORD="YES"
                DISCORD_WEBHOOK_URL="${cfg.healthAlarmNotify.discordWebhookUrl}"
                DEFAULT_RECIPIENT_DISCORD="netdata"
              ''
            else
              "";

          file = lib.mkDefault (pkgs.writeText "health_alarm_notify.conf" cfg.healthAlarmNotify.text);
        };
      };

      bind.extraConfig = ''
        statistics-channels {
          inet 127.0.0.1 port 8653 allow { 127.0.0.1; };
        };
      '';

      declarative-jellyfin.system.enableMetrics = true;

      corerad.settings.debug = {
        address = "127.0.0.1:9430";
        prometheus = true;
      };

      home-assistant.config.prometheus.requires_auth = false;

      loki.configuration.server.register_instrumentation = true;

      mysql.ensureUsers = [
        {
          name = "netdata";
          ensurePermissions."*.*" = lib.concatStringsSep ", " [
            "PROCESS"
            "REPLICATION CLIENT"
            "USAGE"
          ];
        }
      ];

      nginx = {
        statusPage = true;

        virtualHosts.localhost.listenAddresses = [
          "127.0.0.1"
        ]
        ++ lib.optionals config.networking.enableIPv6 [ "[::1]" ];
      };

      open-webui.environment = lib.mkIf config.services.open-webui.enable {
        ENABLE_OTEL = "True";
        ENABLE_OTEL_METRICS = "True";
        OTEL_METRICS_OTLP_SPAN_EXPORTER = "http";
        OTEL_METRICS_EXPORTER_OTLP_ENDPOINT = "http://${config.services.opentelemetry-collector.settings.receivers.otlp.protocols.http.endpoint}/v1/metrics";
      };

      opentelemetry-collector = lib.mkIf config.services.open-webui.enable {
        enable = true;

        package = pkgs.opentelemetry-collector-contrib;

        settings = {
          receivers.otlp.protocols.http.endpoint = "127.0.0.1:4318";

          exporters.prometheus.endpoint = "127.0.0.1:9464";

          service = {
            # the collector's own metrics default to 127.0.0.1:8888, taken by hindsight
            telemetry.metrics.level = "none";

            pipelines.metrics = {
              receivers = [ "otlp" ];
              exporters = [ "prometheus" ];
            };
          };
        };
      };

      prometheus.exporters = {
        borgmatic = {
          enable = config.services.borgmatic.enable;

          user = "root";
          listenAddress = "127.0.0.1";
        };

        exportarr-bazarr = lib.recursiveUpdate {
          enable = config.services.bazarr.enable;

          port = 9708;

          url = "http://127.0.0.1:${toString config.services.bazarr.settings.general.port}${
            config.services.bazarr.settings.general.base_url or ""
          }";

          environment.INTERFACE = "127.0.0.1";
        } (arrApiKey (config.services.bazarr.settings.auth.apikey or null));

        exportarr-radarr = lib.recursiveUpdate {
          enable = config.services.radarr.enable;

          port = 9711;

          url = "http://127.0.0.1:${toString config.services.radarr.settings.server.port}${
            config.services.radarr.settings.server.urlbase or ""
          }";

          environment.INTERFACE = "127.0.0.1";
        } (arrApiKey (config.services.radarr.settings.auth.apikey or null));

        exportarr-sonarr = lib.recursiveUpdate {
          enable = config.services.sonarr.enable;

          port = 9709;

          url = "http://127.0.0.1:${toString config.services.sonarr.settings.server.port}${
            config.services.sonarr.settings.server.urlbase or ""
          }";

          environment.INTERFACE = "127.0.0.1";
        } (arrApiKey (config.services.sonarr.settings.auth.apikey or null));

        exportarr-prowlarr = lib.recursiveUpdate {
          enable = config.services.prowlarr.enable;

          port = 9710;

          url = "http://127.0.0.1:${toString config.services.prowlarr.settings.server.port}";

          environment = {
            INTERFACE = "127.0.0.1";
            PROWLARR__BACKFILL = "true";
          };
        } (arrApiKey (config.services.prowlarr.settings.auth.apikey or null));

        frr =
          let
            collectors = [
              "bfd"
              "bgp"
              "bgp6"
              "bgpl2vpn"
              "ospf"
              "pim"
              "route"
              "vrrp"
            ];

            enabledCollectors =
              lib.optional config.services.frr.bfdd.enable "bfd"
              ++ lib.optionals config.services.frr.bgpd.enable (
                [
                  "bgp"
                  "bgpl2vpn"
                ]
                ++ lib.optional config.networking.enableIPv6 "bgp6"
              )
              ++ lib.optional (config.services.frr.ospfd.enable || config.services.frr.ospf6d.enable) "ospf"
              ++ lib.optional config.services.frr.pimd.enable "pim"
              ++ lib.optional (lib.pipe config.services.frr [
                # Filter all keys that where renamed or removed
                (
                  module:
                  lib.removeAttrs module [
                    "babel"
                    "bfd"
                    "bgp"
                    "eigrp"
                    "fabric"
                    "isis"
                    "ldp"
                    "mgmt"
                    "nhrp"
                    "ospf"
                    "ospf6"
                    "pbr"
                    "pim"
                    "rip"
                    "ripng"
                    "sharp"
                    "static"
                    "zebra"
                  ]
                )

                lib.attrValues

                (lib.any (module: module.enable or false))
              ]) "route"
              ++ lib.optional config.services.frr.vrrpd.enable "vrrp";
          in
          {
            enable = lib.length enabledCollectors > 0;

            port = 9342;
            listenAddress = "127.0.0.1";

            group = "frrvty";

            inherit enabledCollectors;
            disabledCollectors = lib.subtractLists enabledCollectors collectors;
          };

        kea = {
          enable = keaEnabled;

          targets =
            lib.optional config.services.kea.dhcp4.enable "/run/kea/kea-dhcp4.socket"
            ++ lib.optional config.services.kea.dhcp6.enable "/run/kea/kea-dhcp6.socket";
        };

        pihole = {
          enable = config.services.pihole-web.enable;

          listenAddress = "127.0.0.1";

          piholeHostname = "127.0.0.1";
          piholePort = lib.pipe config.services.pihole-web.ports [
            (lib.splitString ",")
            lib.head
            lib.toInt
          ];
        };
      };

      headscale.settings.metrics_listen_addr = "127.0.0.1:9090";

      immich.environment = {
        IMMICH_TELEMETRY_INCLUDE = "all";
        IMMICH_API_METRICS_PORT = 8081;
        IMMICH_MICROSERVICES_METRICS_PORT = 8082;
      };

      kea = {
        dhcp4.settings.control-socket = lib.mkIf config.services.kea.dhcp4.enable {
          socket-type = "unix";
          socket-name = "/run/kea/kea-dhcp4.socket";
        };

        dhcp6.settings.control-socket = lib.mkIf config.services.kea.dhcp6.enable {
          socket-type = "unix";
          socket-name = "/run/kea/kea-dhcp6.socket";
        };
      };

      samba.settings.global."smbd profiling level" = "count";

      syncthing.settings.gui.metricsWithoutAuth = true;

      netdata = {
        enable = true;

        package = pkgs.netdata.override {
          withCloudUi = isFleetParent;
          withCups = true;
          withDBengine = isFleetParent;
          withDebug = cfg.debug.enable;
          withDem = false;
          withFreeIpmi = false;
          withIpmi = false;
          withLibbacktrace = cfg.debug.enable;
          withML = isFleetParent;
          withNdMcp = false;
          withNdsudo = true;
          withNetfilter = false;
          withNetflow = false;
          withNetworkViewer = false;
          withOtel = false;
          withSystemdJournal = false;
        };

        claimTokenFile = cfg.claimTokenFile;

        extraNdsudoPackages = [
          # Optical modules collector
          pkgs.ethtool

          # NVMe devices collector
          pkgs.nvme-cli

          # S.M.A.R.T. collector
          pkgs.smartmontools
        ]
        # Fail2ban collector
        ++ lib.optional config.services.fail2ban.enable config.services.fail2ban.package
        # Samba collector
        ++ lib.optional config.services.samba.enable config.services.samba.package;

        config =
          (
            if isFleetParent then
              {
                db = {
                  # https://learn.netdata.cloud/docs/netdata-agent/configuration/database
                  mode = "dbengine";
                  "storage tiers" = 3;

                  # Tier 0, per second data
                  "dbengine tier 0 disk space MB" = 0;
                  "dbengine tier 0 retention time" = "30d";

                  # Tier 1, per minute data
                  "dbengine tier 1 disk space MB" = 0;
                  "dbengine tier 1 retention time" = "3mo";

                  # Tier 2, per hour data
                  "dbengine tier 2 disk space MB" = 0;
                  "dbengine tier 2 retention time" = "1y";

                  "cleanup ephemeral hosts after" = "7d";
                };

                web = {
                  "bind to" = lib.concatStringsSep " " (
                    [
                      "127.0.0.1:${toString cfg.webPort}=${
                        lib.concatStringsSep "|" [
                          "badges"
                          "dashboard"
                          "management"
                          "netdata.conf"
                          "registry"
                        ]
                      }"
                    ]
                    ++ lib.optional cfg.parent.enable "*:${toString cfg.streamPort}=${
                      lib.concatStringsSep "|" [
                        "streaming"
                      ]
                    }"
                  );

                  "enable gzip compression" = "no";
                };

                logs.access = "off";
              }
            else
              {
                db.mode = "ram";

                web."bind to" = lib.concatStringsSep " " (
                  [
                    "127.0.0.1:${toString cfg.webPort}=${
                      lib.concatStringsSep "|" [
                        "dashboard"
                        "netdata.conf"
                      ]
                    }"
                  ]
                  ++ lib.optional cfg.parent.enable "127.0.0.1:${toString cfg.streamPort}=${
                    lib.concatStringsSep "|" [
                      "streaming"
                    ]
                  }"
                );
              }
          )
          // {
            global = lib.mkIf cfg.ephemeral { "is ephemeral node" = "yes"; };

            health."enabled alarms" = lib.concatStringsSep " " (
              (map (value: "!${value}") [
                # https://github.com/netdata/netdata/blob/master/src/health/health.d/ping.conf
                "ping_host_latency"
                "ping_host_reachable"
                "ping_packet_loss"

                # https://github.com/netdata/netdata/blob/master/src/health/health.d/postgres.conf
                "postgres_db_transactions_rollback_ratio"

                # https://github.com/netdata/netdata/blob/master/src/health/health.d/web_log.conf
                "web_log_1m_bad_requests"
                "web_log_1m_internal_errors"
                "web_log_1m_redirects"
                "web_log_1m_successful"
                "web_log_1m_unmatched"
              ])
              ++ [ "*" ]
            );

            "plugin:cgroups" = lib.mkIf cfg.parent.enable {
              "search for cgroups in subpaths matching" = lib.concatStringsSep " " [
                # nspawn containers have their own child agent; the host can't
                # resolve names of their nested containers. First match wins.
                "!/machine.slice/container@*.service/payload"
                defaultCgroupSearchPaths
              ];
            };
          };

        configDir = {
          "stream.conf" = cfg.streamConf.file;

          "exporting.conf" = (pkgs.formats.ini { }).generate "exporting.conf" {
            # Workaround for https://github.com/netdata/netdata/issues/21368
            "prometheus:exporter"."netdata label prefix" = "netdata_";
          };

          "go.d/bind.conf" = lib.mkIf config.services.bind.enable (
            pkgs.writers.writeYAML "bind.conf" {
              jobs = [
                {
                  name = "local";
                  url = "http://127.0.0.1:8653/xml/v3";
                }
              ];
            }
          );

          "go.d/chrony.conf" = lib.mkIf config.services.chrony.enable (
            pkgs.writers.writeYAML "chrony.conf" {
              jobs = [ { name = "local"; } ];
            }
          );

          "go.d/dnsmasq_dhcp.conf" = lib.mkIf config.services.dnsmasq.enable (
            pkgs.writers.writeYAML "dnsmasq_dhcp.conf" {
              jobs = [
                {
                  name = "local";
                  leases_path = "/var/lib/dnsmasq/dnsmasq.leases";
                  conf_path = config.services.dnsmasq.finalConfigFile;
                }
              ];
            }
          );

          "go.d/dnsmasq.conf" = lib.mkIf config.services.dnsmasq.enable (
            pkgs.writers.writeYAML "dnsmasq.conf" {
              jobs = [
                {
                  name = "local";
                  address = "127.0.0.1:${toString config.services.dnsmasq.settings.port}";
                }
              ];
            }
          );

          "go.d/fail2ban.conf" = lib.mkIf config.services.fail2ban.enable (
            pkgs.writers.writeYAML "fail2ban.conf" { jobs = [ { name = "local"; } ]; }
          );

          "go.d/nginx.conf" = lib.mkIf config.services.nginx.enable (
            pkgs.writers.writeYAML "nginx.conf" {
              jobs = [
                {
                  name = "nginx";
                  url = "http://127.0.0.1/nginx_status";
                }
              ];
            }
          );

          "go.d/nvidia_smi.conf" = lib.mkIf (lib.elem "nvidia" config.services.xserver.videoDrivers) (
            pkgs.writers.writeYAML "nvidia_smi.conf" {
              jobs = [
                {
                  name = "local";
                  binary_path = "${config.hardware.nvidia.package.bin}/bin/nvidia-smi";
                }
              ];
            }
          );

          "go.d/nvme.conf" = pkgs.writers.writeYAML "nvme.conf" { jobs = [ { name = "local"; } ]; };

          "go.d/postgres.conf" = lib.mkIf config.services.postgresql.enable (
            pkgs.writers.writeYAML "postgres.conf" {
              jobs = [
                {
                  name = "local";
                  dsn = "host=/run/postgresql user=netdata dbname=postgres";
                }
              ];
            }
          );

          "go.d/redis.conf" = lib.mkIf redisEnabled (
            pkgs.writers.writeYAML "redis.conf" {
              jobs = lib.mapAttrsToList (key: value: {
                name = key;
                address = "unix://@${value.unixSocket}";
              }) config.services.redis.servers;
            }
          );

          "go.d/smartctl.conf" = pkgs.writers.writeYAML "smartctl.conf" { jobs = [ { name = "local"; } ]; };

          "go.d/prometheus.conf" = pkgs.writers.writeYAML "prometheus.conf" {
            jobs = map (job: lib.filterAttrs (_: value: value != null) job // { autodetection_retry = 30; }) (
              lib.optionals autheliaEnabled (
                lib.mapAttrsToList (name: instance: {
                  name = "Authelia" + lib.optionalString (name != "main") " (${name})";
                  url = "http://127.0.0.1:${lib.last (lib.splitString ":" instance.settings.telemetry.metrics.address)}/metrics";
                }) config.services.authelia.instances
              )
              ++ lib.optional config.services.prometheus.exporters.exportarr-bazarr.enable {
                name = "Bazarr";
                url = "http://127.0.0.1:${toString config.services.prometheus.exporters.exportarr-bazarr.port}/metrics";
              }
              ++ lib.optional config.services.borgmatic.enable {
                name = "Borgmatic";
                url = "http://127.0.0.1:${toString config.services.prometheus.exporters.borgmatic.port}/metrics";
              }
              ++ lib.optional config.services.cloudflared.enable {
                name = "Cloudflared";
                url = "http://127.0.0.1:20241/metrics";
              }
              ++ lib.optional config.services.corerad.enable {
                name = "CoreRAD";
                url = "http://${config.services.corerad.settings.debug.address}/metrics";
              }
              ++ lib.optional config.services.prometheus.exporters.deluge.enable {
                name = "Deluge";
                url = "http://127.0.0.1:${toString config.services.prometheus.exporters.deluge.port}/metrics";
              }
              ++
                lib.mapAttrsToList
                  (name: instance: {
                    name = "FlareSolverr (${name})";
                    url = "http://127.0.0.1:${toString instance.prometheusExporter.port}/metrics";
                  })
                  (
                    lib.filterAttrs (
                      _: instance: instance.prometheusExporter.enable
                    ) config.services.flaresolverr.instances
                  )
              ++ lib.optional config.services.prometheus.exporters.frr.enable {
                name = "FRRouting";
                url = "http://127.0.0.1:${toString config.services.prometheus.exporters.frr.port}/metrics";
              }
              ++ lib.optional config.services.alloy.enable {
                name = "Grafana Alloy";
                url = "http://127.0.0.1:12345/metrics";
              }
              ++ lib.optional config.services.grafana.enable {
                name = "Grafana";
                url = "http://127.0.0.1:${toString config.services.grafana.settings.server.http_port}/metrics";
              }
              ++ lib.optional config.services.harmonia.cache.enable {
                name = "Harmonia";
                url = "http://127.0.0.1:${lib.last (lib.splitString ":" config.services.harmonia.cache.settings.bind)}/metrics";
              }
              ++ lib.optional config.services.headscale.enable {
                name = "Headscale";
                url = "http://${config.services.headscale.settings.metrics_listen_addr}/metrics";
              }
              ++ lib.optional config.services.home-assistant.enable {
                name = "Home Assistant";
                url = "http://127.0.0.1:${toString config.services.home-assistant.config.http.server_port}/api/prometheus";
              }
              ++ lib.optionals config.services.immich.enable [
                {
                  name = "Immich server";
                  url = "http://127.0.0.1:${toString config.immich.environment.IMMICH_API_METRICS_PORT}/metrics";
                }
                {
                  name = "Immich microservice";
                  url = "http://127.0.0.1:${toString config.immich.environment.IMMICH_MICROSERVICES_METRICS_PORT}/metrics";
                }
              ]
              ++ lib.optional config.services.declarative-jellyfin.system.enableMetrics {
                name = "Jellyfin";
                url = "http://127.0.0.1:${toString config.services.declarative-jellyfin.network.internalHttpPort}/metrics";
              }
              ++ lib.optional config.services.prometheus.exporters.kea.enable {
                name = "Kea";
                url = "http://127.0.0.1:${toString config.services.prometheus.exporters.kea.port}/metrics";
              }
              ++ lib.optional config.services.loki.enable {
                name = "Loki";
                url = "http://127.0.0.1:${toString config.services.loki.configuration.server.http_listen_port}/metrics";
              }
              ++ lib.optional config.services.prometheus.exporters.ollama.enable {
                name = "Ollama";
                url = "http://127.0.0.1:${toString config.services.prometheus.exporters.ollama.port}/metrics";
              }
              ++ lib.optional config.services.open-webui.enable {
                name = "Open WebUI";
                url = "http://${config.services.opentelemetry-collector.settings.exporters.prometheus.endpoint}/metrics";
              }
              ++ lib.optional config.services.prometheus.exporters.pihole.enable {
                name = "Pi-hole";
                url = "http://127.0.0.1:${toString config.services.prometheus.exporters.pihole.port}/metrics";
              }
              ++ lib.optional config.services.prometheus.enable {
                name = "Prometheus";
                url = "http://127.0.0.1:${toString config.services.prometheus.port}/metrics";
              }
              ++ lib.optional config.services.prometheus.exporters.exportarr-prowlarr.enable {
                name = "Prowlarr";
                url = "http://127.0.0.1:${toString config.services.prometheus.exporters.exportarr-prowlarr.port}/metrics";
              }
              ++ lib.optional config.services.prometheus.exporters.exportarr-radarr.enable {
                name = "Radarr";
                url = "http://127.0.0.1:${toString config.services.prometheus.exporters.exportarr-radarr.port}/metrics";
              }
              ++ lib.optional config.services.prometheus.exporters.exportarr-sonarr.enable {
                name = "Sonarr";
                url = "http://127.0.0.1:${toString config.services.prometheus.exporters.exportarr-sonarr.port}/metrics";
              }
              ++
                lib.optional (config.services.strata.enable && config.services.strata.prometheusExporter.enable)
                  {
                    name = "Strata";
                    url = "http://127.0.0.1:${toString config.services.strata.port}/metrics?format=prometheus";
                    bearer_token_file = config.services.strata.prometheusExporter.apiKeyFile;
                    # The built-in vllm profile renames charts and drops metrics
                    profiles.mode = "none";
                  }
              ++ lib.optional config.services.syncthing.enable {
                name = "Syncthing";
                url = "http://${config.services.syncthing.guiAddress}/metrics";
              }
              ++ lib.optional config.services.tailscale.enable {
                name = "Tailscale Client";
                url = "http://100.100.100.100/metrics";
              }
              ++ lib.optional config.services.tailscale.derper.enable {
                name = "Tailscale Embedded DERP";
                url = "http://127.0.0.1:${toString config.services.tailscale.derper.port}/debug/varz";
              }
              ++ lib.optional config.services.tempo.enable {
                name = "Tempo";
                url = "http://127.0.0.1:${toString config.services.tempo.settings.server.http_listen_port}/metrics";
              }
              ++ lib.optional config.services.unpoller.enable {
                name = "Unpoller";
                url = "http://${config.services.unpoller.prometheus.http_listen}/metrics";
              }
              ++ lib.optional config.services.uptime-kuma.enable {
                name = "Uptime Kuma";
                url = "http://127.0.0.1:${toString config.services.uptime-kuma.settings.PORT}/metrics";
              }
              ++ map (
                job: removeAttrs job [ "bearerTokenFile" ] // { bearer_token_file = job.bearerTokenFile; }
              ) cfg.extraPrometheusJobs
            );
          };

          "go.d/x509check.conf" = lib.mkIf hasCerts (
            pkgs.writers.writeYAML "x509check.conf" {
              jobs = map (hostname: {
                name = lib.replaceStrings [ "." ] [ "_" ] hostname;
                source = "file:///var/lib/acme/${hostname}/cert.pem";
              }) (lib.attrNames config.security.acme.certs);
            }
          );

          "go.d/zfspool.conf" = lib.mkIf config.boot.zfs.enabled (
            pkgs.writers.writeYAML "zfspool.conf" {
              jobs = [
                {
                  name = "local";
                  binary_path = "${config.boot.zfs.package}/bin/zpool";
                }
              ];
            }
          );

          "health_alarm_notify.conf" = lib.mkIf isFleetParent cfg.healthAlarmNotify.file;
        }
        // cfg.extraGoCollectors;
      };
    };

    systemd.services = {
      netdata.requires = lib.optional (!cfg.ephemeral) config.systemd.services.netdata-set-node-uuid.name;

      netdata-set-node-uuid = {
        enable = config.services.netdata.enable && !cfg.ephemeral;

        before = [ config.systemd.services.netdata.name ];
        wantedBy = [ "multi-user.target" ];

        serviceConfig.Type = "oneshot";

        script = ''
          mkdir -p /var/lib/netdata/registry

          hash=$(echo -n "${config.networking.hostName}" | sha1sum | ${pkgs.gawk}/bin/awk '{print $1}')
          printf "%s-%s-%s-%s-%s" \
            "''${hash:0:8}" \
            "''${hash:8:4}" \
            "''${hash:12:4}" \
            "''${hash:16:4}" \
            "''${hash:20:12}" > /var/lib/netdata/registry/netdata.public.unique.id

          chown -R ${config.services.netdata.user}:${config.services.netdata.group} /var/lib/netdata/registry
        '';
      };

      postgresql.postStart = lib.mkIf config.services.postgresql.enable ''
        ${config.services.postgresql.package}/bin/psql -tAc "SELECT 1 FROM pg_roles WHERE rolname = 'netdata'" | grep -q 1 || ${config.services.postgresql.package}/bin/psql -tAc "CREATE USER netdata"
        ${config.services.postgresql.package}/bin/psql -tAc "GRANT pg_monitor TO netdata"
      '';
    };

    users.users.${config.services.netdata.user}.extraGroups =
      # Redis collector
      lib.optionals redisEnabled (
        lib.pipe config.services.redis.servers [
          lib.attrValues
          (map (server: server.group))
        ]
      )

      # Web server collector
      ++ lib.optional config.services.nginx.enable config.services.nginx.group

      # X.509 certificate collector
      ++ lib.optionals hasCerts (
        lib.pipe config.security.acme.certs [
          lib.attrValues
          (map (acme: acme.group))
          lib.unique
        ]
      );

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts =
      lib.mkIf isFleetParent
        [ cfg.streamPort ];
  };
}
