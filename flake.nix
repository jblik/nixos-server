{
  description = "NixOS home server (storage array, media stack, local AI)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05

    nixpkgs-alertmanager.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-cloudflare-dyndns.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-coolercontrol.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-flaresolverr.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-forgejo.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-forgejo-runner.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-grafana.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-matter-server.url = "github:NixOS/nixpkgs/b349185bb79c7cf7ad8ea8c097931730bf473c71"; # renovate-ref=nixos-26.05
    nixpkgs-microbin.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-nginx.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-node-exporter.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-open-webui.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-postgresql.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-prometheus.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-prowlarr.url = "github:NixOS/nixpkgs/b349185bb79c7cf7ad8ea8c097931730bf473c71"; # renovate-ref=nixos-26.05
    nixpkgs-qbittorrent.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-radarr.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-redis.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-sabnzbd.url = "github:NixOS/nixpkgs/b349185bb79c7cf7ad8ea8c097931730bf473c71"; # renovate-ref=nixos-26.05
    nixpkgs-sonarr.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-speedtest.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-tailscale.url = "github:NixOS/nixpkgs/2ced669bc364aaadc953d5891c0d3edb6f521a00"; # renovate-ref=nixos-26.05
    nixpkgs-tdarr.url = "github:NixOS/nixpkgs/113c61690ba6e41a3ad5d24e97c0e34f87667543"; # renovate-ref=nixos-26.11

    unstable-bazarr.url = "github:NixOS/nixpkgs/b6c8664de9b6cc07fe5666a29f91884ba81197c4"; # renovate-ref=nixpkgs-unstable # wait
    unstable-home-assistant.url = "github:NixOS/nixpkgs/e62746b0b472753ef019baceab6f1e2e52014980"; # renovate-ref=nixpkgs-unstable
    unstable-immich.url = "github:NixOS/nixpkgs/b6c8664de9b6cc07fe5666a29f91884ba81197c4"; # renovate-ref=nixpkgs-unstable # wait
    unstable-music-assistant.url = "github:NixOS/nixpkgs/f20cd90e28fe0403873f473b29e42662cd86e8c4"; # renovate-ref=nixpkgs-unstable # wait
    unstable-ollama.url = "github:NixOS/nixpkgs/e62746b0b472753ef019baceab6f1e2e52014980"; # renovate-ref=nixpkgs-unstable
    unstable-paperless.url = "github:NixOS/nixpkgs/8edc0c72e3a38faf5434e40d1f19431125fe4b30"; # renovate-ref=nixpkgs-unstable # wait
    unstable-plex.url = "github:NixOS/nixpkgs/b6c8664de9b6cc07fe5666a29f91884ba81197c4"; # renovate-ref=nixpkgs-unstable # wait
    unstable-sendspin.url = "github:NixOS/nixpkgs/f20cd90e28fe0403873f473b29e42662cd86e8c4"; # renovate-ref=nixpkgs-unstable # wait

    server-dashboard = {
      url = "git+ssh://forgejo@git.steenblik.ch:2222/jblik/server-dashboard.git?ref=master&rev=54d5ce7eff596de78d7a15fa485c906bb6974c6d";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    habit-tracker-api = {
      url = "git+ssh://forgejo@git.steenblik.ch:2222/jblik/habit-tracker-api.git?ref=master&rev=b9525862f048f7a2704d4e646ea72a0c1fffed89";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "github:Mic92/sops-nix/fe7b4228405aeac2ce7192c2049a6e2bc8637082"; # renovate-ref=master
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
            ./modules
            hostPath
          ];
        };
    in
    {
      formatter = nixpkgs.lib.genAttrs formatterSystems (s: nixpkgs.legacyPackages.${s}.nixfmt-tree);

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
    };
}
