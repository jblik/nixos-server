from __future__ import annotations

import json
import os
from pathlib import Path
import subprocess
import sys
import tomllib
import urllib.error
import urllib.parse
import urllib.request

ISSUE_TITLE = "Security: Active vulnix CVEs"


def forgejo_request(
    api_url: str,
    path: str,
    token: str,
    method: str = "GET",
    payload: dict | None = None,
) -> object:
    url = f"{api_url.rstrip('/')}/{path.lstrip('/')}"
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    headers = {
        "Authorization": f"token {token}",
        "Accept": "application/json",
        "User-Agent": "nixos-server-vulnix-scan",
    }
    if data is not None:
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=30) as resp:
        raw = resp.read().decode("utf-8", errors="replace")
        return json.loads(raw) if raw else None


def run_vulnix(whitelist_path: str | None) -> list[dict]:
    cmd = ["vulnix", "-C", "/run/current-system", "--json"]
    if whitelist_path and Path(whitelist_path).is_file():
        cmd.extend(["-w", whitelist_path])
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=600, check=False)
    if proc.returncode not in (0, 1, 2):
        raise RuntimeError(f"vulnix exited {proc.returncode}: {proc.stderr.strip()}")
    if not proc.stdout.strip():
        return []
    data = json.loads(proc.stdout)
    if not isinstance(data, list):
        raise RuntimeError("unexpected vulnix JSON output")
    return data


def load_whitelist_entries(whitelist_path: str | None) -> list[tuple[str, str, str, str]]:
    if not whitelist_path or not Path(whitelist_path).is_file():
        return []
    raw = tomllib.loads(Path(whitelist_path).read_text(encoding="utf-8"))
    rows: list[tuple[str, str, str, str]] = []
    for pkg, val in raw.items():
        if not isinstance(val, dict):
            continue
        cve_val = val.get("cve")
        if isinstance(cve_val, list) and cve_val:
            cves = ", ".join(str(c) for c in cve_val)
        elif isinstance(cve_val, str) and cve_val:
            cves = cve_val
        else:
            cves = "_all_"
        until = str(val.get("until") or "—")
        comment_val = val.get("comment") or ""
        comment = "; ".join(str(c) for c in comment_val) if isinstance(comment_val, list) else str(comment_val)
        rows.append((pkg, cves, until, comment.replace("|", "\\|")))
    return rows


def format_issue_body(findings: list[dict], whitelist_path: str | None = None) -> str:
    rows: list[tuple[float, str, str, list[str]]] = []
    for item in findings:
        cves = [str(c) for c in (item.get("affected_by") or [])]
        if not cves:
            continue
        pname = str(item.get("pname") or item.get("name") or "unknown")
        version = str(item.get("version") or "")
        scores = item.get("cvssv3_basescore") or {}
        max_score = max(
            (float(scores[c]) for c in cves if isinstance(scores, dict) and c in scores),
            default=0.0,
        )
        rows.append((max_score, pname, version, sorted(cves)))

    rows.sort(key=lambda r: (-r[0], r[1], r[2]))
    total_cves = sum(len(r[3]) for r in rows)

    lines = [
        f"`vulnix -C /run/current-system` found **{total_cves}** unwhitelisted CVE(s) across **{len(rows)}** derivation(s).",
        "",
        "| Package | Version | Max CVSS | CVEs |",
        "| --- | --- | --- | --- |",
    ]
    for max_score, pname, version, cves in rows[:100]:
        score_str = f"{max_score:.1f}" if max_score > 0 else "—"
        cve_links = ", ".join(
            f"[{c}](https://nvd.nist.gov/vuln/detail/{c})" for c in cves[:10]
        )
        if len(cves) > 10:
            cve_links += f" (+{len(cves) - 10} more)"
        lines.append(f"| `{pname}` | `{version}` | {score_str} | {cve_links} |")
    if len(rows) > 100:
        lines.append(f"\n_... and {len(rows) - 100} more derivations._")

    wl_rows = load_whitelist_entries(whitelist_path)
    if wl_rows:
        lines.extend(
            [
                "",
                f"<details><summary>Current whitelist ({len(wl_rows)} entries)</summary>",
                "",
                "| Package | CVEs | Until | Reason |",
                "| --- | --- | --- | --- |",
            ]
        )
        for pkg, cves, until, comment in wl_rows:
            lines.append(f"| `{pkg}` | {cves} | `{until}` | {comment} |")
        lines.extend(["", "</details>"])

    lines.extend(
        [
            "",
            "### Managing the whitelist",
            "",
            "Comment on this issue (one command per line; multiple lines supported):",
            "- **Add / update:** `/whitelist <pkg> [CVE-YYYY-NNNNN ...] [until=YYYY-MM-DD] -- <reason>`",
            "  - Omit CVEs to whitelist all CVEs for `<pkg>`. `until` defaults to 180 days from today.",
            "  - Examples: `/whitelist ffmpeg -- trusted media only` or `/whitelist cups CVE-2026-107885 -- cupsd not running`",
            "- **Remove:** `/unwhitelist <pkg> [CVE-YYYY-NNNNN ...]`",
            "  - Omit CVEs to remove the entire `<pkg>` entry, or list specific CVE IDs to remove only those.",
            "  - Examples: `/unwhitelist ffmpeg` or `/unwhitelist cups CVE-2026-107885`",
        ]
    )
    return "\n".join(lines)


