{ lib, applications }:
let
  binding = slug: group: ''
    - model: authentik_policies.policybinding
      identifiers:
        target: !KeyOf application-${slug}
        order: 0
      attrs:
        group: !Find [authentik_core.group, [name, ${builtins.toJSON group}]]
  '';
  application = slug: name: domain: ''
    - model: authentik_core.application
      id: application-${slug}
      identifiers:
        slug: ${slug}
      attrs:
        name: ${builtins.toJSON name}
        provider: !KeyOf provider-${slug}
        meta_launch_url: https://${domain}/
        policy_engine_mode: any
  '';
  entries = ''
    - model: authentik_blueprints.metaapplyblueprint
      attrs:
        identifiers:
          name: authentik Bootstrap
    - model: authentik_blueprints.metaapplyblueprint
      attrs:
        identifiers:
          name: Default - Authentication flow
    - model: authentik_blueprints.metaapplyblueprint
      attrs:
        identifiers:
          name: Default - Provider authorization flow (implicit consent)
    - model: authentik_blueprints.metaapplyblueprint
      attrs:
        identifiers:
          name: Default - Provider invalidation flow
    - model: authentik_blueprints.metaapplyblueprint
      attrs:
        identifiers:
          name: System - OAuth2 Provider - Scopes
    - model: authentik_core.group
      identifiers:
        name: sso-users
      id: sso-users
      attrs:
        attributes:
          goauthentik.io/user/can-change-email: false
          goauthentik.io/user/can-change-username: false
    - model: authentik_core.user
      state: created
      identifiers:
        username: jblik
      attrs:
        name: Jacob Steenblik
        email: jacob@steenblik.ch
        password: !Env AUTHENTIK_INITIAL_USER_PASSWORD
    - model: authentik_core.user
      identifiers:
        username: jblik
      attrs:
        email: jacob@steenblik.ch
        groups:
          - !KeyOf sso-users
          - !Find [authentik_core.group, [name, authentik Admins]]
    - model: authentik_providers_oauth2.scopemapping
      id: email
      identifiers:
        name: NixOS - Verified email
      attrs:
        scope_name: email
        expression: |
          return {"email": request.user.email, "email_verified": True}
  ''
  + lib.concatStrings (
    lib.mapAttrsToList (
      slug: app:
      ''
        - model: authentik_providers_oauth2.oauth2provider
          id: provider-${slug}
          identifiers:
            name: ${builtins.toJSON app.name}
          attrs:
            client_id: ${slug}
            client_secret: !Env AUTHENTIK_CLIENT_${lib.toUpper (lib.replaceStrings [ "-" ] [ "_" ] slug)}
            client_type: confidential
            authorization_flow: !Find [authentik_flows.flow, [slug, default-provider-authorization-implicit-consent]]
            invalidation_flow: !Find [authentik_flows.flow, [slug, default-provider-invalidation-flow]]
            signing_key: !Find [authentik_crypto.certificatekeypair, [name, authentik Self-signed Certificate]]
            property_mappings:
              - !Find [authentik_providers_oauth2.scopemapping, [managed, goauthentik.io/providers/oauth2/scope-openid]]
              - !KeyOf email
              - !Find [authentik_providers_oauth2.scopemapping, [managed, goauthentik.io/providers/oauth2/scope-profile]]
            redirect_uris: ${
              builtins.toJSON (
                map (url: {
                  matching_mode = "strict";
                  inherit url;
                }) app.redirects
              )
            }
      ''
      + application slug app.name app.domain
      + binding slug (if slug == "grafana" then "authentik Admins" else "sso-users")
    ) applications.oidc
  )
  + lib.concatStrings (
    lib.mapAttrsToList (
      slug: app:
      ''
        - model: authentik_providers_proxy.proxyprovider
          id: provider-${slug}
          identifiers:
            name: ${slug}
          attrs:
            mode: forward_single
            external_host: https://${app.domain}
            authorization_flow: !Find [authentik_flows.flow, [slug, default-provider-authorization-implicit-consent]]
            invalidation_flow: !Find [authentik_flows.flow, [slug, default-provider-invalidation-flow]]
      ''
      + application slug slug app.domain
      + binding slug (if slug == "notes" || slug == "server" then "sso-users" else "authentik Admins")
    ) applications.proxy
  )
  + ''
    - model: authentik_outposts.outpost
      identifiers:
        managed: goauthentik.io/outposts/embedded
      attrs:
        config:
          authentik_host: https://auth.steenblik.ch/
        providers:
  ''
  + lib.concatMapStrings (slug: "      - !KeyOf provider-${slug}\n") (
    lib.attrNames applications.proxy
  );
in
''
  version: 1
  metadata:
    name: NixOS - Server applications
  entries:
''
+ lib.concatMapStrings (line: "  ${line}\n") (lib.splitString "\n" entries)
