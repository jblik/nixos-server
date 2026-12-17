# Temporary per-package nixpkgs pins managed by `/pin` and `/unpin` (.forgejo/scripts/pin_package.py).
# Kept separate from packages.nix and applied as an earlier overlay so pinned packages that also have
# custom overrides in packages.nix (e.g. paperless-ngx, home-assistant) do not cause duplicate attributes.
{ applicationPkgs }:
_final: _prev: {
  # BEGIN PINNED PACKAGES
  # END PINNED PACKAGES
}
