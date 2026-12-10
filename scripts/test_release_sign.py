"""Tests for release_sign.py. Run: python3 -I -m unittest discover -s scripts

No test runs a tool: test_release's ReleaseRunner stands in for
subprocess.run, and every file goes to a temp dir. test_release checks
these steps within whole releases.
"""

import random
import tempfile
import unittest
import zipfile
from pathlib import Path

import release_sign
from build_steps import StepFailed
from test_release import (
    FEED_SIGNATURE,
    NOTARY_ISSUER,
    NOTARY_KEY_ID,
    SIGN_UPDATE_OUTPUT,
    SIGNATURE,
    SIGNED_LENGTH,
    SPARKLE_SIGNED_FEED,
    SPCTL_NOTARIZED,
    ReleaseRunner,
    Reply,
    feed_listing,
    notary_output,
    signed_feed,
    zip_commands,
)


class ConstantsTests(unittest.TestCase):
    def test_values(self):
        # Verbatim from the plan: the keychain names the Mac releases with.
        # They keep their pre-Sashwire names, so the secrets stay put.
        self.assertEqual(release_sign.NOTARY_PROFILE, "casement-notary")
        self.assertEqual(release_sign.SPARKLE_ACCOUNT, "org.vinnyt.casement")


class SignTestCase(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name).resolve()
        self.app = self.tmp / "Sashwire.app"
        self.archive = self.tmp / "Sashwire-1.2.3.zip"
        self.sign_update = self.tmp / "sign_update"
        # Never made: only its path is passed on.
        self.key = self.tmp / "key"
        self.fake = ReleaseRunner(
            {
                ("notarytool",): Reply(stdout=notary_output("Accepted")),
                ("spctl",): Reply(stderr=SPCTL_NOTARIZED),
                (str(self.sign_update),): Reply(stdout=SIGN_UPDATE_OUTPUT),
            }
        )


class NotarizeTests(SignTestCase):
    def submit(self, *credentials):
        submit = ["xcrun", "--no-cache", "notarytool", "submit", str(self.archive)]
        return [*submit, *credentials, "--wait"]

    def test_with_the_keychain_profile(self):
        release_sign.notarize(self.fake, self.app, self.archive, None)

        self.assertEqual(
            self.fake.commands()[0], self.submit("--keychain-profile", "casement-notary")
        )

    def test_with_an_api_key(self):
        key = release_sign.NotaryKey(self.key, NOTARY_KEY_ID, NOTARY_ISSUER)

        release_sign.notarize(self.fake, self.app, self.archive, key)

        credentials = ("--key", str(self.key), "--key-id", NOTARY_KEY_ID, "--issuer", NOTARY_ISSUER)
        self.assertEqual(self.fake.commands()[0], self.submit(*credentials))

    def test_then_staples_zips_again_and_asks_gatekeeper(self):
        release_sign.notarize(self.fake, self.app, self.archive, None)

        app, archive = str(self.app), str(self.archive)
        self.assertEqual(
            self.fake.commands()[1:],
            [
                ["xcrun", "--no-cache", "stapler", "staple", app],
                ["xcrun", "--no-cache", "stapler", "validate", app],
                *zip_commands(self.app, self.archive),
                ["spctl", "-a", "-vv", "-t", "exec", app],
            ],
        )