def find_existing_issue(api_url: str, repo: str, token: str) -> dict | None:
    qs = urllib.parse.urlencode({"state": "open", "type": "issues", "limit": 50})
    issues = forgejo_request(api_url, f"repos/{repo}/issues?{qs}", token)
    if not isinstance(issues, list):
        return None
    for issue in issues:
        if isinstance(issue, dict) and issue.get("title") == ISSUE_TITLE:
            return issue
    return None


def main() -> None:
    api_url = os.environ.get("FORGEJO_API_URL", "https://git.steenblik.ch/api/v1")
    repo = os.environ.get("FORGEJO_REPO", "jblik/nixos-server")
    whitelist_path = os.environ.get("VULNIX_WHITELIST")
    token_file = os.environ.get("FORGEJO_TOKEN_FILE")
    if not token_file:
        creds = os.environ.get("CREDENTIALS_DIRECTORY", "")
        token_file = str(Path(creds) / "forgejo-token") if creds else ""
    token = Path(token_file).read_text().strip()

    findings = [f for f in run_vulnix(whitelist_path) if f.get("affected_by")]
    existing = find_existing_issue(api_url, repo, token)

    if not findings:
        if existing is not None:
            idx = existing["number"]
            forgejo_request(
                api_url,
                f"repos/{repo}/issues/{idx}/comments",
                token,
                method="POST",
                payload={"body": "All active vulnix CVEs have been resolved or whitelisted."},
            )
            forgejo_request(
                api_url,
                f"repos/{repo}/issues/{idx}",
                token,
                method="PATCH",
                payload={"state": "closed"},
            )
            print(f"Closed issue #{idx} (0 active CVEs).")
        else:
            print("No active CVEs found.")
        return

    body = format_issue_body(findings, whitelist_path)
    if existing is None:
        created = forgejo_request(
            api_url,
            f"repos/{repo}/issues",
            token,
            method="POST",
            payload={"title": ISSUE_TITLE, "body": body},
        )
        num = created.get("number") if isinstance(created, dict) else "?"
        print(f"Created issue #{num} with {len(findings)} affected derivation(s).")
    elif (existing.get("body") or "").strip() != body.strip():
        idx = existing["number"]
        forgejo_request(
            api_url,
            f"repos/{repo}/issues/{idx}",
            token,
            method="PATCH",
            payload={"body": body},
        )
        print(f"Updated issue #{idx} with {len(findings)} affected derivation(s).")
    else:
        print(f"Issue #{existing['number']} is already up to date.")


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(f"vulnix-scan failed: {exc}", file=sys.stderr)
        sys.exit(1)
