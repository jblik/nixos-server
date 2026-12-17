import os
from pathlib import Path
import subprocess
import sys
import time


def main():
    state = Path(os.environ["MAINTENANCE_STATE"])
    os.environ["MAINTENANCE_ACTIVE"] = (
        "true" if os.environ["MAINTENANCE_ENABLED"] == "true"
        and state.exists() and state.read_text().strip() == "true" else "false"
    )
    command = sys.argv[1]
    deadline = time.monotonic() + 60
    while True:
        result = subprocess.run([command], capture_output=True, text=True)
        if result.returncode == 0 or time.monotonic() >= deadline:
            if result.stdout:
                sys.stdout.write(result.stdout)
            if result.stderr:
                sys.stderr.write(result.stderr)
            sys.exit(result.returncode)
        time.sleep(2)


if __name__ == "__main__":
    main()
