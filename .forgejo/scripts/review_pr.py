import argparse
import ipaddress
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

REPO_ROOT = Path.cwd().resolve()
MAX_TOOL_ROUNDS = 10
MAX_TOOL_OUTPUT = 16_000
MAX_FETCH_BYTES = 32_000
MAX_INITIAL_DIFF = 24_000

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
1. Breaking changes, removed/renamed NixOS options, database migrations, or service config incompatibilities.
2. Security or supply-chain anomalies (unexpected source URLs, suspicious changes).
3. Whether the update is safe to merge (`mergeable`) and its risk level:
   - "low": routine patch/minor update or hash/lockfile bump with no breaking changes.
   - "medium": notable minor/feature update or flake bump with minor config/behavior notes, still safe to merge.
   - "high": major version bump, breaking changes, migration steps, or high-impact core service changes needing manual human review.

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


def run_review_agent(
    ollama_url: str,
    model: str,
    title: str,
    body: str,
    base_ref: str,
) -> dict:
    diff = truncate(run_git(["diff", f"origin/{base_ref}...HEAD"]), MAX_INITIAL_DIFF)
    user_prompt = (
        f"PR Title: {title}\n\n"
        f"NixOS System Build: PASSED (`nix build .#nixosConfigurations.nixos-server.config.system.build.toplevel --no-link`)\n\n"
        f"Renovate PR Body:\n{body or '(empty)'}\n\n"
        f"Git Diff (`origin/{base_ref}...HEAD`):\n```diff\n{diff}\n```"
    )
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


def format_review_body(review: dict) -> str:
    lines = [
        f"**Risk:** `{review['risk']}` | **Mergeable:** `{review['mergeable']}`",
        "",
        review["summary"],
    ]
    if review["concerns"]:
        lines.extend(["", "**Concerns:**"])
        lines.extend(f"- {item}" for item in review["concerns"])
    if review["mergeable"] and review["risk"] == "high":
        lines.extend(["", "_High-risk update: manual review and approval required._"])
    return "\n".join(lines)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--build-failed", metavar="LOG_FILE")
    args = parser.parse_args()

    api_url = os.environ.get("FORGEJO_API_URL", "https://git.steenblik.ch/api/v1")
    repo = os.environ["GITHUB_REPOSITORY"]
    pr_number = os.environ["PR_NUMBER"]
    token = os.environ["REVIEWER_TOKEN"]
    head_sha = os.environ.get("PR_HEAD_SHA", "")

    if args.build_failed:
        log_text = Path(args.build_failed).read_text(errors="replace")
        tail = "\n".join(log_text.splitlines()[-100:])[-8000:]
        body = (
            "NixOS system build failed (`nix build .#nixosConfigurations.nixos-server.config.system.build.toplevel --no-link`).\n\n"
            f"```\n{tail}\n```"
        )
        submit_review(api_url, repo, pr_number, token, "REQUEST_CHANGES", body, head_sha)
        return

    ollama_url = os.environ.get("OLLAMA_URL", "http://127.0.0.1:11434")
    model = os.environ.get("OLLAMA_MODEL", "qwen3.8:27b")
    title = os.environ.get("PR_TITLE", "")
    pr_body = os.environ.get("PR_BODY", "")
    base_ref = os.environ.get("PR_BASE_REF", "master")

    review = run_review_agent(ollama_url, model, title, pr_body, base_ref)
    print(json.dumps(review, indent=2))

    if not review["mergeable"]:
        event = "REQUEST_CHANGES"
    elif review["risk"] == "high":
        event = "COMMENT"
    else:
        event = "APPROVED"

    submit_review(api_url, repo, pr_number, token, event, format_review_body(review), head_sha)


if __name__ == "__main__":
    main()
