{
  lib,
  stdenvNoCC,
  fetchurl,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "geyser";
  # Modrinth version ID is encoded after '+' so Renovate updates both version and CDN URL atomically.
  version = "2.13.0-b1361+JikvhG2S";

  src =
    let
      versionId = builtins.elemAt (lib.splitString "+" finalAttrs.version) 1;
    in
    fetchurl {
      url = "https://cdn.modrinth.com/data/wKkoqHrH/versions/${versionId}/Geyser-Spigot.jar";
      hash = "sha256-o7LVe6maaxo0gk3gu2eL2v4c1+pUvkwqka818XLMZpU=";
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
