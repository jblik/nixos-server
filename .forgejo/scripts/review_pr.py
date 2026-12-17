import argparse
import html
import ipaddress
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request

REPO_ROOT = Path.cwd().resolve()
MAX_TOOL_ROUNDS = 10
MAX_TOOL_OUTPUT = 16_000
MAX_FETCH_BYTES = 32_000
MAX_INITIAL_DIFF = 24_000
MAX_CHANGELOG_CHARS = 6_000
PATCH_ID_RE = re.compile(r"<!--\s*review-patch-id:([0-9a-f]{40})\s*-->")

INPUT_TO_PACKAGES: dict[str, list[str]] = {
    "alertmanager": ["prometheus-alertmanager"],
    "coolercontrol": ["coolercontrold"],
    "forgejo": ["forgejo-lts"],
    "matter-server": ["python-matter-server"],
    "music-assistant": ["music-assistant", "airplay-cli", "go-librespot"],
    "nginx": ["nginxStable"],
    "node-exporter": ["prometheus-node-exporter"],
    "ollama": ["ollama-cuda"],
    "paperless": ["paperless-ngx", "tika", "gotenberg"],
    "postgresql": ["postgresql_17"],
    "qbittorrent": ["qbittorrent-nox"],
    "sendspin": ["sendspin-bt-bridge"],
    "speedtest": ["ookla-speedtest"],
}

REVIEW_SCHEMA = {
    "type": "object",
    "properties": {
        "mergeable": {"type": "boolean"},
        "risk": {"type": "string", "enum": ["low", "medium", "high"]},
        "summary": {"type": "string"},
        "concerns": {"type": "array", "items": {"type": "string"}},
    },
    "required": ["mergeable", "risk", "summary", "concerns"],
}

