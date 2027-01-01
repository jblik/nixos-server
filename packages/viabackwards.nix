{
  lib,
  stdenvNoCC,
  fetchurl,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "viabackwards";
  version = "5.13.2";

  src = fetchurl {
    url = "https://github.com/ViaVersion/ViaBackwards/releases/download/${finalAttrs.version}/ViaBackwards-${finalAttrs.version}.jar";
    hash = "sha256-X6IFwfydLIdVO66e9vl6FRn0wXxxtUOK5YpGrA5gDcA=";
  };

  dontUnpack = true;
  installPhase = ''
    runHook preInstall

    install -Dm444 $src $out/share/java/viabackwards.jar

    runHook postInstall
  '';

  meta = {
    description = "Allow older Minecraft Java clients to connect to newer servers";
    homepage = "https://github.com/ViaVersion/ViaBackwards";
    license = lib.licenses.gpl3Only;
    sourceProvenance = [ lib.sourceTypes.binaryBytecode ];
    platforms = lib.platforms.all;
  };
})
