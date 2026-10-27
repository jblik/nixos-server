import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import pwd
import sqlite3
import subprocess
import sys
import tempfile
from threading import Thread


executable, provision = sys.argv[1:]
directory = Path(tempfile.mkdtemp(prefix="forgejo-authentik-"))
os.environ["FORGEJO_WORK_DIR"] = str(directory)
os.environ["FORGEJO_CUSTOM"] = str(directory / "custom")
os.environ["CREDENTIALS_DIRECTORY"] = str(directory / "credentials")
(directory / "credentials").mkdir()
secret = directory / "credentials/authentik-client"
secret.write_text("test-only-client-secret")
config = directory / "app.ini"
database = directory / "forgejo.db"
config.write_text(f"""
RUN_USER = {pwd.getpwuid(os.getuid()).pw_name}
RUN_MODE = prod
[database]
DB_TYPE = sqlite3
PATH = {database}
[server]
OFFLINE_MODE = true
DISABLE_SSH = true
APP_DATA_PATH = {directory}/data
[repository]
ROOT = {directory}/repositories
[log]
MODE = console
LEVEL = Error
[security]
INSTALL_LOCK = true
""")

class IdentityProvider(BaseHTTPRequestHandler):
    calls = 0

    def do_GET(self):
        type(self).calls += 1
        if self.calls <= 2:
            self.send_error(503)
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps({
            "issuer": origin,
            "authorization_endpoint": origin + "/authorize",
            "token_endpoint": origin + "/token",
            "userinfo_endpoint": origin + "/userinfo",
            "jwks_uri": origin + "/jwks",
            "response_types_supported": ["code"],
            "subject_types_supported": ["public"],
            "id_token_signing_alg_values_supported": ["RS256"],
        }).encode())


with ThreadingHTTPServer(("127.0.0.1", 0), IdentityProvider) as server:
    origin = f"http://127.0.0.1:{server.server_port}"
    Thread(target=server.serve_forever, daemon=True).start()
    try:
        subprocess.run([executable, "--config", str(config), "migrate"], check=True)
        command = [sys.executable, provision, executable, str(config), origin + "/.well-known/openid-configuration"]
        subprocess.run(command, check=True)
        with sqlite3.connect(database) as connection:
            source_id, cfg = connection.execute("SELECT id, cfg FROM login_source WHERE name = 'authentik'").fetchone()
            assert "test-only-client-secret" in json.dumps(json.loads(cfg))
        secret.write_text("test-only-rotated-secret")
        subprocess.run(command, check=True)
        with sqlite3.connect(database) as connection:
            sources = connection.execute("SELECT id, cfg FROM login_source WHERE name = 'authentik'").fetchall()
            assert len(sources) == 1
            assert sources[0][0] == source_id
            assert "test-only-rotated-secret" in json.dumps(json.loads(sources[0][1]))
    finally:
        server.shutdown()
print("Forgejo OIDC provisioning, readiness, and secret rotation passed.")
