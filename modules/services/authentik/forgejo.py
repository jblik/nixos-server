import os
from pathlib import Path
import subprocess
import sys
import time
from urllib.error import URLError
from urllib.request import urlopen


executable, config, discovery = sys.argv[1:]
# The server can start before its worker has reconciled the OIDC blueprint.
deadline = time.monotonic() + 240
while True:
    try:
        with urlopen(discovery, timeout=5):
            break
    except URLError:
        if time.monotonic() >= deadline:
            sys.exit("Authentik OIDC discovery is not ready")
        time.sleep(5)

command = [executable, "--config", config, "admin", "auth"]
sources = subprocess.check_output([*command, "list"], text=True)
source_id = next(
    (row[0] for line in sources.splitlines() if len(row := line.split()) > 1 and row[1] == "authentik"),
    None,
)
operation = ["update-oauth", "--id", source_id] if source_id else ["add-oauth"]
secret = (Path(os.environ["CREDENTIALS_DIRECTORY"]) / "authentik-client").read_text().strip()
result = subprocess.run(
    [
        *command,
        *operation,
        "--name", "authentik",
        "--provider", "openidConnect",
        "--key", "forgejo",
        "--secret", secret,
        "--auto-discover-url", discovery,
        "--scopes", "openid,email,profile",
        "--group-claim-name", "groups",
        "--admin-group", "authentik Admins",
    ],
)
sys.exit(result.returncode)
