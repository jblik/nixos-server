{
  lib,
  stdenvNoCC,
  fetchurl,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "geyser-extras";
  version = "2.0.0-BETA-11";

  src = fetchurl {
    url = "https://github.com/GeyserExtras/GeyserExtras/releases/download/${finalAttrs.version}/GeyserExtras-Extension.jar";
    hash = "sha256-sdQy3gnATRo+rgQYDkTaXC6NUyHYdbfVB3m14Ta0gME=";
  };

  dontUnpack = true;
  installPhase = ''
    runHook preInstall

    install -Dm444 $src $out/share/java/geyser-extras.jar

    runHook postInstall
  '';

  meta = {
    description = "Bedrock gameplay parity extension for Geyser";
    homepage = "https://github.com/GeyserExtras/GeyserExtras";
    license = lib.licenses.mit;
    sourceProvenance = [ lib.sourceTypes.binaryBytecode ];
    platforms = lib.platforms.all;
  };
})
