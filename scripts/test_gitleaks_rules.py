"""Tests for .gitleaks.toml. Run: python3 -I -m unittest discover -s scripts

Fake secrets are generated at runtime into a temporary directory, so no
secret-shaped string is ever committed.
"""

import base64
import json
import secrets
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
CONFIG = REPO_ROOT / ".gitleaks.toml"


def random_lowercase(length):
    alphabet = "abcdefghijklmnopqrstuvwxyz"
    return "".join(secrets.choice(alphabet) for _ in range(length))


def app_specific_password():
    return "-".join(random_lowercase(4) for _ in range(4))


def ed25519_key_base64():
    return base64.b64encode(secrets.token_bytes(32)).decode()


def pem_private_key():
    body = base64.b64encode(secrets.token_bytes(120)).decode()
    return "-----BEGIN " + "PRIVATE KEY-----\n" + body + "\n-----END " + "PRIVATE KEY-----\n"


class GitleaksRulesTests(unittest.TestCase):
    def scan(self, filename, content):
        """Returns the set of rule ids gitleaks reports for one file."""
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "scan"
            target.mkdir()
            (target / filename).write_text(content)
            report = Path(tmp) / "report.json"
            subprocess.run(
                [
                    "gitleaks", "dir", "--no-banner", "--config", str(CONFIG),
                    "--report-format", "json", "--report-path", str(report),
                    "--exit-code", "0", str(target),
                ],
                check=True,
                capture_output=True,
                timeout=60,
            )
            return {finding["RuleID"] for finding in json.loads(report.read_text())}

    def test_apple_app_specific_password_is_caught(self):
        rules = self.scan("notarize.sh", f'NOTARY_PASSWORD="{app_specific_password()}"\n')

        self.assertIn("apple-app-specific-password", rules)

    def test_placeholder_password_is_not_flagged(self):
        rules = self.scan("README.md", "notarytool password: xxxx-xxxx-xxxx-xxxx\n")

        self.assertNotIn("apple-app-specific-password", rules)

    def test_sparkle_private_key_is_caught(self):
        rules = self.scan("release.env", f"SPARKLE_PRIVATE_KEY={ed25519_key_base64()}\n")

        self.assertIn("sparkle-eddsa-private-key", rules)

    def test_sparkle_key_export_is_caught_by_its_name(self):
        # generate_keys -x writes the bare base64 key, with no name beside
        # it for the content rule to match (RELEASING.md, Sparkle key).
        rules = self.scan("sparkle-private-key.txt", ed25519_key_base64() + "\n")

        self.assertIn("private-key-file", rules)

    def test_sparkle_public_key_in_info_plist_is_not_flagged(self):
        plist = f"<key>SUPublicEDKey</key>\n<string>{ed25519_key_base64()}</string>\n"

        rules = self.scan("Info.plist", plist)

        self.assertNotIn("sparkle-eddsa-private-key", rules)

    def test_pem_private_key_is_caught_by_default_rules(self):
        rules = self.scan("AuthKey.txt", pem_private_key())

        self.assertTrue(rules, "expected a private-key finding")

    def test_ordinary_swift_code_is_clean(self):
        code = 'public enum Version {\n    public static let release = "0.1.0-dev"\n}\n'

        self.assertEqual(self.scan("Version.swift", code), set())


if __name__ == "__main__":
    unittest.main()
