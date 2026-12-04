from __future__ import annotations

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import threading
import time
import urllib.parse

NIXPKGS_REPO_URL = "https://github.com/NixOS/nixpkgs.git"
NIXPKGS_SOURCE_URL = "https://github.com/NixOS/nixpkgs"
SYSTEM = "x86_64-linux"
REF_CACHE_TTL_SECONDS = 300.0
MAX_DISK_CACHE_FILES = 64

REF_RE = re.compile(r"^[A-Za-z0-9._/-]+$")
DEP_NAME_RE = re.compile(r"^(?:nixpkgs|unstable)-[A-Za-z0-9_-]+$")
SHA_RE = re.compile(r"^[0-9a-f]{40}$")

INPUT_TO_ATTR_PATHS: dict[str, list[list[str]]] = {
    "alertmanager": [["prometheus-alertmanager"]],
    "coolercontrol": [["coolercontrol", "coolercontrold"]],
    "forgejo": [["forgejo-lts"]],
    "matter-server": [["python-matter-server"]],
    "music-assistant": [["music-assistant"], ["airplay-cli"], ["go-librespot"]],
    "nginx": [["nginxStable"]],
    "node-exporter": [["prometheus-node-exporter"]],
    "ollama": [["ollama-cuda"]],
    "paperless": [["paperless-ngx"], ["tika"], ["gotenberg"]],
    "postgresql": [["postgresql_17"]],
    "qbittorrent": [["qbittorrent-nox"]],
    "sendspin": [["python3Packages", "aiosendspin"], ["python3Packages", "music-assistant-client"]],
    "speedtest": [["ookla-speedtest"]],
}

DEFAULT_BATCH_SUFFIXES: tuple[str, ...] = (
    "alertmanager",
    "bazarr",
    "cloudflare-dyndns",
    "coolercontrol",
    "flaresolverr",
    "forgejo",
    "forgejo-runner",
    "grafana",
    "home-assistant",
    "immich",
    "matter-server",
    "microbin",
    "music-assistant",
    "nginx",
    "node-exporter",
    "ollama",
    "open-webui",
    "paperless",
    "plex",
    "postgresql",
    "prometheus",
    "prowlarr",
    "qbittorrent",
    "radarr",
    "redis",
    "sabnzbd",
    "sendspin",
    "sonarr",
    "speedtest",
    "tailscale",
    "tdarr",
)


def input_suffix(dep_name: str) -> str:
    return re.sub(r"^(?:nixpkgs-|unstable-)", "", dep_name)


def attr_paths_for_suffix(suffix: str) -> list[list[str]]:
    return INPUT_TO_ATTR_PATHS.get(suffix, [[suffix]])


def resolve_branch_sha(ref: str) -> str:
    proc = subprocess.run(
        ["git", "ls-remote", NIXPKGS_REPO_URL, f"refs/heads/{ref}"],
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"git ls-remote failed ({proc.returncode}): {proc.stderr.strip()}")
    for line in proc.stdout.splitlines():
        parts = line.split()
        if parts and SHA_RE.fullmatch(parts[0]):
            return parts[0]
    raise RuntimeError(f"branch not found in nixpkgs: {ref}")


def eval_versions_at_sha(sha: str, suffixes: list[str]) -> dict[str, list[str | None]]:
    spec = {suffix: attr_paths_for_suffix(suffix) for suffix in suffixes}
    expr = (
        f"let\n"
        f'  pkgs = import (builtins.fetchTarball "https://github.com/NixOS/nixpkgs/archive/{sha}.tar.gz") {{\n'
        f'    system = "{SYSTEM}";\n'
        f"    config.allowUnfree = true;\n"
        f"  }};\n"
        f"  spec = builtins.fromJSON {json.dumps(json.dumps(spec))};\n"
        f"  getVersion = path:\n"
        f"    let\n"
        f"      res = builtins.tryEval (\n"
        f"        let val = pkgs.lib.attrByPath path null pkgs;\n"
        f"        in if val == null then null else (val.version or null)\n"
        f"      );\n"
        f"    in if res.success then res.value else null;\n"
        f"in builtins.mapAttrs (_: paths: map getVersion paths) spec\n"
    )
    proc = subprocess.run(
        ["nix", "eval", "--impure", "--json", "--expr", expr],
        capture_output=True,
        text=True,
        timeout=180,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"nix eval failed for {sha[:12]}: {proc.stderr.strip()}")
    data = json.loads(proc.stdout)
    if not isinstance(data, dict):
        raise RuntimeError(f"unexpected nix eval output for {sha[:12]}")
    return data