TOOLS = [
    {
        "type": "function",
        "function": {
            "name": "read_file",
            "description": "Read a file inside the repository workspace.",
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {"type": "string", "description": "Relative path from repo root."},
                    "start_line": {"type": "integer", "description": "1-based start line (default 1)."},
                    "end_line": {"type": "integer", "description": "1-based inclusive end line (default 200)."},
                },
                "required": ["path"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "list_files",
            "description": "List entries in a directory inside the repository workspace.",
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {"type": "string", "description": "Relative directory path from repo root (default '.')."},
                },
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "git_diff",
            "description": "Show git diff against the base branch or a specified ref.",
            "parameters": {
                "type": "object",
                "properties": {
                    "ref": {"type": "string", "description": "Git revision range (defaults to base...HEAD)."},
                    "path": {"type": "string", "description": "Optional relative file/directory path."},
                },
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "git_log",
            "description": "Show recent git commit summaries.",
            "parameters": {
                "type": "object",
                "properties": {
                    "n": {"type": "integer", "description": "Number of commits (1-50, default 10)."},
                    "path": {"type": "string", "description": "Optional relative file/directory path."},
                },
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "grep_repo",
            "description": "Search repository files for a regex pattern using git grep.",
            "parameters": {
                "type": "object",
                "properties": {
                    "pattern": {"type": "string", "description": "Regular expression pattern to search for."},
                    "path": {"type": "string", "description": "Optional relative file/directory path to scope the search."},
                },
                "required": ["pattern"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "fetch_url",
            "description": "Fetch a public HTTP/HTTPS URL (e.g. release notes or GitHub compare pages).",
            "parameters": {
                "type": "object",
                "properties": {
                    "url": {"type": "string", "description": "Public http:// or https:// URL."},
                },
                "required": ["url"],
            },
        },
    },
]

SYSTEM_PROMPT = """\
You are an automated reviewer for Renovate dependency update PRs on a NixOS home server repository.
The NixOS system derivation (`nixosConfigurations.nixos-server.config.system.build.toplevel`) has already been built successfully.

Review the PR title, Renovate release notes, and git diff. Use the provided read-only tools if you need to inspect Nix modules, package definitions, or upstream release notes.

Assess:
1. Breaking changes, removed/renamed NixOS options, database migrations, or service config incompatibilities. When the closure diff shows major version bumps, use `grep_repo` to check `modules/` and `packages.nix` for custom CLI flags (`extraLegoFlags`, `extraFlags`, `extraSetFlags`, `extraConfig`), patches, or overrides referencing those packages, and check upstream release notes via `fetch_url` if needed.
2. Security or supply-chain anomalies (unexpected source URLs, suspicious changes, or newly introduced CVEs in the vulnix diff).
3. Existing PR discussion (comments, reviews, and inline review threads): respect any unresolved human concerns or requested changes; do not mark `mergeable: true` if a human flagged an unresolved issue.
4. Whether the update is safe to merge (`mergeable`) and its risk level:
   - "low": routine patch/minor update or hash/lockfile bump with no breaking changes.
   - "medium": notable minor/feature update or flake bump with minor config/behavior notes, still safe to merge.
   - "high": major version bump, breaking changes, newly introduced CVEs, migration steps, or high-impact core service changes needing manual human review.

Respond with ONLY a JSON object matching this schema:
{
  "mergeable": true | false,
  "risk": "low" | "medium" | "high",
  "summary": "Concise markdown summary of what changed and why it is/isn't safe.",
  "concerns": ["Optional list of specific concerns or manual follow-ups"]
}
"""


def truncate(text: str, limit: int) -> str:
    if len(text) <= limit:
        return text
    return f"{text[:limit]}\n\n... [truncated {len(text) - limit} chars]"


def resolve_repo_path(rel_path: str) -> Path:
    candidate = (REPO_ROOT / rel_path).resolve()
    if not candidate.is_relative_to(REPO_ROOT):
        raise ValueError(f"path escapes repository workspace: {rel_path}")
    return candidate


def tool_read_file(args: dict) -> str:
    path = resolve_repo_path(str(args.get("path", "")))
    if not path.is_file():
        return f"error: not a file: {args.get('path')}"
    start = max(1, int(args.get("start_line", 1)))
    end = max(start, min(start + 399, int(args.get("end_line", start + 199))))
    lines = path.read_text(errors="replace").splitlines()
    selected = lines[start - 1 : end]
    numbered = "\n".join(f"{i}: {line}" for i, line in enumerate(selected, start=start))
    return truncate(numbered, MAX_TOOL_OUTPUT)


def tool_list_files(args: dict) -> str:
    path = resolve_repo_path(str(args.get("path", ".")))
    if not path.is_dir():
        return f"error: not a directory: {args.get('path')}"
    entries = []
    for entry in sorted(path.iterdir(), key=lambda p: p.name):
        if entry.name == ".git":
            continue
        entries.append(f"{entry.name}/" if entry.is_dir() else entry.name)
        if len(entries) >= 200:
            entries.append("... [truncated]")
            break
    return "\n".join(entries)


def run_git(cmd: list[str]) -> str:
    proc = subprocess.run(
        ["git", *cmd],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        timeout=30,
    )
    output = proc.stdout if proc.returncode == 0 else f"exit {proc.returncode}: {proc.stderr}"
    return truncate(output, MAX_TOOL_OUTPUT)


def tool_git_diff(args: dict, base_ref: str) -> str:
    ref = str(args.get("ref") or f"origin/{base_ref}...HEAD").strip()
    if ref.startswith("-"):
        return "error: invalid git ref"
    cmd = ["diff", ref]
    path = args.get("path")
    if path:
        resolved = resolve_repo_path(str(path))
        cmd.extend(["--", str(resolved.relative_to(REPO_ROOT))])
    return run_git(cmd)


def tool_git_log(args: dict) -> str:
    count = max(1, min(50, int(args.get("n", 10))))
    cmd = ["log", "--oneline", "-n", str(count)]
    path = args.get("path")
    if path:
        resolved = resolve_repo_path(str(path))
        cmd.extend(["--", str(resolved.relative_to(REPO_ROOT))])
    return run_git(cmd)


def validate_public_url(url: str) -> None:
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        raise ValueError("only http/https URLs with a hostname are allowed")
    infos = socket.getaddrinfo(parsed.hostname, parsed.port or (443 if parsed.scheme == "https" else 80))
    for _, _, _, _, sockaddr in infos:
        ip = ipaddress.ip_address(sockaddr[0])
        if not ip.is_global:
            raise ValueError(f"refusing to fetch non-public address: {ip}")


class SafeRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        resolved = urllib.parse.urljoin(req.full_url, newurl)
        validate_public_url(resolved)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def tool_fetch_url(args: dict) -> str:
    url = str(args.get("url", "")).strip()
    validate_public_url(url)
    opener = urllib.request.build_opener(SafeRedirectHandler)
    req = urllib.request.Request(url, headers={"User-Agent": "nixos-server-pr-reviewer"})
    with opener.open(req, timeout=20) as resp:
        data = resp.read(MAX_FETCH_BYTES + 1)
    text = data[:MAX_FETCH_BYTES].decode("utf-8", errors="replace")
    if len(data) > MAX_FETCH_BYTES:
        text += "\n\n... [truncated]"
    return text


def tool_grep_repo(args: dict) -> str:
    pattern = str(args.get("pattern") or "").strip()
    if not pattern:
        return "error: pattern is required"
    cmd = ["grep", "-n", "-I", "-E", "--", pattern]
    path = args.get("path")
    if path:
        resolved = resolve_repo_path(str(path))
        cmd.append(str(resolved.relative_to(REPO_ROOT)))
    proc = subprocess.run(
        ["git", *cmd],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        timeout=30,
    )
    if proc.returncode == 1:
        return "(no matches)"
    output = proc.stdout if proc.returncode == 0 else f"exit {proc.returncode}: {proc.stderr}"
    return truncate(output, MAX_TOOL_OUTPUT)


def execute_tool(name: str, args: dict, base_ref: str) -> str:
    try:
        if name == "read_file":
            return tool_read_file(args)
        if name == "list_files":
            return tool_list_files(args)
        if name == "git_diff":
            return tool_git_diff(args, base_ref)
        if name == "git_log":
            return tool_git_log(args)
        if name == "grep_repo":
            return tool_grep_repo(args)
        if name == "fetch_url":
            return tool_fetch_url(args)
        return f"error: unknown tool {name}"
    except Exception as exc:
        return f"error: {exc}"


def ollama_chat(
    ollama_url: str,
    model: str,
    messages: list[dict],
    tools: list[dict] | None = None,
    schema: dict | None = None,
) -> dict:
    payload: dict = {
        "model": model,
        "messages": messages,
        "think": True,
        "stream": True,
        "options": {"num_ctx": 32768},
    }
    if tools is not None:
        payload["tools"] = tools
    if schema is not None:
        payload["format"] = schema
    req = urllib.request.Request(
        f"{ollama_url.rstrip('/')}/api/chat",
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    content_parts: list[str] = []
    thinking_parts: list[str] = []
    tool_calls: list[dict] = []
    in_thinking = False
    in_content = False

    with urllib.request.urlopen(req, timeout=600) as resp:
        for raw_line in resp:
            line = raw_line.decode("utf-8", errors="replace").strip()
            if not line:
                continue
            chunk = json.loads(line)
            msg = chunk.get("message", {})

            thinking = msg.get("thinking") or ""
            if thinking:
                if not in_thinking:
                    print("\n[thinking] ", end="", flush=True)
                    in_thinking = True
                print(thinking, end="", flush=True)
                thinking_parts.append(thinking)

            content = msg.get("content") or ""
            if content:
                if not in_content:
                    if in_thinking:
                        print("", flush=True)
                    print("\n[response] ", end="", flush=True)
                    in_content = True
                print(content, end="", flush=True)
                content_parts.append(content)

            if msg.get("tool_calls"):
                tool_calls.extend(msg["tool_calls"])

    if in_thinking or in_content:
        print("", flush=True)

    message: dict = {"role": "assistant", "content": "".join(content_parts)}
    if thinking_parts:
        message["thinking"] = "".join(thinking_parts)
    if tool_calls:
        message["tool_calls"] = tool_calls
    return {"message": message}


def parse_review_json(text: str) -> dict | None:
    cleaned = text.strip()
    fence = re.search(r"```(?:json)?\s*(\{.*?\})\s*```", cleaned, re.DOTALL)
    candidate = fence.group(1) if fence else cleaned
    if not candidate.startswith("{"):
        start = candidate.find("{")
        end = candidate.rfind("}")
        if start == -1 or end == -1 or end <= start:
            return None
        candidate = candidate[start : end + 1]
    try:
        data = json.loads(candidate)
    except json.JSONDecodeError:
        return None
    if not isinstance(data, dict):
        return None
    if not isinstance(data.get("mergeable"), bool):
        return None
    if data.get("risk") not in ("low", "medium", "high"):
        return None
    if not isinstance(data.get("summary"), str):
        return None
    concerns = data.get("concerns", [])
    if not isinstance(concerns, list) or not all(isinstance(c, str) for c in concerns):
        return None
    return {
        "mergeable": data["mergeable"],
        "risk": data["risk"],
        "summary": data["summary"].strip(),
        "concerns": [c.strip() for c in concerns if c.strip()],
    }


def get_changed_files(base_rev: str) -> list[str]:
    proc = subprocess.run(
        ["git", "diff", "--name-only", f"{base_rev}...HEAD"],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        timeout=30,
    )
    if proc.returncode != 0:
        return []
    return [line.strip() for line in proc.stdout.splitlines() if line.strip()]


def get_changed_flake_inputs(base_rev: str) -> list[str]:
    proc = subprocess.run(
        ["git", "diff", "-U0", f"{base_rev}...HEAD", "--", "flake.nix"],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        timeout=30,
    )
    if proc.returncode != 0:
        return []
    inputs: list[str] = []
    seen: set[str] = set()
    for line in proc.stdout.splitlines():
        if line.startswith(("+++", "---")) or not line.startswith(("+", "-")):
            continue
        match = re.match(r"^[+-]\s*([\w-]+)(?:\.url\s*=|\s*=\s*\{)", line)
        if match and match.group(1) not in seen:
            seen.add(match.group(1))
            inputs.append(match.group(1))
    return inputs


def is_nixpkgs_pin_only(changed_files: list[str], changed_inputs: list[str]) -> bool:
    if not changed_files or not changed_inputs:
        return False
    if not set(changed_files).issubset({"flake.nix", "flake.lock"}):
        return False
    return all(name.startswith(("nixpkgs-", "unstable-")) for name in changed_inputs)


def packages_for_input(input_name: str, package_info: dict[str, dict]) -> list[str]:
    suffix = re.sub(r"^(?:nixpkgs-|unstable-)", "", input_name)
    candidates = INPUT_TO_PACKAGES.get(suffix, [suffix])
    return [name for name in candidates if name in package_info]


def eval_package_info(repo_dir: Path) -> dict[str, dict] | None:
    for attr, is_versions in (("packageInfo", False), ("versions", True)):
        proc = subprocess.run(
            ["nix", "eval", "--json", f"{repo_dir}#{attr}"],
            cwd=repo_dir,
            capture_output=True,
            text=True,
            timeout=180,
        )
        if proc.returncode == 0:
            data = json.loads(proc.stdout)
            if is_versions:
                return {
                    name: {
                        "version": info.get("here"),
                        "changelog": None,
                        "homepage": None,
                        "srcHomepage": None,
                    }
                    for name, info in data.items()
                    if isinstance(info, dict)
                }
            return data
    return None


def eval_base_package_info(base_rev: str) -> dict[str, dict] | None:
    with tempfile.TemporaryDirectory(prefix="review-base-") as tmp_dir:
        tmp_path = Path(tmp_dir)
        add_proc = subprocess.run(
            ["git", "worktree", "add", "--detach", str(tmp_path), base_rev],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
            timeout=60,
        )
        if add_proc.returncode != 0:
            print(f"[warn] git worktree add failed: {add_proc.stderr.strip()}", file=sys.stderr)
            return None
        try:
            return eval_package_info(tmp_path)
        finally:
            subprocess.run(
                ["git", "worktree", "remove", "--force", str(tmp_path)],
                cwd=REPO_ROOT,
                capture_output=True,
                text=True,
                timeout=60,
            )


def diff_package_info(base_info: dict[str, dict], head_info: dict[str, dict]) -> list[dict]:
    changed: list[dict] = []
    for name in sorted(set(base_info) | set(head_info)):
        old_entry = base_info.get(name) or {}
        new_entry = head_info.get(name) or {}
        old_ver = old_entry.get("version")
        new_ver = new_entry.get("version")
        if old_ver == new_ver:
            continue
        raw_changelog = new_entry.get("changelog")
        if isinstance(raw_changelog, list):
            raw_changelog = raw_changelog[0] if raw_changelog else None
        changed.append(
            {
                "name": name,
                "old_version": old_ver,
                "new_version": new_ver,
                "changelog": raw_changelog,
                "homepage": new_entry.get("homepage"),
                "src_homepage": new_entry.get("srcHomepage"),
                "changelog_url": None,
                "changelog_text": None,
            }
        )
    return changed


def normalize_version(version: str) -> str:
    cleaned = version.strip()
    for prefix in ("refs/tags/", "release-", "v", "V"):
        if cleaned.startswith(prefix):
            cleaned = cleaned[len(prefix) :]
    return cleaned


def html_to_markdown(raw_html: str) -> str:
    text = re.sub(r"<li[^>]*>\s*", "- ", raw_html)
    text = re.sub(r"</li>", "\n", text)
    text = re.sub(r"<(?:p|br|div|h[1-6])[^>]*>", "\n", text)
    text = re.sub(r"</(?:p|div|ul|ol|h[1-6])>", "\n", text)
    text = re.sub(r"<a[^>]*href=\"([^\"]+)\"[^>]*>(.*?)</a>", r"[\2](\1)", text, flags=re.DOTALL)
    text = re.sub(r"<(?:strong|b)[^>]*>(.*?)</(?:strong|b)>", r"**\1**", text, flags=re.DOTALL)
    text = re.sub(r"<code[^>]*>(.*?)</code>", r"`\1`", text, flags=re.DOTALL)
    text = re.sub(r"<[^>]+>", "", text)
    text = html.unescape(text)
    lines = [line.rstrip() for line in text.splitlines()]
    return re.sub(r"\n{3,}", "\n\n", "\n".join(lines)).strip()


def fetch_json(url: str, extra_headers: dict[str, str] | None = None) -> object:
    validate_public_url(url)
    opener = urllib.request.build_opener(SafeRedirectHandler)
    headers = {"User-Agent": "nixos-server-pr-reviewer", "Accept": "application/json"}
    if extra_headers:
        headers.update(extra_headers)
    req = urllib.request.Request(url, headers=headers)
    with opener.open(req, timeout=20) as resp:
        return json.loads(resp.read(512_000).decode("utf-8", errors="replace"))


def extract_repo_url(pkg: dict, host: str) -> str | None:
    pattern = re.compile(rf"https?://{re.escape(host)}/([^/\s#?]+/[^/\s#?]+)")
    for field in ("changelog", "src_homepage", "homepage"):
        val = pkg.get(field)
        if isinstance(val, str):
            match = pattern.search(val)
            if match:
                return match.group(1).removesuffix(".git")
    return None


def version_tuple(version: str) -> tuple[int, ...] | None:
    match = re.match(r"^(\d+(?:\.\d+)*)", normalize_version(version))
    if not match:
        return None
    return tuple(int(part) for part in match.group(1).split("."))


def select_releases(
    releases: list[dict],
    old_version: str | None,
    new_version: str | None,
    tag_key: str = "tag_name",
    body_key: str = "body",
) -> list[dict]:
    if not new_version:
        return []
    old_norm = normalize_version(old_version) if old_version else None
    new_norm = normalize_version(new_version)
    old_ver_t = version_tuple(old_version) if old_version else None
    new_ver_t = version_tuple(new_version)
    selected: list[dict] = []
    found_new = False
    for rel in releases:
        tag = str(rel.get(tag_key) or "")
        tag_norm = normalize_version(tag)
        if not found_new:
            if tag_norm == new_norm or tag_norm.startswith(f"{new_norm}-"):
                found_new = True
                selected.append(rel)
            continue
        if old_norm and (tag_norm == old_norm or tag_norm.startswith(f"{old_norm}-")):
            break
        if old_ver_t and new_ver_t:
            rel_t = version_tuple(tag)
            if rel_t and not (old_ver_t < rel_t <= new_ver_t):
                continue
        selected.append(rel)
        if len(selected) >= 5:
            break
    return selected


def format_release_entries(releases: list[dict], tag_key: str = "tag_name", body_key: str = "body") -> str:
    sections: list[str] = []
    for rel in releases:
        tag = str(rel.get(tag_key) or "")
        name = str(rel.get("name") or tag).strip()
        body = str(rel.get(body_key) or "").strip()
        heading = f"#### {name}" if name and name != tag else f"#### {tag}"
        sections.append(f"{heading}\n\n{body}" if body else heading)
    return truncate("\n\n".join(sections), MAX_CHANGELOG_CHARS)


def fetch_github_releases(owner_repo: str, old_version: str | None, new_version: str | None) -> tuple[str | None, str | None]:
    headers: dict[str, str] = {}
    gh_token = os.environ.get("GITHUB_TOKEN") or os.environ.get("RENOVATE_GITHUB_COM_TOKEN")
    if gh_token:
        headers["Authorization"] = f"Bearer {gh_token}"
    try:
        releases = fetch_json(f"https://api.github.com/repos/{owner_repo}/releases?per_page=20", headers)
    except Exception:
        releases = []
    if isinstance(releases, list):
        selected = select_releases(releases, old_version, new_version)
        if selected:
            url = selected[0].get("html_url") or f"https://github.com/{owner_repo}/releases"
            return format_release_entries(selected), url
    if new_version:
        for candidate in (f"v{new_version}", new_version):
            try:
                rel = fetch_json(f"https://api.github.com/repos/{owner_repo}/releases/tags/{candidate}", headers)
                if isinstance(rel, dict) and rel.get("tag_name"):
                    url = rel.get("html_url") or f"https://github.com/{owner_repo}/releases/tag/{candidate}"
                    return format_release_entries([rel]), url
            except Exception:
                continue
    return None, f"https://github.com/{owner_repo}/releases"


def fetch_forgejo_releases(
    host: str,
    owner_repo: str,
    old_version: str | None,
    new_version: str | None,
) -> tuple[str | None, str | None]:
    try:
        releases = fetch_json(f"https://{host}/api/v1/repos/{owner_repo}/releases?limit=15")
    except Exception:
        return None, f"https://{host}/{owner_repo}/releases"
    if isinstance(releases, list):
        selected = select_releases(releases, old_version, new_version)
        if selected:
            url = selected[0].get("html_url") or f"https://{host}/{owner_repo}/releases"
            return format_release_entries(selected), url
    return None, f"https://{host}/{owner_repo}/releases"


def fetch_gitlab_releases(owner_repo: str, old_version: str | None, new_version: str | None) -> tuple[str | None, str | None]:
    encoded = urllib.parse.quote(owner_repo, safe="")
    try:
        releases = fetch_json(f"https://gitlab.com/api/v4/projects/{encoded}/releases?per_page=15")
    except Exception:
        return None, f"https://gitlab.com/{owner_repo}/-/releases"
    if isinstance(releases, list):
        selected = select_releases(releases, old_version, new_version, body_key="description")
        if selected:
            url = (selected[0].get("_links") or {}).get("self") or f"https://gitlab.com/{owner_repo}/-/releases"
            return format_release_entries(selected, body_key="description"), url
    return None, f"https://gitlab.com/{owner_repo}/-/releases"


def fetch_plex_changelog(old_version: str | None, new_version: str | None) -> tuple[str | None, str | None]:
    topic_url = "https://forums.plex.tv/t/plex-media-server/30447"
    if not new_version:
        return None, topic_url
    try:
        topic = fetch_json(f"{topic_url}.json")
        stream = ((topic or {}).get("post_stream") or {}).get("stream") or []
        if not stream:
            return None, topic_url
        recent_ids = stream[-20:]
        qs = "&".join(f"post_ids[]={pid}" for pid in recent_ids)
        data = fetch_json(f"https://forums.plex.tv/t/30447/posts.json?{qs}")
        posts = list(reversed(((data or {}).get("post_stream") or {}).get("posts") or []))
    except Exception:
        return None, topic_url

    new_base = new_version.split("-", 1)[0]
    old_base = old_version.split("-", 1)[0] if old_version else None
    matched_sections: list[str] = []
    matched_url: str | None = None
    found_new = False
    for post in posts:
        cooked = str(post.get("cooked") or "")
        md = html_to_markdown(cooked)
        first_line = md.splitlines()[0] if md else ""
        if old_base and old_base in first_line and found_new:
            break
        if new_base in first_line:
            found_new = True
        if found_new and ("NEW:" in md or "FIXES:" in md):
            matched_sections.append(md)
            if not matched_url and post.get("post_number"):
                matched_url = f"{topic_url}/{post['post_number']}"
            if len(matched_sections) >= 3:
                break
    if matched_sections:
        return truncate("\n\n---\n\n".join(matched_sections), MAX_CHANGELOG_CHARS), matched_url or topic_url
    return None, topic_url


def fetch_changelog_url(url: str, old_version: str | None, new_version: str | None) -> tuple[str | None, str | None]:
    fetch_url = url
    gh_blob = re.match(r"^https://github\.com/([^/]+/[^/]+)/blob/([^/]+)/(.*)$", url)
    if gh_blob:
        fetch_url = f"https://raw.githubusercontent.com/{gh_blob.group(1)}/{gh_blob.group(2)}/{gh_blob.group(3)}"
    try:
        raw = tool_fetch_url({"url": fetch_url})
    except Exception:
        return None, url
    text = html_to_markdown(raw) if "<html" in raw[:500].lower() or "<p>" in raw[:500].lower() else raw
    if old_version:
        old_norm = normalize_version(old_version)
        idx = text.find(old_norm)
        if idx > 200:
            text = text[:idx].rstrip()
    return truncate(text.strip(), MAX_CHANGELOG_CHARS) or None, url


def fetch_package_changelog(pkg: dict) -> dict:
    enriched = dict(pkg)
    name = pkg["name"]
    old_ver = pkg.get("old_version")
    new_ver = pkg.get("new_version")

    if name == "plex":
        text, url = fetch_plex_changelog(old_ver, new_ver)
        enriched["changelog_text"], enriched["changelog_url"] = text, url
        return enriched

    if name == "nginxStable":
        text, url = fetch_changelog_url("https://nginx.org/en/CHANGES", old_ver, new_ver)
        enriched["changelog_text"], enriched["changelog_url"] = text, url
        return enriched

    gh_repo = extract_repo_url(pkg, "github.com")
    if gh_repo:
        text, url = fetch_github_releases(gh_repo, old_ver, new_ver)
        if text:
            enriched["changelog_text"], enriched["changelog_url"] = text, url
            return enriched

    for forgejo_host in ("codeberg.org", "code.forgejo.org"):
        fj_repo = extract_repo_url(pkg, forgejo_host)
        if fj_repo:
            text, url = fetch_forgejo_releases(forgejo_host, fj_repo, old_ver, new_ver)
            if text:
                enriched["changelog_text"], enriched["changelog_url"] = text, url
                return enriched

    gl_repo = extract_repo_url(pkg, "gitlab.com")
    if gl_repo:
        text, url = fetch_gitlab_releases(gl_repo, old_ver, new_ver)
        if text:
            enriched["changelog_text"], enriched["changelog_url"] = text, url
            return enriched

    if isinstance(pkg.get("changelog"), str):
        text, url = fetch_changelog_url(pkg["changelog"], old_ver, new_ver)
        enriched["changelog_text"], enriched["changelog_url"] = text, url
        return enriched

    enriched["changelog_url"] = pkg.get("homepage") or pkg.get("src_homepage")
    return enriched


def format_package_updates_markdown(changed_packages: list[dict], collapsible: bool = True) -> str:
    if not changed_packages:
        return ""
    lines = [
        "**Package Updates:**",
        "",
        "| Package | Current | New | Changelog |",
        "| --- | --- | --- | --- |",
    ]
    for pkg in changed_packages:
        old_ver = f"`{pkg['old_version']}`" if pkg.get("old_version") else "—"
        new_ver = f"`{pkg['new_version']}`" if pkg.get("new_version") else "—"
        url = pkg.get("changelog_url")
        link = f"[Release notes]({url})" if url else "—"
        lines.append(f"| `{pkg['name']}` | {old_ver} | {new_ver} | {link} |")

    for pkg in changed_packages:
        text = pkg.get("changelog_text")
        if not text:
            continue
        title = f"Upstream changelog: {pkg['name']} ({pkg.get('old_version') or '?'} → {pkg.get('new_version') or '?'})"
        if collapsible:
            lines.extend(["", f"<details><summary>{title}</summary>", "", text, "", "</details>"])
        else:
            lines.extend(["", f"### {title}", "", text])
    return "\n".join(lines)


ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")
CLOSURE_LINE_RE = re.compile(r"^([^:\s]+):\s+(.+?)\s+→\s+([^,]+?)(?:,\s*(.*))?$")


def parse_closure_diff(raw_text: str) -> dict:
    major_bumps: list[dict] = []
    other_bumps: list[dict] = []
    added: list[dict] = []
    removed: list[dict] = []

    for raw_line in raw_text.splitlines():
        line = ANSI_RE.sub("", raw_line).strip()
        if not line:
            continue
        match = CLOSURE_LINE_RE.match(line)
        if not match:
            continue
        name, old_ver, new_ver, size = (
            match.group(1),
            match.group(2).strip(),
            match.group(3).strip(),
            (match.group(4) or "").strip(),
        )
        entry = {"name": name, "old": old_ver, "new": new_ver, "size": size}
        if old_ver == "∅":
            added.append(entry)
        elif new_ver == "∅":
            removed.append(entry)
        else:
            old_t = version_tuple(old_ver.split(",")[0].strip())
            new_t = version_tuple(new_ver.split(",")[0].strip())
            if old_t and new_t and new_t[0] != old_t[0]:
                major_bumps.append(entry)
            else:
                other_bumps.append(entry)

    return {
        "major_bumps": major_bumps,
        "other_bumps": other_bumps,
        "added": added,
        "removed": removed,
    }


def format_closure_diff_prompt(diff: dict) -> str:
    major = diff["major_bumps"]
    other = diff["other_bumps"]
    added = diff["added"]
    removed = diff["removed"]
    if not (major or other or added or removed):
        return ""

    lines = [
        f"System Closure Diff (`nix store diff-closures`): "
        f"{len(major)} major bump(s), {len(other)} other version change(s), "
        f"{len(added)} added, {len(removed)} removed."
    ]
    if major:
        lines.append("\nMajor Version Bumps (inspect modules/ for custom flags, patches, or breaking changes):")
        for item in major:
            lines.append(f"- `{item['name']}`: `{item['old']}` → `{item['new']}`")
    if other:
        lines.append("\nOther Version Changes (first 60):")
        for item in other[:60]:
            lines.append(f"- `{item['name']}`: `{item['old']}` → `{item['new']}`")
        if len(other) > 60:
            lines.append(f"- ... and {len(other) - 60} more")
    if added:
        lines.append(f"\nAdded ({len(added)}, first 20): " + ", ".join(f"`{x['name']} {x['new']}`" for x in added[:20]))
    if removed:
        lines.append(f"\nRemoved ({len(removed)}, first 20): " + ", ".join(f"`{x['name']} {x['old']}`" for x in removed[:20]))
    return truncate("\n".join(lines), 10_000)


def format_closure_diff_comment(diff: dict) -> str:
    major = diff["major_bumps"]
    other = diff["other_bumps"]
    added = diff["added"]
    removed = diff["removed"]
    if not (major or other or added or removed):
        return ""

    summary = (
        f"System closure diff ({len(major)} major, {len(other)} minor/patch, "
        f"+{len(added)} / -{len(removed)})"
    )
    lines = [f"<details><summary>{summary}</summary>", ""]
    if major:
        lines.extend(["**Major version bumps:**", ""])
        for item in major:
            lines.append(f"- `{item['name']}`: `{item['old']}` → `{item['new']}`")
        lines.append("")
    if other:
        lines.extend(["**Other version changes:**", ""])
        for item in other[:80]:
            lines.append(f"- `{item['name']}`: `{item['old']}` → `{item['new']}`")
        if len(other) > 80:
            lines.append(f"- _... and {len(other) - 80} more_")
        lines.append("")
    if added:
        lines.append(f"**Added ({len(added)}):** " + ", ".join(f"`{x['name']}`" for x in added[:30]))
        lines.append("")
    if removed:
        lines.append(f"**Removed ({len(removed)}):** " + ", ".join(f"`{x['name']}`" for x in removed[:30]))
        lines.append("")
    lines.append("</details>")
    return "\n".join(lines)


def load_vulnix_findings(path: Path) -> dict[tuple[str, str], dict] | None:
    try:
        raw = json.loads(path.read_text(errors="replace"))
    except Exception as exc:
        print(f"[warn] failed to parse vulnix JSON {path}: {exc}", file=sys.stderr)
        return None
    if not isinstance(raw, list):
        return None
    findings: dict[tuple[str, str], dict] = {}
    for item in raw:
        if not isinstance(item, dict):
            continue
        pname = str(item.get("pname") or item.get("name") or "unknown")
        version = str(item.get("version") or "")
        scores = item.get("cvssv3_basescore") or {}
        for cve in item.get("affected_by") or []:
            cve_id = str(cve)
            findings[(pname, cve_id)] = {
                "pname": pname,
                "version": version,
                "cve": cve_id,
                "score": scores.get(cve_id) if isinstance(scores, dict) else None,
            }
    return findings


def diff_vulnix_findings(
    base_findings: dict[tuple[str, str], dict],
    head_findings: dict[tuple[str, str], dict],
) -> dict:
    introduced = [head_findings[k] for k in sorted(set(head_findings) - set(base_findings))]
    resolved = [base_findings[k] for k in sorted(set(base_findings) - set(head_findings))]
    return {
        "introduced": introduced,
        "resolved": resolved,
        "total_head": len(head_findings),
    }


def format_vulnix_diff_prompt(diff: dict) -> str:
    introduced = diff["introduced"]
    resolved = diff["resolved"]
    if not introduced and not resolved:
        return f"Vulnix CVE Diff: no change ({diff['total_head']} active unwhitelisted CVEs)."
    lines = [
        f"Vulnix CVE Diff: {len(introduced)} newly introduced, {len(resolved)} resolved "
        f"({diff['total_head']} total active unwhitelisted)."
    ]
    if introduced:
        lines.append("\nNewly Introduced CVEs (treat as high risk / not mergeable unless false positive):")
        for item in introduced[:40]:
            score = f" (CVSS {item['score']})" if item.get("score") is not None else ""
            lines.append(f"- `{item['pname']}` `{item['version']}`: {item['cve']}{score}")
    if resolved:
        lines.append("\nResolved CVEs:")
        for item in resolved[:40]:
            score = f" (CVSS {item['score']})" if item.get("score") is not None else ""
            lines.append(f"- `{item['pname']}` `{item['version']}`: {item['cve']}{score}")
    return truncate("\n".join(lines), 6_000)


def format_vulnix_diff_comment(diff: dict) -> str:
    introduced = diff["introduced"]
    resolved = diff["resolved"]
    if not introduced and not resolved:
        return ""
    lines = ["**Vulnix CVE Diff:**", ""]
    if introduced:
        lines.append(f"- **Introduced ({len(introduced)}):**")
        for item in introduced[:30]:
            score = f" (CVSS {item['score']})" if item.get("score") is not None else ""
            lines.append(
                f"  - `{item['pname']}` (`{item['version']}`): "
                f"[{item['cve']}](https://nvd.nist.gov/vuln/detail/{item['cve']}){score}"
            )
    if resolved:
        lines.append(f"- **Resolved ({len(resolved)}):**")
        for item in resolved[:30]:
            lines.append(
                f"  - `{item['pname']}` (`{item['version']}`): "
                f"[{item['cve']}](https://nvd.nist.gov/vuln/detail/{item['cve']})"
            )
    return "\n".join(lines)


def inspect_nixpkgs_updates(base_rev: str) -> dict:
    changed_files = get_changed_files(base_rev)
    if "flake.nix" not in changed_files and "flake.lock" not in changed_files:
        return {
            "is_pin_only": False,
            "changed_inputs": [],
            "changed_packages": [],
            "unchanged_packages": [],
            "eval_ok": False,
        }

    changed_inputs = get_changed_flake_inputs(base_rev)
    pin_only = is_nixpkgs_pin_only(changed_files, changed_inputs)
    if not any(name == "nixpkgs" or name.startswith(("nixpkgs-", "unstable-")) for name in changed_inputs):
        return {
            "is_pin_only": False,
            "changed_inputs": changed_inputs,
            "changed_packages": [],
            "unchanged_packages": [],
            "eval_ok": False,
        }

    head_info = eval_package_info(REPO_ROOT)
    base_info = eval_base_package_info(base_rev)
    if not head_info or not base_info:
        return {
            "is_pin_only": pin_only,
            "changed_inputs": changed_inputs,
            "changed_packages": [],
            "unchanged_packages": [],
            "eval_ok": False,
        }

    changed_packages = diff_package_info(base_info, head_info)
    unchanged_packages: list[tuple[str, str]] = []
    if not changed_packages:
        for inp in changed_inputs:
            for pkg_name in packages_for_input(inp, head_info):
                ver = (head_info.get(pkg_name) or {}).get("version") or "unknown"
                unchanged_packages.append((pkg_name, ver))

    enriched = [fetch_package_changelog(pkg) for pkg in changed_packages]
    return {
        "is_pin_only": pin_only,
        "changed_inputs": changed_inputs,
        "changed_packages": enriched,
        "unchanged_packages": unchanged_packages,
        "eval_ok": True,
    }


def forgejo_get_json(api_url: str, path: str, token: str) -> object | None:
    url = f"{api_url.rstrip('/')}/{path.lstrip('/')}"
    req = urllib.request.Request(
        url,
        headers={
            "Authorization": f"token {token}",
            "Accept": "application/json",
            "User-Agent": "nixos-server-pr-reviewer",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=20) as resp:
            return json.loads(resp.read(512_000).decode("utf-8", errors="replace"))
    except Exception as exc:
        print(f"[warn] Forgejo GET {path} failed: {exc}", file=sys.stderr)
        return None


def format_pr_discussion(
    comments: list[dict],
    reviews: list[dict],
    review_comments_by_id: dict[int, list[dict]],
    bot_login: str | None = None,
) -> tuple[str, bool]:
    bot_logins = {"renovate"}
    if bot_login:
        bot_logins.add(bot_login.lower())

    entries: list[tuple[str, str]] = []
    has_human_feedback = False

    for comment in comments:
        author = str((comment.get("user") or {}).get("login") or "unknown")
        body = str(comment.get("body") or "").strip()
        if not body:
            continue
        created_at = str(comment.get("created_at") or "")
        is_human = author.lower() not in bot_logins
        if is_human:
            has_human_feedback = True
        role = "human" if is_human else "bot"
        entries.append(
            (
                created_at,
                f"- **[PR comment]** by `{author}` ({role}, {created_at}):\n  {truncate(body, 2000).replace(chr(10), chr(10) + '  ')}",
            )
        )

    for review in reviews:
        review_id = review.get("id")
        author = str((review.get("user") or {}).get("login") or "unknown")
        state = str(review.get("state") or "COMMENTED")
        body = str(review.get("body") or "").strip()
        dismissed = bool(review.get("dismissed"))
        stale = bool(review.get("stale"))
        submitted_at = str(review.get("submitted_at") or "")
        commit_id = str(review.get("commit_id") or "")[:7]
        inline_comments = review_comments_by_id.get(review_id, []) if isinstance(review_id, int) else []

        if not body and not inline_comments and state in ("COMMENTED", "COMMENT", "PENDING"):
            continue

        is_human = author.lower() not in bot_logins
        unresolved_inline = any(not c.get("resolver") for c in inline_comments)
        if is_human and (not dismissed or unresolved_inline):
            has_human_feedback = True

        flags = [f"state={state}"]
        if dismissed:
            flags.append("dismissed")
        if stale:
            flags.append("stale")
        if commit_id:
            flags.append(f"commit={commit_id}")
        role = "human" if is_human else "bot"
        header = f"- **[PR review]** by `{author}` ({role}, {', '.join(flags)}, {submitted_at}):"
        lines = [header]
        if body:
            lines.append("  " + truncate(body, 2000).replace("\n", "\n  "))
        for ic in inline_comments:
            ic_author = str((ic.get("user") or {}).get("login") or author)
            ic_path = str(ic.get("path") or "")
            ic_line = ic.get("line") or ic.get("new_position") or ic.get("old_line") or ""
            loc = f"{ic_path}:{ic_line}" if ic_line else ic_path
            resolver = (ic.get("resolver") or {}).get("login") if isinstance(ic.get("resolver"), dict) else None
            status = f"resolved by {resolver}" if resolver else ("resolved" if ic.get("resolver") else "unresolved")
            ic_body = str(ic.get("body") or "").strip()
            lines.append(
                f"  - **[inline review comment]** `{loc}` by `{ic_author}` ({status}): "
                f"{truncate(ic_body, 1000).replace(chr(10), ' ')}"
            )
        entries.append((submitted_at, "\n".join(lines)))

    if not entries:
        return "", False

    entries.sort(key=lambda item: item[0])
    rendered = "Existing PR Discussion (comments, reviews, and inline threads):\n" + "\n".join(
        text for _, text in entries
    )
    return truncate(rendered, 12_000), has_human_feedback


def fetch_pr_discussion(api_url: str, repo: str, pr_number: str, token: str) -> dict:
    me = forgejo_get_json(api_url, "user", token)
    bot_login = str(me.get("login")) if isinstance(me, dict) and me.get("login") else None

    raw_comments = forgejo_get_json(api_url, f"repos/{repo}/issues/{pr_number}/comments", token)
    comments = raw_comments if isinstance(raw_comments, list) else []

    raw_reviews = forgejo_get_json(api_url, f"repos/{repo}/pulls/{pr_number}/reviews", token)
    reviews = raw_reviews if isinstance(raw_reviews, list) else []

    review_comments_by_id: dict[int, list[dict]] = {}
    for review in reviews:
        review_id = review.get("id")
        if not isinstance(review_id, int):
            continue
        if review.get("comments_count", 1) == 0:
            continue
        raw_rc = forgejo_get_json(
            api_url,
            f"repos/{repo}/pulls/{pr_number}/reviews/{review_id}/comments",
            token,
        )
        if isinstance(raw_rc, list) and raw_rc:
            review_comments_by_id[review_id] = raw_rc

    markdown, has_human_feedback = format_pr_discussion(
        comments,
        reviews,
        review_comments_by_id,
        bot_login=bot_login,
    )
    return {
        "bot_login": bot_login,
        "has_human_feedback": has_human_feedback,
        "markdown": markdown,
        "comments": comments,
        "reviews": reviews,
    }


def compute_diff_patch_id(base_rev: str) -> str | None:
    diff = subprocess.run(
        ["git", "diff", "-U0", f"{base_rev}...HEAD"],
        cwd=REPO_ROOT,
        capture_output=True,
        check=False,
    )
    if diff.returncode != 0 or not diff.stdout:
        return None
    patch = subprocess.run(
        ["git", "patch-id", "--stable"],
        cwd=REPO_ROOT,
        input=diff.stdout,
        capture_output=True,
        check=False,
    )
    if patch.returncode != 0:
        return None
    first = patch.stdout.decode("utf-8", errors="replace").strip().split()
    return first[0] if first and re.fullmatch(r"[0-9a-f]{40}", first[0]) else None


def append_patch_id_marker(body: str, patch_id: str | None) -> str:
    if not patch_id:
        return body
    return f"{body}\n\n<!-- review-patch-id:{patch_id} -->"


def find_matching_bot_review(
    reviews: list[dict],
    comments: list[dict],
    bot_login: str | None,
    patch_id: str | None,
) -> dict | None:
    if not bot_login or not patch_id:
        return None

    bot_lower = bot_login.lower()
    bot_logins = {"renovate", bot_lower}

    bot_reviews = [
        r for r in reviews
        if str((r.get("user") or {}).get("login") or "").lower() == bot_lower
    ]
    if not bot_reviews:
        return None

    bot_reviews.sort(key=lambda r: (str(r.get("submitted_at") or ""), int(r.get("id") or 0)))
    latest = bot_reviews[-1]
    match = PATCH_ID_RE.search(str(latest.get("body") or ""))
    if not match or match.group(1) != patch_id:
        return None

    cutoff = str(latest.get("submitted_at") or "")
    for comment in comments:
        author = str((comment.get("user") or {}).get("login") or "").lower()
        if author not in bot_logins and str(comment.get("created_at") or "") > cutoff:
            return None
    for review in reviews:
        author = str((review.get("user") or {}).get("login") or "").lower()
        if author not in bot_logins and str(review.get("submitted_at") or "") > cutoff:
            return None

    return latest


def run_review_agent(
    ollama_url: str,
    model: str,
    title: str,
    body: str,
    base_ref: str,
    package_updates_prompt: str = "",
    closure_diff_prompt: str = "",
    vulnix_diff_prompt: str = "",
    pr_discussion_prompt: str = "",
) -> dict:
    diff = truncate(run_git(["diff", f"origin/{base_ref}...HEAD"]), MAX_INITIAL_DIFF)
    parts = [
        f"PR Title: {title}",
        "NixOS System Build & Checks: PASSED (`cli-flags` + `nixosConfigurations.nixos-server.config.system.build.toplevel`)",
    ]
    if package_updates_prompt:
        parts.append(package_updates_prompt)
    if closure_diff_prompt:
        parts.append(closure_diff_prompt)
    if vulnix_diff_prompt:
        parts.append(vulnix_diff_prompt)
    if pr_discussion_prompt:
        parts.append(pr_discussion_prompt)
    parts.extend(
        [
            f"Renovate PR Body:\n{body or '(empty)'}",
            f"Git Diff (`origin/{base_ref}...HEAD`):\n```diff\n{diff}\n```",
        ]
    )
    user_prompt = "\n\n".join(parts)
    messages: list[dict] = [
        {"role": "system", "content": SYSTEM_PROMPT},
        {"role": "user", "content": user_prompt},
    ]

    for round_num in range(1, MAX_TOOL_ROUNDS + 1):
        print(f"[review] calling {model} (round {round_num}/{MAX_TOOL_ROUNDS})...", flush=True)
        response = ollama_chat(ollama_url, model, messages, tools=TOOLS)
        message = response.get("message", {})
        messages.append(message)

        tool_calls = message.get("tool_calls") or []
        if not tool_calls:
            parsed = parse_review_json(message.get("content", ""))
            if parsed is not None:
                return parsed
            break

        for call in tool_calls:
            fn = call.get("function", {})
            name = fn.get("name", "")
            raw_args = fn.get("arguments", {})
            args = json.loads(raw_args) if isinstance(raw_args, str) else (raw_args or {})
            print(f"[tool] {name}({json.dumps(args)})", flush=True)
            result = execute_tool(name, args, base_ref)
            messages.append({"role": "tool", "tool_name": name, "content": result})

    print(f"[review] requesting structured JSON from {model}...", flush=True)
    messages.append(
        {
            "role": "user",
            "content": "Provide your final review now as a JSON object matching the required schema.",
        }
    )
    final_response = ollama_chat(ollama_url, model, messages, schema=REVIEW_SCHEMA)
    parsed = parse_review_json(final_response.get("message", {}).get("content", ""))
    if parsed is None:
        raise RuntimeError("model did not return a valid review JSON object")
    return parsed


def submit_review(
    api_url: str,
    repo: str,
    pr_number: str,
    token: str,
    event: str,
    body: str,
    commit_id: str,
) -> None:
    url = f"{api_url.rstrip('/')}/repos/{repo}/pulls/{pr_number}/reviews"
    payload = {"event": event, "body": body}
    if commit_id:
        payload["commit_id"] = commit_id
    req = urllib.request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers={
            "Authorization": f"token {token}",
            "Content-Type": "application/json",
            "Accept": "application/json",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            print(f"Submitted {event} review (HTTP {resp.status})", file=sys.stderr)
    except urllib.error.HTTPError as exc:
        detail = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"Forgejo review API failed (HTTP {exc.code}): {detail}") from exc


def format_review_body(
    review: dict,
    package_updates_md: str = "",
    extra_sections: list[str] | None = None,
) -> str:
    lines = [
        f"**Risk:** `{review['risk']}` | **Mergeable:** `{review['mergeable']}`",
        "",
        review["summary"],
    ]
    if review["concerns"]:
        lines.extend(["", "**Concerns:**"])
        lines.extend(f"- {item}" for item in review["concerns"])
    if package_updates_md:
        lines.extend(["", package_updates_md])
    for section in extra_sections or []:
        if section:
            lines.extend(["", section])
    if review["mergeable"] and review["risk"] == "high":
        lines.extend(["", "_High-risk update: manual review and approval required._"])
    return "\n".join(lines)


def format_unchanged_approval_body(changed_inputs: list[str], unchanged_packages: list[tuple[str, str]]) -> str:
    inputs_str = ", ".join(f"`{name}`" for name in changed_inputs)
    if unchanged_packages:
        pkgs_str = ", ".join(f"`{name}` (`{ver}`)" for name, ver in unchanged_packages)
        summary = (
            f"NixOS system build passed and pinned package version did not change "
            f"({inputs_str}: {pkgs_str}). Skipping AI review."
        )
    else:
        summary = (
            f"NixOS system build passed and no pinned package version changed "
            f"({inputs_str}). Skipping AI review."
        )
    return "\n".join(["**Risk:** `low` | **Mergeable:** `true`", "", summary])


FAILING_DRV_RES = (
    re.compile(r"nix log /nix/store/[a-z0-9]{32}-([^\s'\"]+)\.drv"),
    re.compile(r"builder for '/nix/store/[a-z0-9]{32}-([^\s'\"]+)\.drv' failed"),
)
NON_PINNABLE_PREFIXES = (
    "unit-",
    "nixos-",
    "system-",
    "X-Restart-Triggers-",
    "python3.",
    "perl5.",
    "check-",
)


def extract_failing_derivations(log_text: str) -> list[tuple[str, str]]:
    seen: set[str] = set()
    results: list[tuple[str, str]] = []
    for pattern in FAILING_DRV_RES:
        for match in pattern.finditer(log_text):
            drv_name = match.group(1)
            if drv_name in seen:
                continue
            seen.add(drv_name)
            pname = re.sub(r"-(?:unstable-)?\d.*$", "", drv_name)
            results.append((drv_name, pname))
    return results


def format_build_failure_body(log_text: str, head_ref: str = "") -> str:
    tail = "\n".join(log_text.splitlines()[-100:])[-8000:]
    lines = [
        "NixOS system build failed (`nix build .#nixosConfigurations.nixos-server.config.system.build.toplevel --no-link`).",
    ]
    failing = extract_failing_derivations(log_text)
    if failing:
        drvs_str = ", ".join(f"`{drv}`" for drv, _ in failing[:5])
        lines.extend(["", f"**Failing derivation(s):** {drvs_str}"])
        if head_ref == "renovate/nixpkgs":
            pinnable = [
                pname
                for _, pname in failing
                if pname
                and re.fullmatch(r"[A-Za-z0-9_-]+", pname)
                and not pname.startswith(NON_PINNABLE_PREFIXES)
                and pname not in ("etc", "activate", "init")
            ]
            if pinnable:
                cmds = ", ".join(f"`/pin {p}`" for p in dict.fromkeys(pinnable[:3]))
                lines.append(
                    f"To unblock the rest of this `nixpkgs` update, you can comment {cmds} on this PR."
                )
    lines.extend(
        [
            "",
            "<details><summary>Build log</summary>",
            "",
            f"```\n{tail}\n```",
            "",
            "</details>",
        ]
    )
    return "\n".join(lines)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--build-failed", metavar="LOG_FILE")
    parser.add_argument("--closure-diff", metavar="DIFF_FILE")
    parser.add_argument("--vulnix-base", metavar="JSON_FILE")
    parser.add_argument("--vulnix-head", metavar="JSON_FILE")
    parser.add_argument("--dry-run-inspect", metavar="BASE_REV")
    args = parser.parse_args()

    if args.dry_run_inspect:
        result = inspect_nixpkgs_updates(args.dry_run_inspect)
        print(json.dumps(result, indent=2))
        if result["is_pin_only"] and result["eval_ok"] and not result["changed_packages"]:
            print("\n--- AUTO-APPROVE BODY ---\n")
            print(format_unchanged_approval_body(result["changed_inputs"], result["unchanged_packages"]))
        elif result["changed_packages"]:
            print("\n--- PACKAGE UPDATES MARKDOWN ---\n")
            print(format_package_updates_markdown(result["changed_packages"], collapsible=True))
        return

    api_url = os.environ.get("FORGEJO_API_URL", "https://git.steenblik.ch/api/v1")
    repo = os.environ["GITHUB_REPOSITORY"]
    pr_number = os.environ["PR_NUMBER"]
    token = os.environ["REVIEWER_TOKEN"]
    head_sha = os.environ.get("PR_HEAD_SHA", "")

    if args.build_failed:
        log_text = Path(args.build_failed).read_text(errors="replace")
        head_ref = os.environ.get("PR_HEAD_REF", "")
        body = format_build_failure_body(log_text, head_ref=head_ref)
        submit_review(api_url, repo, pr_number, token, "REQUEST_CHANGES", body, head_sha)
        return

    ollama_url = os.environ.get("OLLAMA_URL", "http://127.0.0.1:11434")
    model = os.environ.get("OLLAMA_MODEL", "qwen3.8:27b")
    title = os.environ.get("PR_TITLE", "")
    pr_body = os.environ.get("PR_BODY", "")
    base_ref = os.environ.get("PR_BASE_REF", "master")

    discussion = fetch_pr_discussion(api_url, repo, pr_number, token)
    patch_id = compute_diff_patch_id(f"origin/{base_ref}")
    prior_review = find_matching_bot_review(
        discussion["reviews"],
        discussion["comments"],
        discussion["bot_login"],
        patch_id,
    )
    if prior_review is not None:
        prior_state = str(prior_review.get("state") or "").upper()
        prior_commit = str(prior_review.get("commit_id") or "")
        prior_stale = bool(prior_review.get("stale") or prior_review.get("dismissed"))
        if prior_state == "APPROVED" and (prior_stale or (head_sha and prior_commit != head_sha)):
            body = append_patch_id_marker(
                "NixOS system build passed and the PR diff is unchanged after rebase — carrying over previous approval.",
                patch_id,
            )
            submit_review(api_url, repo, pr_number, token, "APPROVED", body, head_sha)
        else:
            print(f"[review] diff unchanged (patch-id {patch_id}); skipping AI review.", flush=True)
        return

    inspection = inspect_nixpkgs_updates(f"origin/{base_ref}")
    if (
        inspection["is_pin_only"]
        and inspection["eval_ok"]
        and not inspection["changed_packages"]
        and not discussion["has_human_feedback"]
    ):
        body = append_patch_id_marker(
            format_unchanged_approval_body(
                inspection["changed_inputs"],
                inspection["unchanged_packages"],
            ),
            patch_id,
        )
        submit_review(api_url, repo, pr_number, token, "APPROVED", body, head_sha)
        return

    package_updates_prompt = format_package_updates_markdown(
        inspection["changed_packages"],
        collapsible=False,
    )
    package_updates_comment = format_package_updates_markdown(
        inspection["changed_packages"],
        collapsible=True,
    )

    closure_diff_prompt = ""
    closure_diff_comment = ""
    if args.closure_diff and Path(args.closure_diff).is_file():
        parsed_closure = parse_closure_diff(Path(args.closure_diff).read_text(errors="replace"))
        closure_diff_prompt = format_closure_diff_prompt(parsed_closure)
        closure_diff_comment = format_closure_diff_comment(parsed_closure)

    vulnix_diff_prompt = ""
    vulnix_diff_comment = ""
    if args.vulnix_base and args.vulnix_head:
        base_v = load_vulnix_findings(Path(args.vulnix_base))
        head_v = load_vulnix_findings(Path(args.vulnix_head))
        if base_v is not None and head_v is not None:
            vdiff = diff_vulnix_findings(base_v, head_v)
            vulnix_diff_prompt = format_vulnix_diff_prompt(vdiff)
            vulnix_diff_comment = format_vulnix_diff_comment(vdiff)

    review = run_review_agent(
        ollama_url,
        model,
        title,
        pr_body,
        base_ref,
        package_updates_prompt=package_updates_prompt,
        closure_diff_prompt=closure_diff_prompt,
        vulnix_diff_prompt=vulnix_diff_prompt,
        pr_discussion_prompt=discussion["markdown"],
    )
    print(json.dumps(review, indent=2))

    if not review["mergeable"]:
        event = "REQUEST_CHANGES"
    elif review["risk"] == "high":
        event = "COMMENT"
    else:
        event = "APPROVED"

    submit_review(
        api_url,
        repo,
        pr_number,
        token,
        event,
        append_patch_id_marker(
            format_review_body(review, package_updates_comment, [vulnix_diff_comment, closure_diff_comment]),
            patch_id,
        ),
        head_sha,
    )


if __name__ == "__main__":
    main()
