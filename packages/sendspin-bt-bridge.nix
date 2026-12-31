{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  nodejs_22,
  python3Packages,
  gobject-introspection,
  gst_all_1,
  wrapGAppsNoGuiHook,
}:
let
  pname = "sendspin-bt-bridge";
  version = "3.5.1";

  src = fetchFromGitHub {
    owner = "trudenboy";
    repo = "sendspin-bt-bridge";
    tag = "v${version}";
    # GitHub's release archive excludes the upstream tests.
    forceFetchGit = true;
    hash = "sha256-LcZquHwS06JczFQdn5Epw9tCsORm7rV+Gm6+KFpaFwk=";
  };

  ui = buildNpmPackage {
    pname = "${pname}-ui";
    inherit version src;
    sourceRoot = "${src.name}/ui";
    npmDepsHash = "sha256-F+2aSosFb0KfceGnlGArKwfGRfnVCmWdtdZAnDSSkm0=";
    nodejs = nodejs_22;

    installPhase = ''
      runHook preInstall
      cp -r dist $out
      runHook postInstall
    '';
  };
in
python3Packages.buildPythonApplication rec {
  inherit pname version src;
  pyproject = true;

  build-system = [ python3Packages.hatchling ];
  nativeBuildInputs = [
    gobject-introspection
    wrapGAppsNoGuiHook
  ];
  buildInputs = with gst_all_1; [
    gstreamer
    gst-plugins-base
    gst-plugins-good
  ];
  dependencies = with python3Packages; [
    aiohttp
    aiomqtt
    aiosendspin
    av
    bluetooth-auto-recovery
    btsocket
    cryptography
    dbus-fast
    fastapi
    itsdangerous
    mcp
    meteorjson
    meteorjson-orjson
    music-assistant-client
    numpy
    pillow
    pulsectl-asyncio
    pygments
    pygobject3
    pyjwt
    python-multipart
    requests
    uvicorn
    websockets
    zeroconf
  ];
  pythonRelaxDeps = [
    "aiohttp"
    "cryptography"
    "dbus-fast"
    "fastapi"
    "meteorjson-orjson"
    "music-assistant-client"
    "numpy"
    "pillow"
    "pygments"
    "PyJWT"
    "python-multipart"
    "requests"
    "websockets"
    "zeroconf"
  ];

  postPatch = ''
    cp -r ${ui} src/sendspin_bridge/spa
    cat >> pyproject.toml <<'EOF'
    [project.scripts]
    sendspin-bt-bridge = "sendspin_bridge.__main__:main"
    EOF
  '';

  dontWrapGApps = true;
  preFixup = ''
    makeWrapperArgs+=("''${gappsWrapperArgs[@]}")
    # The daemon and restart helpers use sys.executable, bypassing the entry-point wrapper.
    makeWrapperArgs+=(--prefix PYTHONPATH : "$out/${python3Packages.python.sitePackages}:${python3Packages.makePythonPath dependencies}")
  '';

  nativeCheckInputs = with python3Packages; [
    pytestCheckHook
    pytest-asyncio
    pytest-timeout
  ];
  pytestFlags = [
    "-o"
    "addopts="
    "tests/unit/config/test_config_store.py"
    "tests/unit/bridge/test_sendspin_client_runtime.py"
  ];
  preCheck = ''
    export CONFIG_DIR="$TMPDIR/sendspin-config"
  '';
  postCheck = ''
    python scripts/check_sendspin_compat.py --expect-aiosendspin 14.0.0
  '';

  pythonImportsCheck = [
    "sendspin_bridge.bridge.client"
    "sendspin_bridge.api.app"
  ];

  meta = {
    description = "Bridge Music Assistant Sendspin audio to Bluetooth speakers";
    homepage = "https://github.com/trudenboy/sendspin-bt-bridge";
    license = lib.licenses.mit;
    mainProgram = "sendspin-bt-bridge";
    platforms = lib.platforms.linux;
  };
}
