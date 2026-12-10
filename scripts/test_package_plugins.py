"""Checks every Swift target lints and format-checks as part of the build,
with our own plugins, which never pass the environment to the tools they
run. (SwiftPM prints a failed command's environment, so passing it through
would print the developer's secrets.)
Run: python3 -I -m unittest discover -s scripts
"""

import json
import re
import subprocess
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
REQUIRED_PLUGINS = {"SwiftLintPlugin", "FormatLintPlugin"}
# Third-party plugin that forwards the whole environment; never use it.
FORBIDDEN_PLUGINS = {"SwiftLintBuildToolPlugin"}
SWIFTLINT_RELEASES = "https://github.com/realm/SwiftLint/releases/download/"
SHA256_HEX = re.compile(r"^[0-9a-f]{64}$")


def dump_package():
    result = subprocess.run(
        ["swift", "package", "dump-package"],
        cwd=REPO_ROOT,
        check=True,
        capture_output=True,
        text=True,
        timeout=120,
    )
    return json.loads(result.stdout)


def plugin_names(target):
    """dump-package encodes each usage as {"plugin": [name, package-or-null]}."""
    names = set()
    for usage in target.get("pluginUsages") or []:
        plugin = usage.get("plugin")
        if isinstance(plugin, list) and plugin:
            names.add(plugin[0])
    return names


class PackagePluginTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.package = dump_package()
        cls.targets = {t["name"]: t for t in cls.package["targets"]}

    def swift_targets(self):
        return [t for t in self.targets.values() if t["type"] in {"regular", "executable", "test"}]

    def test_every_swift_target_runs_both_lint_plugins(self):
        self.assertTrue(self.swift_targets())

        for target in self.swift_targets():
            with self.subTest(target=target["name"]):
                self.assertLessEqual(REQUIRED_PLUGINS, plugin_names(target))

    def test_no_target_uses_a_plugin_that_forwards_the_environment(self):
        for target in self.swift_targets():
            with self.subTest(target=target["name"]):
                self.assertFalse(FORBIDDEN_PLUGINS & plugin_names(target))

    def test_swiftlint_binary_comes_from_the_official_release_with_a_checksum(self):
        binary = self.targets.get("SwiftLintBinary")

        self.assertIsNotNone(binary, "SwiftLintBinary binary target missing")
        self.assertEqual(binary["type"], "binary")
        self.assertTrue(binary["url"].startswith(SWIFTLINT_RELEASES), binary["url"])
        self.assertRegex(binary["checksum"], SHA256_HEX)

    def test_plugin_sources_never_read_the_environment(self):
        sources = sorted((REPO_ROOT / "Plugins").rglob("*.swift"))
        self.assertTrue(sources)

        for source in sources:
            with self.subTest(plugin=source.parent.name):
                self.assertNotIn("ProcessInfo", source.read_text())


if __name__ == "__main__":
    unittest.main()
