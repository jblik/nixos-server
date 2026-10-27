{ config, pkgs }:
let
  inherit (pkgs) lib;
  components = config.services.authentik.authentikComponents;
  applications = import ../modules/services/authentik/applications.nix { inherit config lib; };
in
pkgs.runCommand "authentik-blueprint-check"
  (
    {
      nativeBuildInputs = [ pkgs.postgresql_17 ];
      AUTHENTIK_SECRET_KEY = "test-only-secret-key";
      AUTHENTIK_BOOTSTRAP_PASSWORD = "test-only-bootstrap-password";
      AUTHENTIK_INITIAL_USER_PASSWORD = "test-only-user-password";
      AUTHENTIK_POSTGRESQL__NAME = "authentik";
      AUTHENTIK_POSTGRESQL__PORT = "55432";
      AUTHENTIK_BLUEPRINTS_DIR = config.services.authentik.settings.blueprints_dir;
      AUTHENTIK_DISABLE_STARTUP_ANALYTICS = "true";
      AUTHENTIK_LOG_LEVEL = "warning";
      AUTHENTIK_ERROR_REPORTING__ENABLED = "false";
    }
    // lib.mapAttrs' (
      name: _:
      lib.nameValuePair "AUTHENTIK_CLIENT_${lib.toUpper (lib.replaceStrings [ "-" ] [ "_" ] name)}" "test-only-client-${name}"
    ) applications.oidc
  )
  ''
    export AUTHENTIK_POSTGRESQL__HOST="$TMPDIR"
    export AUTHENTIK_POSTGRESQL__USER="$(id -un)"
    export HOME="$TMPDIR"
    initdb -D "$TMPDIR/database" --no-locale --encoding=UTF8 >/dev/null
    pg_ctl -D "$TMPDIR/database" -l "$TMPDIR/postgres.log" \
      -o "-k $TMPDIR -p 55432 -c listen_addresses=" start
    trap 'pg_ctl -D "$TMPDIR/database" -m immediate stop' EXIT
    createdb -h "$TMPDIR" -p 55432 authentik
    ln -s ${components.staticWorkdirDeps}/authentik authentik
    ${components.migrate}/bin/migrate.py > migrate.log 2>&1 || { cat migrate.log; exit 1; }
    ${components.manage}/bin/manage.py shell < ${./authentik.py}
    touch "$out"
  ''
