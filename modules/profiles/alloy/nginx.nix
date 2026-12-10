{
  config,
  lib,
  pkgs,
  ...
}:
{
  config = lib.mkIf (config.services.alloy.enable && config.services.nginx.enable) {
    services.nginx.commonHttpConfig = ''
      map $http_cf_connecting_ip $geo_client_ip {
        default $http_cf_connecting_ip;
        "" $remote_addr;
      }

      map $geo_client_ip $geo_log {
        default 1;
        "~^(127\.|10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.)" 0;
        "~^(::1$|f[cd]|fe80:)" 0;
      }

      map $uri $geo_location {
        default /;
        "~^(?<geo_segment>/[^/]*)" $geo_segment;
      }

      log_format geoip escape=json '{"client_ip":"$geo_client_ip","vhost":"$server_name","status":"$status","method":"$request_method","uri":"$uri","location":"$geo_location"}';

      # Defining access_log here replaces the compiled-in default
      access_log /var/log/nginx/access.log;
      access_log /var/log/nginx/geoip.access.log geoip if=$geo_log;
    '';

    systemd.services.alloy.serviceConfig.SupplementaryGroups = [
      config.services.nginx.group
    ];

    environment.etc."alloy/loki.nginx.alloy".text = ''
      loki.relabel "nginx" {
        forward_to = [loki.relabel.default.receiver]

        rule {
          target_label = "job"
          replacement = "nginx"
        }
      }

      loki.process "nginx" {
        forward_to = [loki.relabel.nginx.receiver]

        stage.json {
          expressions = {
            client_ip = "client_ip",
            vhost = "vhost",
          }
        }

        stage.labels {
          values = {
            vhost = "",
          }
        }

        stage.geoip {
          source = "client_ip"
          db = "${pkgs.dbip-city-lite.mmdb}"
          db_type = "city"
        }

        stage.structured_metadata {
          values = {
            geoip_country_code = "",
            geoip_country_name = "",
            geoip_city_name = "",
            geoip_location_latitude = "",
            geoip_location_longitude = "",
          }
        }

        // Never persist client IPs in Loki
        stage.replace {
          expression = `"client_ip":"([^"]*)"`
          replace = ""
        }
      }

      // Re-globs periodically, so the file is picked up once nginx creates it
      local.file_match "nginx" {
        path_targets = [
          {
            __path__ = "/var/log/nginx/geoip.access.log",
          },
        ]
      }

      loki.source.file "nginx" {
        forward_to = [loki.process.nginx.receiver]

        targets = local.file_match.nginx.targets
      }
    '';
  };
}
