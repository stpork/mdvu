import hashlib
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import tomllib
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("release_assets", Path(__file__).parents[1] / "scripts/release-assets.py")
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("set_version", ROOT / "scripts/set-version.py")
versions = importlib.util.module_from_spec(spec)
spec.loader.exec_module(versions)


class SigningTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("bash"), "Signing helpers use Bash")
    def test_ci_cannot_sign_distribution_packages(self):
        workflow = (ROOT / ".github/workflows/ci.yml").read_text()
        for marker in ("scripts/sign-macos.sh", "scripts/package-app-store.sh",
                       "MACOS_CERTIFICATE_BASE64", "ASC_PRIVATE_KEY_BASE64",
                       "scripts/release-assets.py release"):
            self.assertNotIn(marker, workflow)
        with tempfile.TemporaryDirectory() as home:
            for name in ("sign-macos.sh", "package-app-store.sh"):
                for flag in ("CI", "GITHUB_ACTIONS"):
                    with self.subTest(script=name, flag=flag):
                        result = subprocess.run(
                            ["bash", ROOT / "scripts" / name],
                            env={"PATH": os.environ["PATH"], "HOME": home, flag: "true"},
                            text=True, capture_output=True,
                        )
                        self.assertNotEqual(result.returncode, 0)
                        self.assertIn("local release Mac", result.stderr)


