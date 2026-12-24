#!/usr/bin/env python3
"""Offline moonx launcher tests. moonx is mocked; no network or credentials."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
LAUNCHER = ROOT / "impl/skills/snlib-cli/scripts/snlib-cli.sh"
PACKAGE = "ruseel/snlib-cli/cmd/snlib-cli@0.3.0"


class LauncherTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="snlib skill ")
        self.addCleanup(self.tmp.cleanup)
        self.base = Path(self.tmp.name)
        self.bin = self.base / "tools"
        self.bin.mkdir()
        self.bundle = self.base / "standalone bundle"
        self.launcher = self.bundle / "scripts/snlib-cli.sh"
        self.launcher.parent.mkdir(parents=True)
        shutil.copy2(LAUNCHER, self.launcher)
        self.manifest = self.bundle / "references/moonx-package.txt"
        self.manifest.parent.mkdir()
        self.manifest.write_text(PACKAGE + "\n")
        self.log = self.base / "moonx.jsonl"
        self.tool("moonx", "#!/usr/bin/env python3\n"
                  "import json, os, sys\n"
                  "args = sys.argv[1:]\n"
                  "payload = sys.stdin.read()\n"
                  "with open(os.environ['TEST_LOG'], 'a') as f:\n"
                  "    f.write(json.dumps({'args': args, 'stdin': payload}) + '\\n')\n"
                  "print(json.dumps({'args': args, 'stdin': payload}))\n")
        self.env = dict(os.environ, PATH=str(self.bin) + os.pathsep + "/usr/bin:/bin",
                        HOME=str(self.base), TEST_LOG=str(self.log))
        for key in ("SNLIB_CLI_BINARY", "SNLIB_MOONX_PACKAGE"):
            self.env.pop(key, None)

    def tool(self, name, content):
        path = self.bin / name
        path.write_text(content)
        path.chmod(0o755)

    def run_launcher(self, *args, payload="{}"):
        return subprocess.run([str(self.launcher), *args], input=payload, text=True,
                              capture_output=True, cwd=self.base, env=self.env, timeout=10)

    def test_runs_pinned_package_and_preserves_stdin(self):
        payload = '{"user_id":"fixture","password":"dummy & + 비밀번호"}'
        result = self.run_launcher("login", payload=payload)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout),
                         {"args": [PACKAGE, "--", "login"], "stdin": payload})
        self.assertEqual(result.stderr, "")

    def test_package_override(self):
        self.env["SNLIB_MOONX_PACKAGE"] = "ruseel/snlib-cli/cmd/snlib-cli@latest"
        result = self.run_launcher("my-info")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout)["args"][0],
                         "ruseel/snlib-cli/cmd/snlib-cli@latest")

    def test_invalid_package_pin_is_rejected(self):
        for content in ("../../bad\n", "ruseel/snlib-cli; rm -rf /\n", "\n"):
            self.manifest.write_text(content)
            result = self.run_launcher("my-info")
            self.assertNotEqual(result.returncode, 0, content)
        self.assertFalse(self.log.exists())

    def test_missing_manifest_is_rejected(self):
        self.manifest.unlink()
        result = self.run_launcher("my-info")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("prepare", result.stderr)

    def test_missing_moonx_is_reported(self):
        (self.bin / "moonx").unlink()
        result = self.run_launcher("my-info")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("MoonBit", result.stderr)

    def test_binary_override_bypasses_moonx(self):
        binary = self.base / "trusted binary"
        binary.write_text("#!/usr/bin/env python3\n"
                          "import json, sys\n"
                          "print(json.dumps({'args': sys.argv[1:], 'stdin': sys.stdin.read()}))\n")
        binary.chmod(0o755)
        self.env["SNLIB_CLI_BINARY"] = str(binary)
        result = self.run_launcher("search-books", payload='{"keyword":"x"}')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout),
                         {"args": ["search-books"], "stdin": '{"keyword":"x"}'})
        self.assertFalse(self.log.exists())

    def test_relative_binary_override_is_rejected(self):
        self.env["SNLIB_CLI_BINARY"] = "relative/path"
        self.assertNotEqual(self.run_launcher("my-info").returncode, 0)

    def test_too_many_arguments(self):
        self.assertEqual(self.run_launcher("a", "b").returncode, 2)


if __name__ == "__main__":
    unittest.main()
