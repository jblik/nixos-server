{
  lib,
  stdenvNoCC,
  fetchurl,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "mass-player-card";
  version = "2.9.1";

  src = fetchurl {
    url = "https://github.com/droans/mass-player-card/releases/download/v${finalAttrs.version}/mass-player-card.js";
    hash = "sha256-jvFLlJj06i3mDctJc1cvjRQ/jylqW62DtHL59+G76Sg=";
  };

  dontUnpack = true;
  installPhase = ''
    runHook preInstall

    install -Dm444 $src $out/mass-player-card.js

    runHook postInstall
  '';

  passthru.entrypoint = "mass-player-card.js";

  meta = {
    description = "Music Assistant player card with queue controls and media browser";
    homepage = "https://github.com/droans/mass-player-card";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
})
