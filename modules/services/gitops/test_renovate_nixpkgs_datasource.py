import importlib.util
from pathlib import Path
import tempfile
import unittest

OLD_SHA = "a" * 40
NEW_SHA = "b" * 40


class NixpkgsDatasourceTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        spec = importlib.util.spec_from_file_location(
            "renovate_nixpkgs_datasource",
            Path(__file__).with_name("renovate-nixpkgs-datasource.py"),
        )
        cls.module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.module)

    def test_parse_nixpkgs_path(self):
        parse = self.module.parse_nixpkgs_path
        self.assertEqual(
            parse(f"/nixpkgs/nixos-26.11/nixpkgs-plex/{OLD_SHA}"),
            ("nixos-26.11", "nixpkgs-plex", OLD_SHA),
        )
        self.assertEqual(
            parse(f"/nixpkgs/release/26.11/unstable-immich/{OLD_SHA}"),
            ("release/26.11", "unstable-immich", OLD_SHA),
        )
        self.assertIsNone(parse(f"/nixpkgs/nixos-26.11/nixpkgs/{OLD_SHA}"))
        self.assertIsNone(parse(f"/nixpkgs/nixos-26.11/sops-nix/{OLD_SHA}"))
        self.assertIsNone(parse("/nixpkgs/nixos-26.11/nixpkgs-plex/notasha"))
        self.assertIsNone(parse(f"/nixpkgs/../nixos-26.11/nixpkgs-plex/{OLD_SHA}"))
        self.assertIsNone(parse(f"/other/nixos-26.11/nixpkgs-plex/{OLD_SHA}"))

    def test_skips_when_version_unchanged(self):
        eval_calls = []

        def fake_eval(sha, suffixes):
            eval_calls.append((sha, list(suffixes)))
            return {s: ["1.0.0"] for s in suffixes}

        ds = self.module.NixpkgsDatasource(
            resolve_fn=lambda ref: NEW_SHA,
            eval_fn=fake_eval,
        )
        result = ds.lookup("nixos-26.11", "nixpkgs-plex", OLD_SHA)
        self.assertEqual(result["releases"], [{"version": "nixos-26.11", "newDigest": OLD_SHA}])
        self.assertEqual(len(eval_calls), 2)

        # Second lookup on a different input reuses the batched SHA cache.
        result2 = ds.lookup("nixos-26.11", "nixpkgs-radarr", OLD_SHA)
        self.assertEqual(result2["releases"], [{"version": "nixos-26.11", "newDigest": OLD_SHA}])
        self.assertEqual(len(eval_calls), 2)

    def test_updates_when_version_changes(self):
        def fake_eval(sha, suffixes):
            ver = "1.0.0" if sha == OLD_SHA else "1.1.0"
            return {s: [ver] for s in suffixes}

        ds = self.module.NixpkgsDatasource(
            resolve_fn=lambda ref: NEW_SHA,
            eval_fn=fake_eval,
        )
        result = ds.lookup("nixos-26.11", "nixpkgs-plex", OLD_SHA)
        self.assertEqual(result["releases"], [{"version": "nixos-26.11", "newDigest": NEW_SHA}])

    def test_short_circuits_when_already_at_tip(self):
        eval_calls = []
        ds = self.module.NixpkgsDatasource(
            resolve_fn=lambda ref: OLD_SHA,
            eval_fn=lambda sha, suffixes: eval_calls.append(sha) or {},
        )
        result = ds.lookup("nixos-26.11", "nixpkgs-plex", OLD_SHA)
        self.assertEqual(result["releases"], [{"version": "nixos-26.11", "newDigest": OLD_SHA}])
        self.assertEqual(eval_calls, [])

    def test_fails_open_on_missing_version_or_eval_error(self):
        ds_null = self.module.NixpkgsDatasource(
            resolve_fn=lambda ref: NEW_SHA,
            eval_fn=lambda sha, suffixes: {s: [None] for s in suffixes},
        )
        res_null = ds_null.lookup("nixos-26.11", "nixpkgs-plex", OLD_SHA)
        self.assertEqual(res_null["releases"], [{"version": "nixos-26.11", "newDigest": NEW_SHA}])

        def failing_eval(sha, suffixes):
            raise RuntimeError("boom")

        ds_err = self.module.NixpkgsDatasource(
            resolve_fn=lambda ref: NEW_SHA,
            eval_fn=failing_eval,
        )
        res_err = ds_err.lookup("nixos-26.11", "nixpkgs-plex", OLD_SHA)
        self.assertEqual(res_err["releases"], [{"version": "nixos-26.11", "newDigest": NEW_SHA}])

    def test_disk_cache_persists_across_instances(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache_dir = Path(tmp)
            eval_calls = []

            def fake_eval(sha, suffixes):
                eval_calls.append(sha)
                return {s: ["2.0.0"] for s in suffixes}

            ds1 = self.module.NixpkgsDatasource(
                cache_dir=cache_dir,
                resolve_fn=lambda ref: NEW_SHA,
                eval_fn=fake_eval,
            )
            ds1.lookup("nixos-26.11", "nixpkgs-plex", OLD_SHA)
            self.assertEqual(len(eval_calls), 2)

            ds2 = self.module.NixpkgsDatasource(
                cache_dir=cache_dir,
                resolve_fn=lambda ref: NEW_SHA,
                eval_fn=fake_eval,
            )
            res = ds2.lookup("nixos-26.11", "nixpkgs-sonarr", OLD_SHA)
            self.assertEqual(res["releases"], [{"version": "nixos-26.11", "newDigest": OLD_SHA}])
            self.assertEqual(len(eval_calls), 2)


if __name__ == "__main__":
    unittest.main()