class VersionTests(unittest.TestCase):
    def assert_versions(self, root, expected):
        self.assertEqual((root / "version.txt").read_text().strip(), expected)
        info = plistlib.loads((root / "packaging/macos/Info.plist").read_bytes())
        self.assertEqual(info["CFBundleIdentifier"], "com.st.mdvu")
        self.assertEqual(info["CFBundleShortVersionString"], expected)
        for name in ("core", "windows"):
            manifest = tomllib.loads((root / "src" / name / "Cargo.toml").read_text())
            self.assertEqual(manifest["package"]["version"], expected)
        lock = tomllib.loads((root / "Cargo.lock").read_text())
        for name in ("mdvu-core", "mdvu-windows"):
            self.assertEqual(next(p["version"] for p in lock["package"] if p["name"] == name), expected)

    def test_windows_singleton_and_portable_manifest(self):
        manifest = (ROOT / 'packaging/winget/com.st.mdvu.yaml.template').read_text()
        self.assertIn('PackageIdentifier: com.st.mdvu\n', manifest)
        self.assertIn('ManifestType: singleton', manifest)
        self.assertEqual(manifest.count('InstallerUrl:'), 1)
        self.assertIn('VERSION_PLACEHOLDER-windows-x86_64.msi', manifest)
        self.assertIn('InstallerSha256: MSI_SHA256_PLACEHOLDER', manifest)
        scoop = json.loads((ROOT / 'packaging/scoop/mdvu.json.template').read_text())
        self.assertTrue(scoop['architecture']['64bit']['url'].endswith('VERSION_PLACEHOLDER-windows-x86_64.zip'))

    def test_current_release_versions_agree(self):
        self.assert_versions(ROOT, (ROOT / "version.txt").read_text().strip())

    def test_bump_updates_native_and_rust_metadata_without_changing_dependencies(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            files = ("version.txt", "packaging/macos/Info.plist", "src/core/Cargo.toml",
                     "src/windows/Cargo.toml", "Cargo.lock")
            for name in files:
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(ROOT / name, root / name)
            major, minor, _ = map(int, (root / "version.txt").read_text().split('.'))
            next_version = f"{major}.{minor + 1}.0"
            old_lock = tomllib.loads((root / "Cargo.lock").read_text())
            versions.set_version(root, next_version)
            self.assert_versions(root, next_version)
            new_lock = tomllib.loads((root / "Cargo.lock").read_text())
            unchanged = lambda lock: [p for p in lock["package"] if p["name"] not in ("mdvu-core", "mdvu-windows")]
            self.assertEqual(unchanged(old_lock), unchanged(new_lock))
            snapshot = {name: (root / name).read_bytes() for name in files}
            versions.set_version(root, next_version)
            self.assertEqual(snapshot, {name: (root / name).read_bytes() for name in files})
            with self.assertRaises(ValueError):
                versions.set_version(root, "invalid")
            (root / "Cargo.lock").write_text("")
            with self.assertRaisesRegex(ValueError, "both MDVu packages"):
                versions.set_version(root, "0.7.0")
            self.assertEqual(snapshot["version.txt"], (root / "version.txt").read_bytes())


class ReleaseAssetsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        for suffix in release.PACKAGES:
            name = "mdvu-0.5.0-" + suffix
            data = name.encode()
            (self.root / name).write_bytes(data)
            (self.root / (name + ".sha256")).write_text(hashlib.sha256(data).hexdigest() + "  " + name + "\n")
        self.changelog = self.root / "CHANGELOG.md"
        self.changelog.write_text("## [0.5.0]\n\nTest release.\n\n## [0.4.1]\n\nOld release.\n")

    def test_requires_all_six_formats(self):
        self.assertEqual(len(release.validate(self.root, "0.5.0")), 6)
        (self.root / "mdvu-0.5.0-windows-x86_64.msi").unlink()
        with self.assertRaisesRegex(ValueError, "Missing"):
            release.validate(self.root, "0.5.0")

    def test_rejects_corruption_and_wrong_sidecar_filename(self):
        path = self.root / "mdvu-0.5.0-macos.dmg"
        original = path.read_bytes()
        path.write_bytes(b"corrupt")
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            release.validate(self.root, "0.5.0")
        path.write_bytes(original)
        path.with_name(path.name + ".sha256").write_text(hashlib.sha256(original).hexdigest() + "  wrong.dmg")
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            release.validate(self.root, "0.5.0")

    def test_missing_package_never_creates_a_release(self):
        (self.root / "mdvu-0.5.0-windows-x86_64.zip.sha256").unlink()
        with patch.object(release.subprocess, "run") as run:
            with self.assertRaises(ValueError):
                release.publish(self.root, "0.5.0", "a" * 40, "owner/repo", self.changelog)
            run.assert_not_called()

    def test_latest_aliases_preserve_versioned_packages_and_match_checksums(self):
        original = {p.name: p.read_bytes() for p in self.root.glob("mdvu-0.5.0-*")}
        files = release.prepare_latest_aliases(self.root, "0.5.0")
        self.assertEqual(len(files), 12)
        for suffix in release.PACKAGES:
            name = "mdvu-" + suffix
            data = (self.root / name).read_bytes()
            self.assertEqual(data, original["mdvu-0.5.0-" + suffix])
            self.assertEqual((self.root / (name + ".sha256")).read_bytes(),
                             (hashlib.sha256(data).hexdigest() + "  " + name + "\n").encode("ascii"))
        self.assertEqual(original, {name: (self.root / name).read_bytes() for name in original})

    def test_corrupt_source_never_creates_latest_aliases(self):
        (self.root / "mdvu-0.5.0-windows-x86_64.zip").write_bytes(b"corrupt")
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            release.prepare_latest_aliases(self.root, "0.5.0")
        self.assertFalse((self.root / "mdvu-macos.dmg").exists())

    def test_digest_required_even_for_same_size_and_aliases(self):
        path = self.changelog
        item = {"name": path.name, "size": path.stat().st_size, "state": "uploaded"}
        for assets in ([item], [dict(item, digest='sha256:' + '0'*64)], [item, item]):
            with self.assertRaises(ValueError):
                release.verify_upload([path], assets)

    def test_incomplete_upload_stays_draft(self):
        with patch.object(release.subprocess, "run", return_value=subprocess.CompletedProcess([], 1, "")) as run, \
             patch.object(release.subprocess, "check_output", return_value=json.dumps({"assets": []})):
            with self.assertRaisesRegex(ValueError, "Incomplete upload"):
                release.publish(self.root, "0.5.0", "a" * 40, "owner/repo", self.changelog)
            self.assertTrue(any("--draft" in call.args[0] for call in run.call_args_list))
            self.assertFalse(any("--draft=false" in call.args[0] for call in run.call_args_list))

    def test_publishes_only_after_all_uploads_are_verified(self):
        def uploaded(*args, **kwargs):
            return json.dumps({"assets": [{"name": p.name, "size": p.stat().st_size, "state": "uploaded",
                                          "digest": "sha256:" + hashlib.sha256(p.read_bytes()).hexdigest()}
                                         for p in self.root.iterdir() if p.name not in {"CHANGELOG.md", "release-notes.md"}]})
        result = subprocess.CompletedProcess([], 0, '{"isDraft": true}')
        with patch.object(release.subprocess, "run", return_value=result) as run, \
             patch.object(release.subprocess, "check_output", side_effect=uploaded):
            release.publish(self.root, "0.5.0", "a" * 40, "owner/repo", self.changelog)
            commands = [call.args[0] for call in run.call_args_list]
            upload = next(c for c in commands if c[2] == "upload")
            self.assertEqual(sum("mdvu-0.5.0-" in value for value in upload), 12)
            for suffix in release.PACKAGES:
                for ending in ("", ".sha256"):
                    self.assertIn(str(self.root / ("mdvu-" + suffix + ending)), upload)
            self.assertIn("--draft=false", commands[-1])
            self.assertEqual(commands[-1][-2:], ["--repo", "owner/repo"])
            manifest = json.loads((self.root / "release-manifest.json").read_text())
            self.assertEqual(manifest["commit"], "a" * 40)
            self.assertEqual(len(manifest["packages"]), 6)

    def test_public_release_is_immutable(self):
        result = subprocess.CompletedProcess([], 0, '{"isDraft": false}')
        with patch.object(release.subprocess, "run", return_value=result) as run:
            with self.assertRaisesRegex(ValueError, "already public"):
                release.publish(self.root, "0.5.0", "a" * 40, "owner/repo", self.changelog)
            self.assertEqual(run.call_count, 1)


if __name__ == "__main__":
    unittest.main()
