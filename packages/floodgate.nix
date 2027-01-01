{
  lib,
  stdenvNoCC,
  fetchurl,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "floodgate";
  version = "2.2.5-143";

  src =
    let
      parts = lib.splitString "-" finalAttrs.version;
      projectVersion = builtins.elemAt parts 0;
      build = builtins.elemAt parts 1;
    in
    fetchurl {
      url = "https://download.geysermc.org/v2/projects/floodgate/versions/${projectVersion}/builds/${build}/downloads/spigot";
      hash = "sha256-E54s9/vlzFjyUzwfxWA5XL8bfNMEZnxrGVN+FIbGKPE=";
    };

  dontUnpack = true;
  installPhase = ''
    runHook preInstall

    install -Dm444 $src $out/share/java/floodgate.jar

    runHook postInstall
  '';

  meta = {
    description = "Geyser account authentication for Minecraft Bedrock players";
    homepage = "https://github.com/GeyserMC/Floodgate";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryBytecode ];
    platforms = lib.platforms.all;
  };
})
