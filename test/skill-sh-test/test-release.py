#!/usr/bin/env python3
"""Offline release-script contracts. clawhub is mocked; never publishes."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(shutil.which("bb"), "Babashka is required")
class ReleaseTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="snlib release ")
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        scripts = self.root / "scripts"
        scripts.mkdir()
        self.script = scripts / "clawhub-release.bb"
        shutil.copy2(ROOT / "scripts/clawhub-release.bb", self.script)
        tables = self.root / "impl/clj/src/snlib"
        tables.mkdir(parents=True)
        for name in ("lib-code", "manage-code"):
            (tables / f"{name}.edn").write_text('{:fixture "fictional"}\n')
        self.references = self.root / "impl/skills/snlib-cli/references"
        self.tools = self.root / "tools"
        self.tools.mkdir()
        self.log = self.root / "publish.json"
        self.tool("clawhub", "#!/usr/bin/env python3\n"
                  "import json, os, pathlib, sys\n"
                  "args = sys.argv[1:]\n"
                  "assert args[0] == 'publish'\n"
                  "assert (pathlib.Path(args[1]) / 'references/moonx-package.txt').is_file()\n"
                  "pathlib.Path(os.environ['TEST_PUBLISH_LOG']).write_text(json.dumps(args))\n")
        self.env = dict(os.environ, PATH=str(self.tools) + os.pathsep + os.environ["PATH"],
                        TEST_PUBLISH_LOG=str(self.log))

    def tool(self, name, content):
        path = self.tools / name
        path.write_text(content)
        path.chmod(0o755)

    def run_release(self, *args):
        return subprocess.run(["bb", str(self.script), *args], text=True,
                              capture_output=True, cwd=self.root, env=self.env, timeout=20)

    def test_prepare_pins_moonx_package_and_generates_references(self):
        result = self.run_release("prepare", "--version", "1.2.3")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.references / "moonx-package.txt").read_text(),
                         "ruseel/snlib-cli/cmd/snlib-cli@1.2.3\n")
        self.assertIn("impl/clj/src/snlib/lib-code.edn",
                      (self.references / "lib-code.md").read_text())
        self.assertFalse(self.log.exists())

    def test_publish_target_version_and_comma_separated_tags(self):
        result = self.run_release("publish", "--version", "1.2.3",
                                  "--tags", "latest, stable", "--changelog", "Test changes")
        self.assertEqual(result.returncode, 0, result.stderr)
        args = json.loads(self.log.read_text())
        self.assertEqual(Path(args[1]), self.root / "impl/skills/snlib-cli")
        self.assertEqual(args[args.index("--version") + 1], "1.2.3")
        self.assertEqual(args[args.index("--tags") + 1], "latest,stable")
        self.assertEqual(args.count("--tags"), 1)
        self.assertEqual(args[args.index("--changelog") + 1], "Test changes")

    def test_invalid_versions_never_publish(self):
        for args in ((), ("--version", "v1.2.3"), ("--version", "../../bad")):
            result = self.run_release("publish", *args)
            self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.log.exists())
        self.assertFalse(self.references.exists())


if __name__ == "__main__":
    unittest.main()
