{
  lib,
  buildHomeAssistantComponent,
  fetchFromGitHub,
  home-assistant,
}:
let
  nr7101 = home-assistant.python3Packages.callPackage ./nr7101.nix { };
in
buildHomeAssistantComponent {
  owner = "zulufoxtrot";
  domain = "ha_zyxel";
  version = "0.2.8";

  src = fetchFromGitHub {
    owner = "zulufoxtrot";
    repo = "ha-zyxel";
    rev = "058e63a4c09de8cc86c877da9c45e995b46b904e";
    hash = "sha256-UtunMD3lPvDlkJmjHKzxqWL9lUJIwSZ83QEO92CatpM=";
  };

  dependencies = [
    nr7101
    home-assistant.python3Packages.async-timeout
  ];

  meta = {
    description = "Zyxel device integration for Home Assistant";
    homepage = "https://github.com/zulufoxtrot/ha-zyxel";
    license = lib.licenses.asl20;
  };
}
