# Native applications from their own nixpkgs inputs. `nix eval .#versions`
# compares their versions with the system's nixpkgs; README.md covers updates.
{ applicationPkgs }:
final: prev: {
  plex = applicationPkgs.plex.plex;
  bazarr = applicationPkgs.bazarr.bazarr;
  sonarr = applicationPkgs.sonarr.sonarr;
  radarr = applicationPkgs.radarr.radarr;
  prowlarr = applicationPkgs.prowlarr.prowlarr;
  flaresolverr = applicationPkgs.flaresolverr.flaresolverr;
  qbittorrent-nox = applicationPkgs.qbittorrent.qbittorrent-nox;
  sabnzbd = applicationPkgs.sabnzbd.sabnzbd;
  forgejo-lts = applicationPkgs.forgejo.forgejo-lts;
  forgejo-runner = applicationPkgs.forgejo-runner.forgejo-runner;
  microbin = applicationPkgs.microbin.microbin;
  coolercontrol = applicationPkgs.coolercontrol.coolercontrol;
  prometheus-node-exporter = applicationPkgs.node-exporter.prometheus-node-exporter;
  prometheus = applicationPkgs.prometheus.prometheus;
  prometheus-alertmanager = applicationPkgs.alertmanager.prometheus-alertmanager;
  grafana = applicationPkgs.grafana.grafana;
  tailscale = applicationPkgs.tailscale.tailscale;
  ollama-cuda = applicationPkgs.ollama.ollama-cuda;
  open-webui = applicationPkgs.open-webui.open-webui;
  tika = applicationPkgs.paperless.tika;
  gotenberg = applicationPkgs.paperless.gotenberg;
  postgresql_17 = applicationPkgs.postgresql.postgresql_17;
  redis = applicationPkgs.redis.redis;
  nginxStable = applicationPkgs.nginx.nginxStable;
  cloudflare-dyndns = applicationPkgs.cloudflare-dyndns.cloudflare-dyndns;
  ookla-speedtest = applicationPkgs.speedtest.ookla-speedtest;
  home-assistant =
    (applicationPkgs.home-assistant.home-assistant.override {
      packageOverrides = self: prev: {
        aiohasupervisor = prev.aiohasupervisor.overridePythonAttrs (_: rec {
          version = "0.11.0";
          src = applicationPkgs.home-assistant.fetchFromGitHub {
            owner = "home-assistant-libs";
            repo = "python-supervisor-client";
            tag = version;
            hash = "sha256-mmKmqwH2RIS8hZHGc7VxIRZ8ZV9aRrJ1h8UZlvDfNPk=";
          };
          postPatch = ''
            substituteInPlace pyproject.toml \
              --replace-fail "setuptools>=68.0,<84.3" "setuptools"
          '';
        });
        caldav = prev.caldav.overridePythonAttrs (old: {
          # The upstream suite took over eight minutes on the server.
          doCheck = false;
          # iCloud's HTTP/3 connections time out after sitting idle.
          postPatch = (old.postPatch or "") + ''
            substituteInPlace caldav/davclient.py \
              --replace-fail 'requests.Session(multiplexed=multiplexed)' \
                'requests.Session(multiplexed=multiplexed, disable_http3=True)'
          '';
        });
        hap-python = prev.hap-python.overridePythonAttrs (old: rec {
          version = "5.2.0";
          src = applicationPkgs.home-assistant.fetchFromGitHub {
            owner = "ikalchev";
            repo = "HAP-python";
            tag = "v${version}";
            hash = "sha256-ZCsiTps8fjVGV4tRUIN4Ue+opB4B0mRgvmvmm1CzOHQ=";
          };
          dependencies = (old.dependencies or [ ]) ++ [ self.pylibsrtp ];
          optional-dependencies = (old.optional-dependencies or { }) // {
            Talkback = [ ];
            WebRTC = [
              self.ifaddr
              self.pyopenssl
            ];
          };
        });
        hass-nabucasa = prev.hass-nabucasa.overridePythonAttrs (old: rec {
          version = "2.9.1";
          src = applicationPkgs.home-assistant.fetchFromGitHub {
            owner = "nabucasa";
            repo = "hass-nabucasa";
            tag = version;
            hash = "sha256-r6p63Mvv5GQHHIFcJA6V5QlqNKnbaHZUT/yNh9fu7d4=";
          };
          dependencies = (old.dependencies or [ ]) ++ [ self.requests ];
          disabledTests = (old.disabledTests or [ ]) ++ [
            "test_upload_exceptions_while_uploading"
          ];
        });
        hassil = prev.hassil.overridePythonAttrs (_: rec {
          version = "3.13.1";
          src = applicationPkgs.home-assistant.fetchFromGitHub {
            owner = "OHF-Voice";
            repo = "hassil";
            tag = "v${version}";
            hash = "sha256-WRyd89PQEAit2H169jcXBwi9WBIyZyODpRkoL+HLVf8=";
          };
        });
        home-assistant-frontend = prev.home-assistant-frontend.overridePythonAttrs (_: rec {
          version = "20261125.5";
          src = prev.fetchPypi {
            format = "wheel";
            pname = "home_assistant_frontend";
            inherit version;
            dist = "py3";
            python = "py3";
            hash = "sha256-qSawQxjYoIaoaJL2ymm4Hg2MrXDyQIzuszA76GttG3Q=";
          };
        });
        home-assistant-intents = prev.home-assistant-intents.overridePythonAttrs (_: rec {
          version = "2026.12.1";
          src = applicationPkgs.home-assistant.fetchFromGitHub {
            owner = "home-assistant";
            repo = "intents-package";
            tag = version;
            fetchSubmodules = true;
            hash = "sha256-l/7ADcNtjytbF7kLrBjAR4Wn6cI/8XNQ5v8bPRn6JMw=";
          };
        });
        niquests = prev.niquests.overridePythonAttrs (old: {
          # The proxy test resolves an external hostname inside the network sandbox.
          disabledTests = (old.disabledTests or [ ]) ++ [ "test_use_proxy_from_environment" ];
        });
        unicode-rbnf = prev.unicode-rbnf.overridePythonAttrs (_: rec {
          version = "2.5.2";
          src = applicationPkgs.home-assistant.fetchFromGitHub {
            owner = "rhasspy";
            repo = "unicode-rbnf";
            tag = "v${version}";
            hash = "sha256-cOtsZv4AotnZLUrWMVjUjDkXiqzk5x5yyYQpqjLcbT0=";
          };
        });
      };
    }).overrideAttrs
      (old: rec {
        version = "2026.12.2";
        src = applicationPkgs.home-assistant.fetchFromGitHub {
          owner = "home-assistant";
          repo = "core";
          tag = version;
          hash = "sha256-UjdTBNb6KIELFHvDXJpu2EZuXNJU+Q3036s6MO2KBGM=";
        };
        sdist = applicationPkgs.home-assistant.python314Packages.fetchPypi {
          inherit (old) pname;
          inherit version;
          hash = "sha256-njEyEe2n9sUbglUNEyoiVW3rQQ23y55XJ6c2Kijf5Rc=";
        };
        # meteorjson is not yet in nixos-26.11; HA still imports orjson directly.
        pythonRemoveDeps = (old.pythonRemoveDeps or [ ]) ++ [
          "meteorjson"
          "meteorjson-orjson"
        ];
        patches =
          builtins.filter (
            p:
            !(builtins.elem (p.name or "") [
              "aiobotocore-3.10-compat.patch"
              "anthropic-translation-entry_name.patch"
              "lamarzocco-translation_name.patch"
            ])
          ) (old.patches or [ ])
          ++ [ ./modules/services/home-assistant/transport.patch ];
        postPatch = (old.postPatch or "") + ''
          cp ${./modules/services/home-assistant/transport.py} homeassistant/components/swiss_public_transport/transport.py
        '';
        meta = old.meta // {
          changelog = "https://github.com/home-assistant/core/releases/tag/${version}";
        };
      });
  home-assistant-custom-components =
    applicationPkgs.home-assistant.home-assistant-custom-components.extend
      (
        _: _: {
          ha-zyxel = applicationPkgs.home-assistant.callPackage ./packages/ha-zyxel.nix { };
          meteoswiss = applicationPkgs.home-assistant.callPackage ./packages/meteoswiss.nix { };
          vzug = applicationPkgs.home-assistant.callPackage ./packages/vzug.nix {
            inherit (applicationPkgs.home-assistant.home-assistant.python3Packages) json-repair;
          };
        }
      );
  home-assistant-custom-lovelace-modules =
    applicationPkgs.home-assistant.home-assistant-custom-lovelace-modules.extend
      (
        _: _: {
          mass-player-card = final.callPackage ./packages/mass-player-card.nix { };
          meteoswiss-card = final.callPackage ./packages/meteoswiss-card.nix { };
        }
      );
  python-matter-server =
    applicationPkgs.matter-server.python-matter-server.overridePythonAttrs
      (old: {
        # cryptography >= 50 rejects DCL PAA certs with NULL ECDSA signature_alg params, crashing startup.
        postPatch = (old.postPatch or "") + ''
          substituteInPlace matter_server/server/helpers/paa_certificates.py \
            --replace-fail '        cert = x509.load_pem_x509_certificate(pem_certificate.encode())' \
              '        try:
                      cert = x509.load_pem_x509_certificate(pem_certificate.encode())
                  except ValueError as err:
                      LOGGER.warning("Skipping %r, failed to parse certificate: %s", subject, err)
                      return False'
        '';
      });
  music-assistant = applicationPkgs.music-assistant.music-assistant;
  airplay-cli = applicationPkgs.music-assistant.airplay-cli;
  go-librespot = applicationPkgs.music-assistant.go-librespot;
  sendspin-bt-bridge = applicationPkgs.sendspin.callPackage ./packages/sendspin-bt-bridge.nix { };

  tdarr = applicationPkgs.tdarr.tdarr;

  immich = applicationPkgs.immich.immich;

  # Until https://github.com/run-llama/llama_index/pull/22468 lands, per-call think is dropped.
  paperless-ngx = applicationPkgs.paperless.paperless-ngx.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./modules/services/paperless/workflow_ai.patch ];
    disabledTests = (old.disabledTests or [ ]) ++ [
      # Took 225 seconds on the server; embeddings use Ollama, not Hugging Face.
      "test_get_embedding_model_huggingface"
    ];
    postPatch = (old.postPatch or "") + ''
      cp ${./modules/services/paperless/custom_fields.py} src/documents/workflows/custom_fields.py
      substituteInPlace src/documents/tasks.py \
        --replace-fail 'from documents import sanity_checker' 'from documents import sanity_checker
      from documents.workflows.custom_fields import populate_document_fields' \
        --replace-fail '    if not apply_ai_suggestions_to_document(action, document):' '    updated_fields = apply_ai_suggestions_to_document(action, document)
          transaction.on_commit(lambda: populate_document_fields.delay(document_id))
          if not updated_fields:'
    '';
  });
}
