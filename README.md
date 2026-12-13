# nixos-server

NixOS configuration for the home server (Ryzen 2700X, RTX 3060, 48 GB).

## Layout

```
flake.nix                  nixosConfigurations.nixos-server, checks, packageInfo
packages.nix               package overrides, custom packages, temporary nixpkgs pins
vulnix-whitelist.toml      CVE whitelist with expiry dates
hosts/nixos-server/        hardware config + site options
modules/                   system, hardware, storage, services, gitops
packages/                  custom Nix derivations (HA components, cards, sendspin)
.forgejo/                  CI workflows, AI PR reviewer, pin/unpin helper
```

## Deploy & Rollback

Merges to `master` are deployed automatically every 5 minutes by `nixos-upgrade.service` (no automatic reboot).

Manual deploy from macOS:

```sh
nix run nixpkgs#nixos-rebuild -- switch --flake .#nixos-server \
  --target-host nixos-server --build-host nixos-server \
  --use-substitutes --sudo --ask-sudo-password
```

To roll back manually, stop auto-upgrade first so it doesn't redeploy `master`:

```sh
sudo systemctl stop nixos-upgrade.timer
sudo nixos-rebuild switch --rollback
```

## Secrets

Encrypted with `sops-nix` in `secrets/secrets.yaml` (recipients in `.sops.yaml`):

```sh
nix shell nixpkgs#sops -c sops secrets/secrets.yaml
```

## Dependencies & CI

- **Renovate** runs hourly on the server and opens PRs for `flake.nix` inputs, `packages/*.nix` sources, container images, Grafana dashboards, and Forgejo workflow actions.
- **Forgejo CI** (`.forgejo/workflows/renovate-review.yaml`) gates every Renovate PR with:
  1. `checks.x86_64-linux.cli-flags` — verifies raw service CLI flags (`lego`, `node_exporter`, `tailscale`) against the built binaries.
  2. Full `nixos-server` system build.
  3. System closure diff (`nix store diff-closures`) against `master`.
  4. `vulnix` CVE diff against `master` (using `vulnix-whitelist.toml`).
  5. AI review (`.forgejo/scripts/review_pr.py`) — auto-approves `low`/`medium` risk PRs and flags `high`-risk or breaking changes for manual review.

### Pinning & Unpinning Packages

All packages follow the single `nixpkgs` input by default. If a single package breaks a `nixpkgs` update PR:

1. **Pin it on the `nixpkgs` PR:** comment `/pin <attr>` (e.g. `/pin immich`) on the PR.
   - CI pins `nixpkgs-<attr>` to `master`'s old `nixpkgs` revision on that PR branch and re-runs checks.
   - The `nixpkgs` PR can now merge and update everything else immediately.
   - Renovate automatically opens a separate PR for `nixpkgs-<attr>`.
2. **Unpin it once fixed:** comment `/unpin <attr>` on the `nixpkgs-<attr>` PR.
   - CI removes the temporary pin and re-runs checks against `master`'s `nixpkgs`. Merging completes the cleanup.

To pin/unpin locally instead:

```sh
python3 .forgejo/scripts/pin_package.py pin <attr>
python3 .forgejo/scripts/pin_package.py unpin <attr>
```

### Vulnerability Scanning (`vulnix`)

- **PRs:** Forgejo CI diffs `vulnix` findings between `master` and the PR and includes newly introduced/resolved CVEs in the review.
- **Continuous:** `vulnix-scan.timer` runs daily at `04:00` on the server and maintains a single Forgejo issue (`Security: Active vulnix CVEs`), closing it automatically when 0 unwhitelisted CVEs remain.
- **Managing the whitelist:** comment `/whitelist <pkg> [CVE-...] [until=YYYY-MM-DD] -- <reason>` or `/unwhitelist <pkg> [CVE-...]` on the Forgejo issue (instructions and active entries are shown in the issue body).

## Useful Commands

```sh
# Check services & timers on the server
systemctl list-timers renovate nixos-upgrade vulnix-scan
journalctl -u renovate -u nixos-upgrade -u vulnix-scan -n 100
sudo systemctl start renovate.service
sudo systemctl start vulnix-scan.service

# Local checks
nix eval .#checks.x86_64-linux.cli-flags.drvPath
nix fmt -- --ci

# Local dashboard testing
nix build .#nixosConfigurations.nixos-server.config.system.build.toplevel \
  --override-input server-dashboard path:/Users/jblik/projects/server-dashboard

# AI API key (endpoint: https://ai.steenblik.ch/v1)
sops -d --extract '["ai-api-key"]' secrets/secrets.yaml
```