class ZipTests(SignTestCase):
    def rewrite_zip(self, write):
        """Has the stand-in ditto's zip replaced by what `write` makes."""
        # No other reply matches a ditto command.
        self.fake.replies[("--norsrc",)] = Reply(effect=lambda: write(self.archive))

    def test_zips_without_resource_forks_and_verifies_the_unzipped_app(self):
        release_sign.zip_app(self.fake, self.app, self.archive)

        self.assertEqual(self.fake.commands(), zip_commands(self.app, self.archive))

    def test_refuses_appledouble_entries_before_unzipping(self):
        entries = (
            "__MACOSX/Sashwire.app/Contents/._Info.plist",
            "Sashwire.app/Contents/._Info.plist",
            "Sashwire.app/Contents/Resources/__MACOSX/AppIcon.icns",
        )
        for entry in entries:
            with self.subTest(entry=entry):
                self.fake.calls.clear()

                def write(archive, entry=entry):
                    with zipfile.ZipFile(archive, "w") as handle:
                        handle.writestr("Sashwire.app/Contents/Info.plist", "plist")
                        handle.writestr(entry, "resource fork")

                self.rewrite_zip(write)

                with self.assertRaises(release_sign.BuildError) as raised:
                    release_sign.zip_app(self.fake, self.app, self.archive)

                self.assertTrue(str(raised.exception).endswith(f": {entry}"), raised.exception)
                self.assertEqual(self.fake.commands(), zip_commands(self.app, self.archive)[:1])

    def test_refuses_a_file_that_isnt_a_zip(self):
        self.rewrite_zip(lambda archive: archive.write_text("not a zip"))

        with self.assertRaises(release_sign.BuildError) as raised:
            release_sign.zip_app(self.fake, self.app, self.archive)

        self.assertIn("not a zip", str(raised.exception))


class CheckKeyFilesTests(SignTestCase):
    def test_accepts_files_and_options_not_given(self):
        self.key.write_text("unreadable")
        # Only stat'ed, so a key nobody may read passes.
        self.key.chmod(0)

        release_sign.check_key_files(self.key, None)

    def test_refuses_a_missing_file_or_a_folder(self):
        for path in (self.key, self.tmp):
            with self.subTest(path=path):
                with self.assertRaises(release_sign.BuildError) as raised:
                    release_sign.check_key_files(None, path)

                self.assertIn(str(path), str(raised.exception))


class SignForSparkleTests(SignTestCase):
    def test_with_the_keychain_account(self):
        result = release_sign.sign_for_sparkle(self.fake, self.sign_update, self.archive, None)

        self.assertEqual(result, (SIGNATURE, SIGNED_LENGTH))
        command = [str(self.sign_update), "--account", "org.vinnyt.casement", str(self.archive)]
        self.assertEqual(self.fake.commands(), [command])

    def test_with_a_key_file(self):
        result = release_sign.sign_for_sparkle(self.fake, self.sign_update, self.archive, self.key)

        self.assertEqual(result, (SIGNATURE, SIGNED_LENGTH))
        command = [str(self.sign_update), "--ed-key-file", str(self.key), str(self.archive)]
        self.assertEqual(self.fake.commands(), [command])


class SignFeedTests(SignTestCase):
    def setUp(self):
        super().setUp()
        self.feed = self.tmp / "appcast.xml"
        self.unsigned = feed_listing("1.2.3")
        self.feed.write_text(self.unsigned, encoding="utf-8")

    def test_with_the_keychain_account(self):
        release_sign.sign_feed(self.fake, self.sign_update, self.feed, None)

        # No --disable-signing-warning: the warning stays in the site's copy.
        command = [str(self.sign_update), "--account", "org.vinnyt.casement", str(self.feed)]
        self.assertEqual(self.fake.commands(), [command])
        self.assertEqual(self.feed.read_text(encoding="utf-8"), signed_feed(self.unsigned))

    def test_with_a_key_file(self):
        release_sign.sign_feed(self.fake, self.sign_update, self.feed, self.key)

        command = [str(self.sign_update), "--ed-key-file", str(self.key), str(self.feed)]
        self.assertEqual(self.fake.commands(), [command])
        self.assertEqual(self.feed.read_text(encoding="utf-8"), signed_feed(self.unsigned))

    def test_a_feed_left_unsigned_fails_its_step(self):
        self.fake.sign_feed = lambda text: text

        with self.assertRaises(StepFailed) as raised:
            release_sign.sign_feed(self.fake, self.sign_update, self.feed, None)

        self.assertTrue(raised.exception.lines[0].startswith("sign feed: "), raised.exception.lines)
        self.assertIn("appcast.xml", raised.exception.lines[0])