class NixpkgsDatasource:
    def __init__(
        self,
        cache_dir: Path | None = None,
        ref_ttl: float = REF_CACHE_TTL_SECONDS,
        resolve_fn=resolve_branch_sha,
        eval_fn=eval_versions_at_sha,
    ) -> None:
        self._cache_dir = cache_dir
        self._ref_ttl = ref_ttl
        self._resolve_fn = resolve_fn
        self._eval_fn = eval_fn

        self._meta_lock = threading.Lock()
        self._ref_locks: dict[str, threading.Lock] = {}
        self._sha_locks: dict[str, threading.Lock] = {}

        self._ref_cache: dict[str, tuple[str, float]] = {}
        self._sha_cache: dict[str, dict[str, list[str | None]]] = {}

    def _get_lock(self, table: dict[str, threading.Lock], key: str) -> threading.Lock:
        with self._meta_lock:
            lock = table.get(key)
            if lock is None:
                lock = threading.Lock()
                table[key] = lock
            return lock

    def get_tip_sha(self, ref: str) -> str:
        now = time.monotonic()
        cached = self._ref_cache.get(ref)
        if cached and cached[1] > now:
            return cached[0]

        with self._get_lock(self._ref_locks, ref):
            now = time.monotonic()
            cached = self._ref_cache.get(ref)
            if cached and cached[1] > now:
                return cached[0]
            sha = self._resolve_fn(ref)
            self._ref_cache[ref] = (sha, now + self._ref_ttl)
            return sha

    def _load_disk_cache(self, sha: str) -> dict[str, list[str | None]] | None:
        if not self._cache_dir:
            return None
        path = self._cache_dir / f"{sha}.json"
        if not path.is_file():
            return None
        try:
            data = json.loads(path.read_text())
            if isinstance(data, dict):
                return data
        except Exception:
            return None
        return None

    def _save_disk_cache(self, sha: str, data: dict[str, list[str | None]]) -> None:
        if not self._cache_dir:
            return
        self._cache_dir.mkdir(parents=True, exist_ok=True)
        path = self._cache_dir / f"{sha}.json"
        fd, tmp_name = tempfile.mkstemp(dir=self._cache_dir, prefix=f".{sha}.", suffix=".tmp")
        try:
            with os.fdopen(fd, "w") as handle:
                json.dump(data, handle, sort_keys=True)
            os.replace(tmp_name, path)
        except Exception:
            try:
                os.unlink(tmp_name)
            except OSError:
                pass
            raise

        # Keep the on-disk cache bounded to the most recently used revisions.
        files = sorted(self._cache_dir.glob("*.json"), key=lambda p: p.stat().st_mtime)
        for stale in files[:-MAX_DISK_CACHE_FILES]:
            try:
                stale.unlink()
            except OSError:
                pass

    def get_versions(self, sha: str, suffix: str) -> list[str | None] | None:
        cached = self._sha_cache.get(sha)
        if cached is not None and suffix in cached:
            return cached[suffix]

        with self._get_lock(self._sha_locks, sha):
            cached = self._sha_cache.get(sha)
            if cached is None:
                cached = self._load_disk_cache(sha)
                if cached is not None:
                    self._sha_cache[sha] = cached
            if cached is not None and suffix in cached:
                return cached[suffix]

            if cached is None:
                batch = sorted(set(DEFAULT_BATCH_SUFFIXES) | {suffix})
                evaluated = self._eval_fn(sha, batch)
                self._sha_cache[sha] = evaluated
                self._save_disk_cache(sha, evaluated)
                return evaluated.get(suffix)

            extra = self._eval_fn(sha, [suffix])
            cached.update(extra)
            self._save_disk_cache(sha, cached)
            return cached.get(suffix)

    def lookup(self, ref: str, dep_name: str, current_digest: str) -> dict:
        tip_sha = self.get_tip_sha(ref)
        if tip_sha == current_digest:
            return {
                "releases": [{"version": ref, "newDigest": current_digest}],
                "sourceUrl": NIXPKGS_SOURCE_URL,
            }

        suffix = input_suffix(dep_name)
        selected_sha = tip_sha
        try:
            old_versions = self.get_versions(current_digest, suffix)
            new_versions = self.get_versions(tip_sha, suffix)
            if (
                old_versions
                and new_versions
                and all(v is not None for v in old_versions)
                and all(v is not None for v in new_versions)
                and old_versions == new_versions
            ):
                selected_sha = current_digest
                print(
                    f"[skip] {dep_name} ({ref}): unchanged {old_versions} "
                    f"({current_digest[:7]} -> {tip_sha[:7]})",
                    flush=True,
                )
            else:
                print(
                    f"[update] {dep_name} ({ref}): {old_versions} -> {new_versions} "
                    f"({current_digest[:7]} -> {tip_sha[:7]})",
                    flush=True,
                )
        except Exception as exc:
            # Fail open so evaluation errors never silently block package updates.
            print(
                f"[warn] {dep_name} ({ref}): version check failed ({exc}); returning {tip_sha[:7]}",
                flush=True,
            )

        return {
            "releases": [{"version": ref, "newDigest": selected_sha}],
            "sourceUrl": NIXPKGS_SOURCE_URL,
        }


