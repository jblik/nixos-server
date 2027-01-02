{
  description = "NixOS home server (storage array, media stack, local AI)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/32495c760d5d963a175b0048d9447612acc3574f"; # renovate-ref=nixos-26.11

    # BEGIN PINNED INPUTS
    nixpkgs-sendspin.url = "github:NixOS/nixpkgs/11059ad89cac3bcc4be50a035eeceb52e0545eec"; # renovate-ref=nixos-unstable
    # END PINNED INPUTS

    server-dashboard = {
      url = "git+ssh://forgejo@git.steenblik.ch:2222/jblik/server-dashboard.git?ref=master&rev=3e999d4a6e0c79129956f0c821b9c284c67ca220";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    habit-tracker-api = {
      url = "git+ssh://forgejo@git.steenblik.ch:2222/jblik/habit-tracker-api.git?ref=master&rev=bc1863ebf26aa43c6bb68e2f3c4612ee5dc3e241";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager/812004413c825e2b095c859c386e9c05f69d2294"; # renovate-ref=release-26.11
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-darwin-config = {
      url = "git+ssh://forgejo@git.steenblik.ch:2222/jblik/nix-darwin.git?ref=master&rev=078ef9f90607427217c772d56e2fcf34f89aabad";
      flake = false;
    };
    sops-nix = {
      url = "github:Mic92/sops-nix/031cadb3ecf121a36c6808fd920bc7475e4215e7"; # renovate-ref=master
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

      pinsOverlay = import ./pins.nix { inherit applicationPkgs; };
      overlay = import ./packages.nix { inherit applicationPkgs; };

      mkHost =
        hostPath:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = { inherit inputs; };
          modules = [
            {
              nixpkgs.hostPlatform = system;
              nixpkgs.overlays = [
                pinsOverlay
                overlay
              ];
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
          tracked = [
            "bazarr"
            "cloudflare-dyndns"
            "flaresolverr"
            "forgejo-lts"
            "forgejo-runner"
            "grafana"
            "home-assistant"
            "immich"
            "lego"
            "microbin"
            "music-assistant"
            "nginxStable"
            "ollama-cuda"
            "open-webui"
            "papermc"
            "paperless-ngx"
            "plex"
            "postgresql_17"
            "prometheus"
            "prometheus-alertmanager"
            "prometheus-node-exporter"
            "prowlarr"
            "python-matter-server"
            "qbittorrent-nox"
            "radarr"
            "redis"
            "sabnzbd"
            "sendspin-bt-bridge"
            "sonarr"
            "tailscale"
            "tdarr"
          ];
        in
        (nixpkgs.lib.genAttrs tracked (name: metaFor pkgs.${name}))
        // {
          coolercontrold = metaFor pkgs.coolercontrol.coolercontrold;
        };
    };
}
