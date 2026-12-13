from __future__ import annotations

import argparse
from datetime import date, timedelta
import json
from pathlib import Path
import re
import sys

try:
    import tomllib
except ImportError:  # Python < 3.11
    tomllib = None  # type: ignore[assignment]

HEADER = """# Vulnix CVE whitelist for nixos-server.
#
# Every entry should include a `comment` explaining why it is ignored and an
# `until` date ("YYYY-MM-DD") so exceptions are re-evaluated periodically.
"""

PKG_RE = re.compile(r"^[A-Za-z0-9_.+-]+$")
CVE_RE = re.compile(r"^CVE-\d{4}-\d{4,}$", re.IGNORECASE)
UNTIL_RE = re.compile(r"^until=(\d{4}-\d{2}-\d{2})$", re.IGNORECASE)
SECTION_RE = re.compile(r'^\[(?:"([^"]+)"|([A-Za-z0-9_.*-]+))\]\s*$')


def default_until() -> str:
    return (date.today() + timedelta(days=180)).isoformat()


def parse_commands(text: str) -> list[dict]:
    commands: list[dict] = []
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if line.startswith("/unwhitelist "):
            rest = line[len("/unwhitelist ") :].strip()
            tokens = rest.split()
            if not tokens:
                continue
            pkg = tokens[0]
            if not PKG_RE.match(pkg):
                raise ValueError(f"Invalid package name: {pkg!r}")
            cves: list[str] = []
            for tok in tokens[1:]:
                if not CVE_RE.match(tok):
                    raise ValueError(f"Invalid CVE ID in /unwhitelist: {tok!r}")
                cves.append(tok.upper())
            commands.append({"action": "remove", "pkg": pkg, "cves": sorted(set(cves))})
            continue

        if not line.startswith("/whitelist "):
            continue
        rest = line[len("/whitelist ") :].strip()
        if not rest:
            continue

        reason = ""
        if " -- " in rest:
            left, reason = rest.split(" -- ", 1)
            reason = reason.strip()
        else:
            left = rest

        tokens = left.split()
        if not tokens:
            continue

        pkg = tokens[0]
        if not PKG_RE.match(pkg):
            raise ValueError(f"Invalid package name: {pkg!r}")

        cves = []
        until = default_until()
        reason_parts: list[str] = []

        for tok in tokens[1:]:
            if not reason_parts:
                if CVE_RE.match(tok):
                    cves.append(tok.upper())
                    continue
                m = UNTIL_RE.match(tok)
                if m:
                    date.fromisoformat(m.group(1))
                    until = m.group(1)
                    continue
            reason_parts.append(tok)

        if not reason and reason_parts:
            reason = " ".join(reason_parts)
        if not reason:
            reason = "Whitelisted via Forgejo issue comment"

        commands.append(
            {
                "action": "add",
                "pkg": pkg,
                "cves": sorted(set(cves)),
                "until": until,
                "comment": reason,
            }
        )
    return commands


def parse_whitelist(content: str) -> dict[str, dict]:
    if tomllib is not None:
        raw = tomllib.loads(content)
        entries: dict[str, dict] = {}
        for key, val in raw.items():
            if not isinstance(val, dict):
                continue
            cve_val = val.get("cve")
            if isinstance(cve_val, list):
                cves = [str(c) for c in cve_val]
            elif isinstance(cve_val, str):
                cves = [cve_val]
            else:
                cves = []
            comment_val = val.get("comment", "")
            if isinstance(comment_val, list):
                comment = "; ".join(str(c) for c in comment_val)
            else:
                comment = str(comment_val)
            until_val = val.get("until", "")
            entries[key] = {
                "cve": cves,
                "until": str(until_val) if until_val else "",
                "comment": comment,
            }
        return entries

    # Minimal fallback parser for Python < 3.11 local checks.
    entries = {}
    current: str | None = None
    in_cve_list = False
    for raw_line in content.splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        m = SECTION_RE.match(line)
        if m:
            current = m.group(1) or m.group(2)
            entries[current] = {"cve": [], "until": "", "comment": ""}
            in_cve_list = False
            continue
        if current is None:
            continue
        if in_cve_list:
            entries[current]["cve"].extend(re.findall(r'"([^"]+)"', line))
            if "]" in line:
                in_cve_list = False
            continue
        if line.startswith("cve"):
            entries[current]["cve"].extend(re.findall(r'"([^"]+)"', line))
            if "[" in line and "]" not in line:
                in_cve_list = True
        elif line.startswith("until"):
            m2 = re.search(r'"([^"]+)"', line)
            if m2:
                entries[current]["until"] = m2.group(1)
        elif line.startswith("comment"):
            m2 = re.search(r'"((?:\\.|[^"\\])*)"', line)
            if m2:
                entries[current]["comment"] = json.loads(f'"{m2.group(1)}"')
    return entries


