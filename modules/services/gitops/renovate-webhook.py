import hashlib
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import subprocess
import threading
import time

MAX_BODY_BYTES = 1024 * 1024
DEBOUNCE_SECONDS = 5.0
REPO = "jblik/nixos-server"


class RenovateScheduler:
    def __init__(self) -> None:
        self._cond = threading.Condition()
        self._pending = False
        self._deadline = 0.0
        self._reason = ""
        self._thread = threading.Thread(target=self._run, daemon=True)
        self._thread.start()

    def schedule(self, reason: str) -> None:
        with self._cond:
            self._pending = True
            self._deadline = time.monotonic() + DEBOUNCE_SECONDS
            self._reason = reason
            self._cond.notify_all()

    def _run(self) -> None:
        while True:
            with self._cond:
                while not self._pending:
                    self._cond.wait()
                while True:
                    remaining = self._deadline - time.monotonic()
                    if remaining <= 0:
                        break
                    self._cond.wait(timeout=remaining)
                reason = self._reason
                self._pending = False

            print(f"Triggering renovate.service ({reason})", flush=True)
            result = subprocess.run(["systemctl", "start", "renovate.service"], check=False)
            print(f"renovate.service exited with status {result.returncode}", flush=True)


def verify_signature(secret: bytes, body: bytes, headers) -> bool:
    sig = headers.get("X-Forgejo-Signature")
    if not sig:
        hub_sig = headers.get("X-Hub-Signature-256", "")
        if hub_sig.startswith("sha256="):
            sig = hub_sig.removeprefix("sha256=")
    if not sig:
        return False
    expected = hmac.new(secret, body, hashlib.sha256).hexdigest()
    return hmac.compare_digest(sig, expected)


def should_trigger(event: str, payload: dict) -> str | None:
    if payload.get("repository", {}).get("full_name") != REPO:
        return None

    sender = payload.get("sender", {}).get("login", "")

    if event == "push":
        if payload.get("ref") == "refs/heads/master":
            return "push to master"
        return None

    if event == "issues":
        if sender != "renovate" and payload.get("action") == "edited":
            title = payload.get("issue", {}).get("title", "")
            if title == "Dependency Dashboard":
                return "Dependency Dashboard edited"
        return None

    if event == "pull_request":
        if sender != "renovate" and payload.get("action") == "edited":
            head_ref = payload.get("pull_request", {}).get("head", {}).get("ref", "")
            if head_ref.startswith("renovate/"):
                return f"PR edited ({head_ref})"
        return None

    return None


def make_handler(secret: bytes, scheduler: RenovateScheduler):
    class WebhookHandler(BaseHTTPRequestHandler):
        def _send_json(self, code: int, data: dict) -> None:
            raw = json.dumps(data).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def do_POST(self) -> None:
            if self.path != "/webhook":
                self._send_json(404, {"error": "not found"})
                return

            try:
                length = int(self.headers.get("Content-Length", "-1"))
            except ValueError:
                self._send_json(400, {"error": "invalid content-length"})
                return

            if length < 0 or length > MAX_BODY_BYTES:
                self._send_json(413, {"error": "payload too large"})
                return

            body = self.rfile.read(length)
            if not verify_signature(secret, body, self.headers):
                self._send_json(401, {"error": "invalid signature"})
                return

            try:
                payload = json.loads(body)
            except json.JSONDecodeError:
                self._send_json(400, {"error": "invalid json"})
                return

            event = self.headers.get("X-Forgejo-Event") or self.headers.get("X-Gitea-Event") or ""
            if event == "ping":
                self._send_json(200, {"status": "pong"})
                return

            reason = should_trigger(event, payload)
            if reason:
                scheduler.schedule(reason)
                self._send_json(202, {"status": "queued", "reason": reason})
                return

            self._send_json(200, {"status": "ignored"})

        def log_message(self, format: str, *args) -> None:
            print(f"{self.address_string()} - {format % args}", flush=True)

    return WebhookHandler


def main() -> None:
    port = int(os.environ.get("WEBHOOK_PORT", "8089"))
    creds_dir = Path(os.environ["CREDENTIALS_DIRECTORY"])
    secret = (creds_dir / "webhook-secret").read_text().strip().encode()
    scheduler = RenovateScheduler()
    server = ThreadingHTTPServer(("127.0.0.1", port), make_handler(secret, scheduler))
    print(f"Listening on 127.0.0.1:{port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
