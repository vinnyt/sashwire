"""Tests for verify_sparkle.swift, which checks Sparkle's EdDSA signatures
with CryptoKit before a release publishes. Run:
python3 -I -m unittest discover -s scripts

Unlike the other script tests these run tools: Swift, and Sparkle's
sign_update to sign with a real key. So, like other tests that need a
tool, they skip unless both are there: xcrun, and sign_update in
.build/artifacts, which any build or `swift package resolve` fetches.
scripts/test.sh builds before it runs them, so CI always runs them. The
script is compiled once for all of them (xcrun swiftc, a few seconds); one
test also runs it as the release does (xcrun swift, a few more).
"""

import base64
import os
import shutil
import subprocess
import tempfile
import unittest
import zipfile
from datetime import datetime, timezone
from pathlib import Path

import build_app
import release
import release_sign
from build_steps import StepFailed
from test_sparkle_tools import SWIFTPM_SIGN_UPDATE

# RFC 8032, section 7.1, TESTs 1 to 3: (secret key, public key, message,
# signature), in hex. The secret key is the 32-byte seed.
RFC_8032 = (
    (
        "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60",
        "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a",
        "",
        "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155"
        "5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b",
    ),
    (
        "4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb",
        "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c",
        "72",
        "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da"
        "085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00",
    ),
    (
        "c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7",
        "fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025",
        "af82",
        "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac"
        "18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a",
    ),
)
# sysexits' EX_USAGE: the arguments make no sense.
USAGE = 64
TOOLS = shutil.which("xcrun") is not None and os.access(SWIFTPM_SIGN_UPDATE, os.X_OK)
SKIP_REASON = "needs xcrun and Sparkle's sign_update (.build/artifacts); scripts/test.sh has both"
VERIFIER = None


def setUpModule():
    """Compiles the script once, into a folder removed after the tests."""
    global VERIFIER
    if not TOOLS:
        return
    folder = Path(tempfile.mkdtemp())
    unittest.addModuleCleanup(shutil.rmtree, folder)
    VERIFIER = folder / "verify_sparkle"
    compile_it = ["xcrun", "swiftc", "-o", str(VERIFIER), str(release.VERIFY_SPARKLE)]
    subprocess.run(compile_it, env=build_app.clean_env(os.environ), check=True, capture_output=True)


def b64(hex_text):
    return base64.b64encode(bytes.fromhex(hex_text)).decode()


def block(signature, length):
    """A feed's signature block, as sign_update writes it: `length` counts
    the bytes before it."""
    return f"<!-- sparkle-signatures:\nedSignature: {signature}\nlength: {length}\n-->\n".encode()


def flip_bit(data):
    """`data` with its first byte's lowest bit flipped."""
    return bytes([data[0] ^ 1]) + data[1:]


@unittest.skipUnless(TOOLS, SKIP_REASON)
class VerifierTestCase(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name).resolve()

    def verify(self, *args):
        """Runs the compiled script; returns (exit status, stdout + stderr)."""
        result = subprocess.run(
            [str(VERIFIER), *args],
            env=build_app.clean_env(os.environ),
            capture_output=True,
            text=True,
            timeout=60,
        )
        return result.returncode, result.stdout + result.stderr

    def write(self, name, data):
        path = self.tmp / name
        path.write_bytes(data)
        return path


class Rfc8032Tests(VerifierTestCase):
    """CryptoKit's Ed25519 as the script uses it, against the RFC's vectors."""

    def test_each_vector_verifies(self):
        for _, public, message, signature in RFC_8032:
            with self.subTest(message=message):
                file = self.write("message", bytes.fromhex(message))

                status, output = self.verify(b64(public), "--archive", str(file), b64(signature))

                self.assertEqual(status, 0, output)

    def test_another_key_fails(self):
        for index, (_, _, message, signature) in enumerate(RFC_8032):
            with self.subTest(message=message):
                other = RFC_8032[(index + 1) % len(RFC_8032)][1]
                file = self.write("message", bytes.fromhex(message))

                status, output = self.verify(b64(other), "--archive", str(file), b64(signature))

                self.assertEqual(status, release_sign.NOT_VERIFIED, output)
                self.assertIn("message isn't signed with this public key", output)

    def test_an_edited_message_fails(self):
        for _, public, message, signature in RFC_8032:
            with self.subTest(message=message):
                edited = flip_bit(bytes.fromhex(message)) if message else b"\0"
                file = self.write("message", edited)

                status, output = self.verify(b64(public), "--archive", str(file), b64(signature))

                self.assertEqual(status, release_sign.NOT_VERIFIED, output)

    def test_an_edited_signature_fails(self):
        for _, public, message, signature in RFC_8032:
            with self.subTest(message=message):
                file = self.write("message", bytes.fromhex(message))
                edited = base64.b64encode(flip_bit(bytes.fromhex(signature))).decode()

                status, output = self.verify(b64(public), "--archive", str(file), edited)

                self.assertEqual(status, release_sign.NOT_VERIFIED, output)