def format_whitelist(entries: dict[str, dict]) -> str:
    blocks = [HEADER.rstrip()]
    for key, entry in entries.items():
        lines = [f"[{json.dumps(key)}]"]
        cves = sorted(set(entry.get("cve") or []))
        if cves:
            if len(cves) <= 3:
                joined = ", ".join(json.dumps(c) for c in cves)
                lines.append(f"cve = [{joined}]")
            else:
                lines.append("cve = [")
                for c in cves:
                    lines.append(f"  {json.dumps(c)},")
                lines.append("]")
        until = entry.get("until") or default_until()
        lines.append(f"until = {json.dumps(until)}")
        comment = entry.get("comment") or ""
        if comment:
            lines.append(f"comment = {json.dumps(comment)}")
        blocks.append("\n".join(lines))
    return "\n\n".join(blocks) + "\n"


def apply_commands(entries: dict[str, dict], commands: list[dict]) -> list[str]:
    applied: list[str] = []
    for cmd in commands:
        pkg = cmd["pkg"]
        if cmd["action"] == "remove":
            if pkg not in entries:
                applied.append(f"`{pkg}` was not in the whitelist.")
                continue
            rm_cves = cmd["cves"]
            if not rm_cves:
                del entries[pkg]
                applied.append(f"Removed `{pkg}` from whitelist.")
                continue
            existing_cves = entries[pkg].get("cve") or []
            if not existing_cves:
                raise ValueError(
                    f"`{pkg}` whitelists all CVEs; use `/unwhitelist {pkg}` to remove the entry."
                )
            remaining = [c for c in existing_cves if c not in set(rm_cves)]
            if remaining:
                entries[pkg]["cve"] = remaining
                applied.append(f"Removed {', '.join(rm_cves)} from `{pkg}`.")
            else:
                del entries[pkg]
                applied.append(f"Removed `{pkg}` from whitelist (no CVEs remaining).")
            continue

        new_cves = cmd["cves"]
        until = cmd["until"]
        comment = cmd["comment"]

        if pkg in entries:
            existing = entries[pkg]
            if new_cves:
                if existing["cve"]:
                    merged_cves = sorted(set(existing["cve"]) | set(new_cves))
                    existing["cve"] = merged_cves
                # If existing already whitelists all CVEs (empty list), keep it that way.
            else:
                existing["cve"] = []
            if not existing["until"] or until > existing["until"]:
                existing["until"] = until
            if comment and comment not in (existing["comment"] or ""):
                existing["comment"] = (
                    f"{existing['comment']}; {comment}" if existing["comment"] else comment
                )
        else:
            entries[pkg] = {
                "cve": list(new_cves),
                "until": until,
                "comment": comment,
            }

        scope = ", ".join(new_cves) if new_cves else "all CVEs"
        applied.append(f"Whitelisted `{pkg}` ({scope}, until `{until}`): {comment}")
    return applied


def main() -> int:
    parser = argparse.ArgumentParser(description="Apply /whitelist commands to vulnix-whitelist.toml")
    parser.add_argument("--whitelist", default="vulnix-whitelist.toml")
    parser.add_argument("--comment", required=True, help="Full issue comment body")
    args = parser.parse_args()

    commands = parse_commands(args.comment)
    if not commands:
        print("No valid /whitelist or /unwhitelist commands found in comment.", file=sys.stderr)
        return 1

    path = Path(args.whitelist)
    content = path.read_text(encoding="utf-8") if path.is_file() else ""
    entries = parse_whitelist(content)
    applied = apply_commands(entries, commands)
    rendered = format_whitelist(entries)

    if tomllib is not None:
        tomllib.loads(rendered)

    path.write_text(rendered, encoding="utf-8")
    for line in applied:
        print(line)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f"Error: {exc}", file=sys.stderr)
        raise SystemExit(1)
