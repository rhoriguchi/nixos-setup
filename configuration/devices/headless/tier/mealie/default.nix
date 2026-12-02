{
  config,
  lib,
  pkgs,
  ...
}:
let
  llmModel = "gemma4:12b";

  aiProviders = lib.optionals config.services.ollama.syncModels [
    {
      name = "Ollama - ${llmModel}";
      baseUrl = "http://127.0.0.1:${toString config.services.prometheus.exporters.ollama.port}/v1";
      apiKey = "ollama";
      model = llmModel;
      image = true;
    }
  ];

  pythonScript =
    pkgs.writers.writePython3 "mealie-setup"
      {
        libraries = [ pkgs.python3Packages.requests ];
        flakeIgnore = [ "E501" ];
      }
      (
        lib.readFile (
          pkgs.replaceVars ./script.py {
            baseUrl = "http://127.0.0.1:${toString config.services.mealie.port}";

            defaultUsername = "admin";
            defaultPassword = "MyPassword";

            setupUserName = "Setup User";
            setupUserEmail = config.security.acme.defaults.email;

            aiProviders = lib.toJSON aiProviders;
          }
        )
      );
in
{
  assertions = [
    {
      assertion = lib.elem llmModel config.services.ollama.loadModels;
      message = "mealie AI model ${llmModel} is not in services.ollama.loadModels";
    }
  ];

  sops = {
    secrets = {
      "services/authelia/oidc/clientSecrets/mealie/secret" = { };

      "services/mealie/users/admin".restartUnits = [
        config.systemd.services.mealie-setup.name
      ];
    };

    templates."services.mealie.environmentFile" = {
      content = ''
        OIDC_CLIENT_SECRET=${config.sops.placeholder."services/authelia/oidc/clientSecrets/mealie/secret"}
      '';

      restartUnits = [ config.systemd.services.mealie.name ];
    };
  };

  services = {
    mealie = {
      enable = true;

      credentialsFile = config.sops.templates."services.mealie.environmentFile".path;

      database.createLocally = true;

      settings = {
        BASE_URL = "https://mealie.00a.ch";

        # https://docs.mealie.io/documentation/getting-started/authentication/oidc-v2
        OIDC_AUTH_ENABLED = "true";
        OIDC_SIGNUP_ENABLED = "true";
        OIDC_CONFIGURATION_URL = "https://authelia.00a.ch/.well-known/openid-configuration";
        OIDC_CLIENT_ID = "mealie";
        OIDC_AUTO_REDIRECT = "false";
        OIDC_ADMIN_GROUP = "admin";
        OIDC_USER_GROUP = "mealie";
      };
    };

    infomaniak = {
      enable = true;

      hostnames = [ "mealie.00a.ch" ];
    };

    nginx = {
      enable = true;

      virtualHosts."mealie.00a.ch" = {
        enableACME = true;
        forceSSL = true;

        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString config.services.mealie.port}";

          proxyWebsockets = true;

          extraConfig = ''
            proxy_buffering off;
          '';
        };
      };
    };
  };

  systemd.services.mealie-setup = {
    wants = [ config.systemd.services.mealie.name ];
    after = [ config.systemd.services.mealie.name ];
    wantedBy = [ "multi-user.target" ];

    script = "${pythonScript}";

    serviceConfig = {
      DynamicUser = true;
      Type = "oneshot";
      RemainAfterExit = true;

      LoadCredential = [
        "mealieAdminPassword:${config.sops.secrets."services/mealie/users/admin".path}"
      ];
    };
  };
}