class SignUpdateTests(VerifierTestCase):
    """What sign_update signs, the script verifies, as Sparkle would. The
    throwaway key is RFC 8032 TEST 1's secret key, a 32-byte seed, which
    sign_update reads from a key file as base64; so its public key is
    known without deriving it."""

    def setUp(self):
        super().setUp()
        secret, self.key, _, _ = (b64(value) for value in RFC_8032[0])
        self.other_key = b64(RFC_8032[1][1])
        self.key_file = self.write("throwaway.key", secret.encode())
        # As release.py runs its tools: scrubbed, without xcrun's cache.
        self.run_tool = build_app.runner(subprocess.run, os.environ, release.NO_XCRUN_CACHE)

        self.archive = self.tmp / "Sashwire-1.2.3.zip"
        with zipfile.ZipFile(self.archive, "w") as archive:
            archive.writestr("Sashwire.app/Contents/Info.plist", "<plist/>")
        self.signature, length = self.sign(self.archive)
        published = datetime(2026, 12, 7, 12, tzinfo=timezone.utc)
        self.feed = self.write(
            "appcast.xml",
            release.appcast_xml("1.2.3", published, length, self.signature).encode(),
        )
        release_sign.sign_feed(self.run_tool, SWIFTPM_SIGN_UPDATE, self.feed, self.key_file)
        # sign_update rewrites the feed a little, then signs it: these bytes.
        text = self.feed.read_bytes()
        self.content = text[: text.rindex(b"<!-- sparkle-signatures:")]

    def sign(self, path):
        """sign_update's signature of the file at `path`, and its length."""
        return release_sign.sign_for_sparkle(
            self.run_tool, SWIFTPM_SIGN_UPDATE, path, self.key_file
        )

    def signed_bytes(self, data):
        """`data` followed by a block signing it, as sign_update writes one."""
        signature, _ = self.sign(self.write("to-sign", data))
        return data + block(signature, len(data))

    def check(self, key=None, archive=None, signature=None, feed=None):
        """The script's checks of the zip and the feed, with any part replaced."""
        archive = ["--archive", str(archive or self.archive), signature or self.signature]
        return self.verify(key or self.key, *archive, "--feed", str(feed or self.feed))

    def edited_feed(self, old, new):
        return self.write("edited.xml", self.feed.read_bytes().replace(old, new, 1))

    def test_a_signed_zip_and_feed_verify(self):
        status, output = self.check()

        self.assertEqual(status, 0, output)
        self.assertIn("Sashwire-1.2.3.zip: verified", output)
        self.assertIn("appcast.xml: verified", output)

    def test_another_key_fails_both(self):
        status, output = self.check(key=self.other_key)

        self.assertEqual(status, release_sign.NOT_VERIFIED, output)
        self.assertIn("Sashwire-1.2.3.zip isn't signed with this public key", output)
        self.assertIn("appcast.xml isn't signed with this public key", output)

    def test_an_edited_zip_fails(self):
        edited = self.write("Sashwire-1.2.3.zip", flip_bit(self.archive.read_bytes()))

        status, output = self.check(archive=edited)

        self.assertEqual(status, release_sign.NOT_VERIFIED, output)
        self.assertIn("appcast.xml: verified", output)

    def test_an_edited_feed_fails(self):
        edits = {
            "same length": (b"Sashwire-1.2.3.zip", b"Sashwire-1.2.4.zip"),
            "longer": (b"<title>Sashwire</title>", b"<title>Sashwire!</title>"),
            "signature edited": (b"edSignature: ", b"edSignature: A"),
            "no signature block": (b"<!-- sparkle-signatures:", b"<!-- unsigned:"),
        }
        for case, (old, new) in edits.items():
            with self.subTest(case=case):
                self.assertIn(old, self.feed.read_bytes())

                status, output = self.check(feed=self.edited_feed(old, new))

                self.assertEqual(status, release_sign.NOT_VERIFIED, output)
                self.assertIn("edited.xml", output)
                self.assertIn("Sashwire-1.2.3.zip: verified", output)

    def test_blocks_are_written_as_sign_update_writes_them(self):
        # What the two-block feeds below are built from.
        self.assertEqual(self.signed_bytes(self.content), self.feed.read_bytes())

    def test_a_block_that_miscounts_fails(self):
        # The signature still covers the feed; only the count is edited.
        text = self.feed.read_bytes()
        length = f"length: {len(self.content)}\n".encode()
        self.assertEqual(text.count(length), 1)
        for count in (len(self.content) - 1, len(self.content) + 1):
            with self.subTest(count=count):
                edited = text.replace(length, f"length: {count}\n".encode())

                status, output = self.check(feed=self.write("edited.xml", edited))

                self.assertEqual(status, release_sign.NOT_VERIFIED, output)
                self.assertIn(f"doesn't count the {len(self.content)} bytes", output)

    def test_only_the_last_block_counts(self):
        # As Sparkle, which reads the last: what follows a valid block may
        # be anything until another block signs it too.
        forged = block(self.other_signature(), len(self.content))
        signed = self.signed_bytes(self.content)
        cases = {
            "only the last valid": (self.signed_bytes(self.content + forged), 0),
            "only the first valid": (
                signed + block(self.other_signature(), len(signed)),
                release_sign.NOT_VERIFIED,
            ),
        }
        for case, (text, expected) in cases.items():
            with self.subTest(case=case):
                self.assertEqual(text.count(b"<!-- sparkle-signatures:"), 2)

                status, output = self.check(feed=self.write("two-blocks.xml", text))

                self.assertEqual(status, expected, output)

    def other_signature(self):
        """A well-formed signature of other bytes."""
        signature, _ = self.sign(self.write("other", b"other bytes"))
        return signature

    def test_bad_base64_fails(self):
        cases = {
            "key not base64": {"key": "not base64!"},
            "key too short": {"key": base64.b64encode(bytes(31)).decode()},
            "signature not base64": {"signature": "not base64!"},
            "signature too short": {"signature": base64.b64encode(bytes(63)).decode()},
        }
        for case, change in cases.items():
            with self.subTest(case=case):
                status, output = self.check(**change)

                self.assertEqual(status, release_sign.NOT_VERIFIED, output)
                self.assertIn("isn't base64 of", output)

    def test_bad_usage_is_its_own_failure(self):
        for case, args in {
            "nothing": [],
            "no check": [self.key],
            "no signature": [self.key, "--archive", str(self.archive)],
            "unknown option": [self.key, "--zip", str(self.archive), self.signature],
        }.items():
            with self.subTest(case=case):
                status, output = self.verify(*args)

                self.assertEqual(status, USAGE, output)
                self.assertIn("usage:", output)

    def test_the_release_runs_it_as_a_script(self):
        # As release.py does: xcrun swift with a module cache of its own.
        cache = self.tmp / "module-cache"
        cache.mkdir()
        verifier = release.verifier(cache)
        verify = (self.run_tool, verifier, self.key, self.archive, self.signature)

        release_sign.verify_signatures(*verify, self.feed)
        with self.assertRaises(StepFailed) as failed:
            release_sign.verify_signatures(*verify, self.edited_feed(b"1.2.3", b"1.2.4"))

        reason, *details = failed.exception.lines
        self.assertTrue(reason.startswith("verify signatures: "), reason)
        self.assertIn(self.key, reason)
        self.assertIn("edited.xml isn't signed with this public key", details)


if __name__ == "__main__":
    unittest.main()
