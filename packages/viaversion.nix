{
  lib,
  stdenvNoCC,
  fetchurl,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "viaversion";
  version = "5.13.2";

  src = fetchurl {
    url = "https://github.com/ViaVersion/ViaVersion/releases/download/${finalAttrs.version}/ViaVersion-${finalAttrs.version}.jar";
    hash = "sha256-iScvk2vCJIoDKaNZYvHY71bOD7TxurID7LYUVQL03AA=";
  };

  dontUnpack = true;
  installPhase = ''
    runHook preInstall

    install -Dm444 $src $out/share/java/viaversion.jar

    runHook postInstall
  '';

  meta = {
    description = "Allow newer Minecraft Java clients to connect to older servers";
    homepage = "https://github.com/ViaVersion/ViaVersion";
    license = lib.licenses.gpl3Only;
    sourceProvenance = [ lib.sourceTypes.binaryBytecode ];
    platforms = lib.platforms.all;
  };
})
