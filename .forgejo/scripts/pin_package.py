#!/usr/bin/env python3
from __future__ import annotations

import argparse
from pathlib import Path
import re
import subprocess
import sys

REPO_ROOT = Path(__file__).resolve().parents[2]
FLAKE_NIX = REPO_ROOT / "flake.nix"
PACKAGES_NIX = REPO_ROOT / "packages.nix"

ATTR_RE = re.compile(r"^[A-Za-z0-9_-]+$")
NIXPKGS_LINE_RE = re.compile(
    r'nixpkgs\.url\s*=\s*"github:NixOS/nixpkgs/([0-9a-f]{40})";\s*#\s*renovate-ref=([\w.-]+)'
)

INPUTS_BEGIN = "    # BEGIN PINNED INPUTS"
INPUTS_END = "    # END PINNED INPUTS"
PKGS_BEGIN = "  # BEGIN PINNED PACKAGES"
PKGS_END = "  # END PINNED PACKAGES"


def extract_nixpkgs_pin(base_ref: str | None) -> tuple[str, str]:
    text: str | None = None
    if base_ref:
        proc = subprocess.run(
            ["git", "show", f"{base_ref}:flake.nix"],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode == 0:
            text = proc.stdout
    if text is None:
        text = FLAKE_NIX.read_text()
    match = NIXPKGS_LINE_RE.search(text)
    if not match:
        raise RuntimeError("Could not find nixpkgs.url pin in flake.nix")
    return match.group(1), match.group(2)


def update_block(path: Path, begin_marker: str, end_marker: str, mutate) -> bool:
    content = path.read_text()
    lines = content.splitlines()
    try:
        start = lines.index(begin_marker)
        end = lines.index(end_marker)
    except ValueError as exc:
        raise RuntimeError(f"Missing markers {begin_marker!r} / {end_marker!r} in {path.name}") from exc
    if end <= start:
        raise RuntimeError(f"Invalid marker order in {path.name}")

    body = lines[start + 1 : end]
    new_body = mutate(body)
    if new_body == body:
        return False
    updated = lines[: start + 1] + new_body + lines[end:]
    path.write_text("\n".join(updated) + "\n")
    return True


def pin_package(attr: str, rev: str | None, ref: str | None, base_ref: str | None, lock: bool) -> None:
    if not ATTR_RE.fullmatch(attr):
        raise SystemExit(f"Invalid package attribute name: {attr}")
    default_rev, default_ref = extract_nixpkgs_pin(base_ref)
    target_rev = rev or default_rev
    target_ref = ref or default_ref

    input_prefix = f"    nixpkgs-{attr}.url = "
    input_line = f'    nixpkgs-{attr}.url = "github:NixOS/nixpkgs/{target_rev}"; # renovate-ref={target_ref}'
    pkg_prefix = f"  {attr} = "
    pkg_line = f"  {attr} = applicationPkgs.{attr}.{attr};"

    def add_line(prefix: str, new_line: str):
        def _mutate(body: list[str]) -> list[str]:
            filtered = [line for line in body if not line.startswith(prefix)]
            filtered.append(new_line)
            return sorted(filtered)
        return _mutate

    changed_flake = update_block(FLAKE_NIX, INPUTS_BEGIN, INPUTS_END, add_line(input_prefix, input_line))
    changed_pkgs = update_block(PACKAGES_NIX, PKGS_BEGIN, PKGS_END, add_line(pkg_prefix, pkg_line))

    if lock and (changed_flake or changed_pkgs):
        subprocess.run(["nix", "flake", "lock"], cwd=REPO_ROOT, check=True)
    print(f"Pinned {attr} to nixpkgs {target_rev[:12]} ({target_ref}).")


def unpin_package(attr: str, lock: bool) -> None:
    if not ATTR_RE.fullmatch(attr):
        raise SystemExit(f"Invalid package attribute name: {attr}")
    input_prefix = f"    nixpkgs-{attr}.url = "
    pkg_prefix = f"  {attr} = "

    def remove_line(prefix: str):
        def _mutate(body: list[str]) -> list[str]:
            return [line for line in body if not line.startswith(prefix)]
        return _mutate

    changed_flake = update_block(FLAKE_NIX, INPUTS_BEGIN, INPUTS_END, remove_line(input_prefix))
    changed_pkgs = update_block(PACKAGES_NIX, PKGS_BEGIN, PKGS_END, remove_line(pkg_prefix))

    if not changed_flake and not changed_pkgs:
        print(f"{attr} is not currently pinned.")
        return
    if lock:
        subprocess.run(["nix", "flake", "lock"], cwd=REPO_ROOT, check=True)
    print(f"Unpinned {attr} (back on main nixpkgs).")


def main() -> None:
    parser = argparse.ArgumentParser(description="Temporarily pin or unpin a nixpkgs package.")
    sub = parser.add_subparsers(dest="command", required=True)

    p_pin = sub.add_parser("pin", help="Pin a package to the base nixpkgs revision.")
    p_pin.add_argument("attr", help="nixpkgs attribute name (e.g. immich)")
    p_pin.add_argument("--rev", help="Explicit 40-char nixpkgs commit SHA")
    p_pin.add_argument("--ref", help="Renovate ref branch (defaults to nixpkgs ref)")
    p_pin.add_argument("--base-ref", default="origin/master", help="Git ref to read base nixpkgs rev from")
    p_pin.add_argument("--no-lock", action="store_true", help="Skip running nix flake lock")

    p_unpin = sub.add_parser("unpin", help="Remove a temporary package pin.")
    p_unpin.add_argument("attr", help="nixpkgs attribute name (e.g. immich)")
    p_unpin.add_argument("--no-lock", action="store_true", help="Skip running nix flake lock")

    args = parser.parse_args()
    if args.command == "pin":
        pin_package(args.attr, args.rev, args.ref, args.base_ref, lock=not args.no_lock)
    else:
        unpin_package(args.attr, lock=not args.no_lock)


if __name__ == "__main__":
    main()
