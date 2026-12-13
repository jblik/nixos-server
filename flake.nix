{
  description = "NixOS home server (storage array, media stack, local AI)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/ff8c1669a92f2e940794464130164ea73ed8c9a6"; # renovate-ref=nixos-26.11

    nixpkgs-alertmanager.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-bazarr.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-cloudflare-dyndns.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-coolercontrol.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-flaresolverr.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-forgejo.url = "github:NixOS/nixpkgs/66c57d8321982360dbdfea29dc7815778ae28b97"; # renovate-ref=nixos-26.11
    nixpkgs-forgejo-runner.url = "github:NixOS/nixpkgs/c8885d2a398f53541d10ffc942829889bb43c941"; # renovate-ref=nixos-26.11
    nixpkgs-grafana.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-home-assistant.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-immich.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-matter-server.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-microbin.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-music-assistant.url = "github:NixOS/nixpkgs/c8885d2a398f53541d10ffc942829889bb43c941"; # renovate-ref=nixos-26.11
    nixpkgs-nginx.url = "github:NixOS/nixpkgs/66c57d8321982360dbdfea29dc7815778ae28b97"; # renovate-ref=nixos-26.11
    nixpkgs-node-exporter.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-ollama.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-open-webui.url = "github:NixOS/nixpkgs/66c57d8321982360dbdfea29dc7815778ae28b97"; # renovate-ref=nixos-26.11
    nixpkgs-paperless.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-plex.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-postgresql.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-prometheus.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-prowlarr.url = "github:NixOS/nixpkgs/c8885d2a398f53541d10ffc942829889bb43c941"; # renovate-ref=nixos-26.11
    nixpkgs-qbittorrent.url = "github:NixOS/nixpkgs/4d32be5ef474bfdd57d7074c70e61e1f029b62af"; # renovate-ref=nixos-26.11
    nixpkgs-radarr.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-redis.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-sabnzbd.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-sendspin.url = "github:NixOS/nixpkgs/f20cd90e28fe0403873f473b29e42662cd86e8c4"; # renovate-ref=nixos-26.11
    nixpkgs-sonarr.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-speedtest.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11
    nixpkgs-tailscale.url = "github:NixOS/nixpkgs/c8885d2a398f53541d10ffc942829889bb43c941"; # renovate-ref=nixos-26.11
    nixpkgs-tdarr.url = "github:NixOS/nixpkgs/dd3cfcafd3168dacca0c76edcb40f60247041ade"; # renovate-ref=nixos-26.11

    server-dashboard = {
      url = "git+ssh://forgejo@git.steenblik.ch:2222/jblik/server-dashboard.git?ref=master&rev=54d5ce7eff596de78d7a15fa485c906bb6974c6d";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    habit-tracker-api = {
      url = "git+ssh://forgejo@git.steenblik.ch:2222/jblik/habit-tracker-api.git?ref=master&rev=bc1863ebf26aa43c6bb68e2f3c4612ee5dc3e241";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager/3be7d9ff828ecc71ea5f1228ccaa235e59c510a0"; # renovate-ref=release-26.11
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-darwin-config = {
      url = "git+ssh://forgejo@git.steenblik.ch:2222/jblik/nix-darwin.git?ref=master&rev=e383d7a3b0b4717b04e6ea191e83ac4fd11106df";
      flake = false;
    };
    sops-nix = {
      url = "github:Mic92/sops-nix/c60841d57ffe90c58b845298e873b63cca15afdd"; # renovate-ref=master
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      ...
    }:
    let
      system = "x86_64-linux";

      formatterSystems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];

      applicationPkgs =
        nixpkgs.lib.mapAttrs'
          (
            name: input:
            nixpkgs.lib.nameValuePair
              (nixpkgs.lib.removePrefix "unstable-" (nixpkgs.lib.removePrefix "nixpkgs-" name))
              (
                import input {
                  inherit system;
                  config.allowUnfree = true;
                }
              )
          )
          (
            nixpkgs.lib.filterAttrs (
              name: _: nixpkgs.lib.hasPrefix "nixpkgs-" name || nixpkgs.lib.hasPrefix "unstable-" name
            ) inputs
          );

      overlay = import ./packages.nix { inherit applicationPkgs; };

      mkHost =
        hostPath:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = [
            {
              nixpkgs.hostPlatform = system;
              nixpkgs.overlays = [ overlay ];
              system.configurationRevision = self.rev or self.dirtyRev or null;
            }
            inputs.home-manager.nixosModules.home-manager
            ./modules
            hostPath
          ];
        };
    in
    {
      formatter = nixpkgs.lib.genAttrs formatterSystems (s: nixpkgs.legacyPackages.${s}.nixfmt-tree);

      checks.${system} =
        let
          cfg = self.nixosConfigurations."nixos-server".config;
          inherit (self.nixosConfigurations."nixos-server") pkgs;
          checkFlags =
            name: helpCmd: flags:
            let
              flagNames = builtins.filter (f: nixpkgs.lib.hasPrefix "-" f) (
                map (f: builtins.head (nixpkgs.lib.splitString "=" f)) flags
              );
              escapeRegex =
                builtins.replaceStrings
                  [
                    "."
                    "+"
                    "?"
                    "("
                    ")"
                    "["
                    "]"
                    "{"
                    "}"
                    "^"
                    "$"
                    "|"
                    "\\"
                  ]
                  [
                    "\\."
                    "\\+"
                    "\\?"
                    "\\("
                    "\\)"
                    "\\["
                    "\\]"
                    "\\{"
                    "\\}"
                    "\\^"
                    "\\$"
                    "\\|"
                    "\\\\"
                  ];
            in
            ''
              echo "Checking ${name} flags..."
              help_out=$(${helpCmd} 2>&1 || true)
              ${nixpkgs.lib.concatMapStringsSep "\n" (flag: ''
                if ! printf '%s\n' "$help_out" | grep -Eq -- ${nixpkgs.lib.escapeShellArg "(^|[[:space:],])${escapeRegex flag}([[:space:],=]|$)"}; then
                  echo "ERROR: ${name} does not recognize flag: ${flag}" >&2
                  exit 1
                fi
              '') flagNames}
            '';
        in
        {
          cli-flags = pkgs.runCommand "check-cli-flags" { } ''
            ${checkFlags "lego" "${pkgs.lego}/bin/lego run --help" cfg.security.acme.defaults.extraLegoFlags}
            ${checkFlags "node_exporter" "${pkgs.prometheus-node-exporter}/bin/node_exporter --help"
              cfg.services.prometheus.exporters.node.extraFlags
            }
            ${checkFlags "tailscale" "${cfg.services.tailscale.package}/bin/tailscale set --help"
              cfg.services.tailscale.extraSetFlags
            }
            touch $out
          '';
        };

      nixosConfigurations."nixos-server" = mkHost ./hosts/nixos-server;

      versions =
        let
          inherit (self.nixosConfigurations."nixos-server") pkgs;
          stable = import nixpkgs {
            inherit system;
            config.allowUnfree = true;
          };
        in
        nixpkgs.lib.mapAttrs (name: _: {
          here = pkgs.${name}.version;
          nixpkgs = stable.${name}.version or null;
        }) (nixpkgs.lib.filterAttrs (_: nixpkgs.lib.isDerivation) (overlay pkgs pkgs));

      packageInfo =
        let
          inherit (self.nixosConfigurations."nixos-server") pkgs;
          metaFor = p: {
            version = p.version or null;
            changelog = p.meta.changelog or null;
            homepage = p.meta.homepage or null;
            srcHomepage = p.src.meta.homepage or null;
          };
          derivations = nixpkgs.lib.filterAttrs (_: nixpkgs.lib.isDerivation) (overlay pkgs pkgs);
        in
        (nixpkgs.lib.mapAttrs (name: _: metaFor pkgs.${name}) derivations)
        // {
          coolercontrold = metaFor pkgs.coolercontrol.coolercontrold;
        };
    };
}
