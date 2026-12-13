_: {
  # https://bookorbit.app/oidc
  services.authelia.instances.main.settings.identity_providers.oidc = {
    authorization_policies.bookorbit = { };

    clients = [
      {
        client_id = "bookorbit";
        client_name = "BookOrbit";
        redirect_uris = [
          "bookorbit://oauth2-callback"

          "https://bookorbit.00a.ch/oauth2-callback"
        ];

        public = true;
        token_endpoint_auth_method = "none";

        require_pkce = true;
        pkce_challenge_method = "S256";

        access_token_signed_response_alg = "none";
        userinfo_signed_response_alg = "none";

        scopes = [
          "openid"
          "profile"
          "groups"
          "email"
        ];

        authorization_policy = "bookorbit";
      }
    ];
  };
}
