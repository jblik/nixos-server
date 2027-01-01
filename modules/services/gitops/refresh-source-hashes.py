import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def main():
    name = sys.argv[1]
    if name.startswith("grafana-"):
        dashboard_id = name.removeprefix("grafana-")
        path = Path("modules/services/monitoring/grafana.nix")
        content = path.read_text()
        pattern = rf'(communityDashboard "[^"]+" {dashboard_id} )(\d+)(\s+)"sha256-[^"]+"'
        match = re.search(pattern, content)
        url = f"https://grafana.com/api/dashboards/{dashboard_id}/revisions/{match[2]}/download"
        result = json.loads(run("nix", "store", "prefetch-file", "--json", url))
        content = re.sub(pattern, lambda m: f'{m[1]}{m[2]}{m[3]}"{result["hash"]}"', content)
        path.write_text(content)
        return

    attributes = {
        "floodgate": "floodgate",
        "geyser": "geyser",
        "geyser-extras": "geyser-extras",
        "ha-zyxel": "home-assistant-custom-components.ha-zyxel",
        "mass-player-card": "home-assistant-custom-lovelace-modules.mass-player-card",
        "meteoswiss-card": "home-assistant-custom-lovelace-modules.meteoswiss-card",
        "meteoswiss": "home-assistant-custom-components.meteoswiss",
        "sendspin-bt-bridge": "sendspin-bt-bridge",
        "viabackwards": "viabackwards",
        "viaversion": "viaversion",
        "vzug": "home-assistant-custom-components.vzug",
    }
    filename = f"packages/{name}.nix"
    if name == "nr7101":
        root = json.dumps(str(Path.cwd()))
        expression = f'''
          {{ system ? builtins.currentSystem }}:
          let
            flake = builtins.getFlake {root};
            pkgs = import flake.inputs.nixpkgs-home-assistant {{ inherit system; }};
          in {{ nr7101 = pkgs.python3Packages.callPackage (builtins.toPath ({root} + "/packages/nr7101.nix")) {{ }}; }}
        '''
        with tempfile.NamedTemporaryFile(mode="w", suffix=".nix") as handle:
            handle.write(expression)
            handle.flush()
            subprocess.run([
                "nix-update", "nr7101", "--file", handle.name,
                "--version=skip", "--override-filename", filename,
            ], check=True)
    else:
        subprocess.run([
            "nix-update", "--flake", f"nixosConfigurations.nixos-server.pkgs.{attributes[name]}",
            "--version=skip", "--override-filename", filename,
        ], check=True)


if __name__ == "__main__":
    main()
