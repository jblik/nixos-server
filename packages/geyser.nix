{
  lib,
  stdenvNoCC,
  fetchurl,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "geyser";
  # Modrinth version ID is encoded after '+' so Renovate updates both version and CDN URL atomically.
  version = "2.13.0-b1363+rmidHWje";

  src =
    let
      versionId = builtins.elemAt (lib.splitString "+" finalAttrs.version) 1;
    in
    fetchurl {
      url = "https://cdn.modrinth.com/data/wKkoqHrH/versions/${versionId}/Geyser-Spigot.jar";
      hash = "sha256-oOzQB5MSVOPJCSO4vVw2x0QhaO4P12kOwgWjRMs6Bfg=";
    };

  dontUnpack = true;
  installPhase = ''
    runHook preInstall

    install -Dm444 $src $out/share/java/geyser.jar

    runHook postInstall
  '';

  meta = {
    description = "Bridge allowing Minecraft Bedrock clients to join Java Edition servers";
    homepage = "https://github.com/GeyserMC/Geyser";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryBytecode ];
    platforms = lib.platforms.all;
  };
})
