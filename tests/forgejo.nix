{ pkgs }:
pkgs.runCommand "forgejo-authentik-check" { nativeBuildInputs = [ pkgs.python3 ]; } ''
  python3 ${./forgejo.py} ${pkgs.forgejo-lts}/bin/forgejo \
    ${../modules/services/authentik/forgejo.py}
  touch "$out"
''
