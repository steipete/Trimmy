import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class PackageAppTests(unittest.TestCase):
    def test_missing_sparkle_preserves_previous_app(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            scripts = root / "Scripts"
            scripts.mkdir()
            package = scripts / "package_app.sh"
            shutil.copy(Path(__file__).resolve().parents[1] / package.name, package)
            (scripts / "patch_keyboard_shortcuts.py").touch()
            (root / "version.env").write_text("MARKETING_VERSION=1.0.0\nBUILD_NUMBER=1\n")
            products = root / "Build Products"
            products.mkdir()
            (products / "Trimmy").touch()
            (products / "TrimmyCLI").touch()
            (products / "KeyboardShortcuts_KeyboardShortcuts.bundle").mkdir()
            previous = root / "Trimmy.app" / "previous"
            previous.parent.mkdir()
            previous.touch()
            for tool in ["codesign", "xattr", "swift"]:
                stub = scripts / tool
                stub.write_text('#!/bin/sh\nif [ "$1" = build ]; then echo "$PWD/Build Products"; fi\n')
                stub.chmod(0o755)

            result = subprocess.run(
                ["bash", str(package), "debug"], capture_output=True, text=True,
                env={**os.environ, "PATH": f"{scripts}:{os.environ['PATH']}"},
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Sparkle.framework", result.stderr)
            self.assertTrue(previous.exists())