def parse_nixpkgs_path(raw_path: str) -> tuple[str, str, str] | None:
    path = urllib.parse.urlsplit(raw_path).path
    if not path.startswith("/nixpkgs/"):
        return None
    rest = urllib.parse.unquote(path.removeprefix("/nixpkgs/")).strip("/")
    parts = rest.split("/")
    if len(parts) < 3:
        return None
    current_digest = parts[-1]
    dep_name = parts[-2]
    ref = "/".join(parts[:-2])
    if (
        not ref
        or ref.startswith("-")
        or ".." in ref.split("/")
        or not REF_RE.fullmatch(ref)
        or not DEP_NAME_RE.fullmatch(dep_name)
        or not SHA_RE.fullmatch(current_digest)
    ):
        return None
    return ref, dep_name, current_digest


def make_handler(datasource: NixpkgsDatasource):
    class DatasourceHandler(BaseHTTPRequestHandler):
        def _send_json(self, code: int, data: dict) -> None:
            raw = json.dumps(data).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def do_GET(self) -> None:
            if self.path == "/healthz":
                self._send_json(200, {"status": "ok"})
                return

            parsed = parse_nixpkgs_path(self.path)
            if parsed is None:
                self._send_json(404, {"error": "not found"})
                return

            ref, dep_name, current_digest = parsed
            try:
                result = datasource.lookup(ref, dep_name, current_digest)
            except Exception as exc:
                print(f"[error] {dep_name} ({ref}): {exc}", flush=True)
                self._send_json(502, {"error": str(exc)})
                return

            self._send_json(200, result)

        def log_message(self, format: str, *args) -> None:
            print(f"{self.address_string()} - {format % args}", flush=True)

    return DatasourceHandler


def main() -> None:
    port = int(os.environ.get("DATASOURCE_PORT", "8090"))
    cache_env = os.environ.get("DATASOURCE_CACHE_DIR")
    cache_dir = Path(cache_env) if cache_env else None
    datasource = NixpkgsDatasource(cache_dir=cache_dir)
    server = ThreadingHTTPServer(("127.0.0.1", port), make_handler(datasource))
    print(f"Listening on 127.0.0.1:{port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
