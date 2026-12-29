"""Use disposable tools and paths to exercise packaging and native test orchestration."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile

ROOT = Path(__file__).resolve().parents[1]


def executable(path, text):
    path.write_text("#!/bin/sh\nset -eu\n" + text)
    path.chmod(0o755)
    return path


class BuildBoundaries(unittest.TestCase):
    @unittest.skipUnless(sys.platform == "darwin", "Native macOS build")
    def test_native_core_replaces_stale_library_with_cargo_target_set(self):
        host = subprocess.check_output(["rustc", "--print", "host-tuple"], text=True).strip()
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            shutil.copy(ROOT / "Makefile", root)
            (root / "Cargo.toml").write_text(
                '[workspace]\n[package]\nname = "mdvu-core"\nversion = "0.0.0"\nedition = "2021"\n'
                '[lib]\ncrate-type = ["cdylib"]\npath = "lib.rs"\n'
            )
            source = root / "lib.rs"
            env = dict(os.environ, CARGO_NET_OFFLINE="true")
            env.pop("CARGO_BUILD_TARGET", None)
            for target, profile in [("rust-all", "debug"), ("rust-release", "release")]:
                with self.subTest(target=target):
                    library = root / "target" / profile / "libmdvu_core.dylib"
                    source.write_text('#[no_mangle] pub extern "C" fn old_core() {}\n')
                    subprocess.run(["make", target], cwd=root, env=env, check=True)
                    source.write_text('#[no_mangle] pub extern "C" fn current_core() {}\n')
                    subprocess.run(["make", target], cwd=root, env=dict(env, CARGO_BUILD_TARGET=host), check=True)
                    symbols = subprocess.check_output(["nm", "-gU", library], text=True)
                    self.assertIn("_current_core", symbols)

    @unittest.skipUnless(shutil.which("sh") and os.name == "posix", "POSIX cross-build driver")
    def test_windows_zip_uses_current_cargo_output(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "scripts").mkdir()
            for file in ("scripts/build-windows.sh", "version.txt"):
                shutil.copy(ROOT / file, root / file)
            target = "x86_64-pc-windows-msvc"
            old = root / "target" / target / "release/mdvu.exe"
            old.parent.mkdir(parents=True)
            old.write_bytes(b"stale")
            executable(root / "file", "echo PE32+")
            executable(root / "cargo", """
                dest="$CARGO_TARGET_DIR"
                while [ "$#" -gt 0 ]; do
                    if [ "$1" = --target-dir ]; then dest="$2"; fi
                    shift
                done
                mkdir -p "$dest/$CARGO_TARGET/release"
                printf current > "$dest/$CARGO_TARGET/release/mdvu.exe"
            """)
            env = dict(os.environ, PATH=f"{root}:{os.environ['PATH']}", CARGO_TARGET=target,
                       CARGO_TARGET_DIR=str(root / "alternate output"))
            subprocess.run(["sh", "scripts/build-windows.sh"], cwd=root, env=env,
                           stdout=subprocess.PIPE, check=True)
            with zipfile.ZipFile(next((root / "dist").glob("*.zip"))) as archive:
                self.assertEqual(archive.read("mdvu.exe"), b"current")

    @unittest.skipUnless(sys.platform == "darwin", "macOS runner uses libproc")
    def test_fixture_runner_owns_only_its_cache_and_rechecks_snapshot(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle = root / "fixture.app/Contents"
            (bundle / "MacOS").mkdir(parents=True)
            resources = bundle / "Resources/mdvu_mdvu.bundle"
            resources.mkdir(parents=True)
            script = resources / "toc-tree.js"
            script.write_bytes(b"first")
            binary = executable(bundle / "MacOS/fixture", """
                test ! -f "$MDVU_CACHE_DIR/old"
                mkdir -p "$MDVU_CACHE_DIR"
                touch "$MDVU_CACHE_DIR/old"
                echo '{"passed":true}' > "$MDVU_UI_RESULT_FILE"
                echo run >> "$0.runs"
                touch "$4"
            """)
            cache = root / "test-light-cache"
            cache.mkdir()
            sentinel = cache / "keep"
            sentinel.write_bytes(b"existing")
            cmd = [sys.executable, ROOT / "scripts/test-macos-system.py", binary,
                   "--fixture", "test-light.md", "--output", root, "--timer-only", "--snapshots"]
            def run():
                subprocess.run(cmd, check=True, stdout=subprocess.PIPE, timeout=15)
                return binary.with_suffix(".runs").read_text().splitlines()
            self.assertEqual(run(), ["run"])
            with self.subTest("ownership"):
                self.assertTrue(sentinel.is_file())
            cmd.append("--resume")
            self.assertEqual(run(), ["run"])
            (root / "test-light.png").unlink()
            with self.subTest("missing image"):
                self.assertEqual(run(), ["run", "run"])
                self.assertTrue((root / "test-light.png").is_file())
            script.write_bytes(b"other")
            result = subprocess.run(cmd, capture_output=True, timeout=15)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b"Cannot resume", result.stderr)
            self.assertEqual(len(json.loads((root / "results.json").read_text())["fixtures"]), 1)