class CheckFeedSignatureTests(unittest.TestCase):
    """Sparkle reads the last `<!-- sparkle-signatures:` block, and checks
    the signature over every byte before it, whose count the block gives."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.feed = Path(tmp.name) / "appcast.xml"

    def check(self, content):
        self.feed.write_bytes(content if isinstance(content, bytes) else content.encode())
        release_sign.check_feed_signature(self.feed)

    def test_accepts_what_sign_update_leaves(self):
        self.check(SPARKLE_SIGNED_FEED)
        self.check(signed_feed(feed_listing("1.2.3")))
        # Re-signed: an older block inside the signed bytes is just content.
        self.check(signed_feed(signed_feed(feed_listing("1.2.3"), "C" * 86 + "==")))

    def test_refuses_a_feed_not_signed_over_all_of_it(self):
        signed = signed_feed(feed_listing("1.2.3"))
        block = signed.index("<!-- sparkle-signatures:")
        feeds = {
            "empty": "",
            "unsigned": feed_listing("1.2.3"),
            "edited before the block": signed.replace("1.2.3", "1.2.4 "),
            "bytes cut before the block": signed[1:],
            "text after the block": signed + "<!-- later -->\n",
            "no end to the block": signed[: -len("-->\n")],
            "no length": signed.replace(f"length: {block}\n", ""),
            "a negative length": signed.replace(f"length: {block}", f"length: -{block}"),
            "no signature": signed.replace(f"edSignature: {FEED_SIGNATURE}\n", ""),
            "a short signature": signed.replace(FEED_SIGNATURE, "B" * 40 + "=="),
            "not base64": signed.replace(FEED_SIGNATURE, "B" * 85 + "!=="),
            "the block's lines swapped": signed.replace(
                f"edSignature: {FEED_SIGNATURE}\nlength: {block}\n",
                f"length: {block}\nedSignature: {FEED_SIGNATURE}\n",
            ),
            "release notes' warning only": "<!-- sparkle-sign-warning:\n-->" + feed_listing(),
        }
        for case, content in feeds.items():
            with self.subTest(case=case):
                with self.assertRaises(release_sign.BuildError) as raised:
                    self.check(content)

                self.assertIn("appcast.xml", str(raised.exception))

    def test_refuses_random_bytes(self):
        # Fixed seed; not UTF-8, and no block.
        noise = random.Random(4).randbytes(2048)

        with self.assertRaises(release_sign.BuildError):
            self.check(noise)


class ParseSignatureTests(unittest.TestCase):
    def test_reads_signature_and_length(self):
        self.assertEqual(
            release_sign.parse_signature(SIGN_UPDATE_OUTPUT), (SIGNATURE, SIGNED_LENGTH)
        )

    def test_fails_on_anything_else(self):
        outputs = {
            "nothing": "",
            "no length": f'sparkle:edSignature="{SIGNATURE}"\n',
            "release notes' attribute": (
                f'sparkle:edSignature="{SIGNATURE}" sparkle:length="{SIGNED_LENGTH}"\n'
            ),
            "a short signature": f'sparkle:edSignature="{"A" * 40}==" length="1"\n',
            "not base64": f'sparkle:edSignature="{"A" * 85}!==" length="1"\n',
            "a length that isn't a number": f'sparkle:edSignature="{SIGNATURE}" length="-1"\n',
            "another line first": f"warning: something\n{SIGN_UPDATE_OUTPUT}",
            "a signature only (-p)": f"{SIGNATURE}\n",
        }
        for case, output in outputs.items():
            with self.subTest(case=case):
                with self.assertRaises(release_sign.BuildError):
                    release_sign.parse_signature(output)


if __name__ == "__main__":
    unittest.main()
