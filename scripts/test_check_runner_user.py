"""Tests for scripts/check_runner_user.py. Run:
python3 -I -m unittest discover -s scripts -p 'test_check_runner_user.py'

Every tool is a stand-in here: nothing touches a keychain, the keychain
search list or Xcode. The owner runs the real check once, as the
runner's user (docs/RUNNER.md).
"""

import base64
import contextlib
import hashlib
import io
import os
import shlex
import signal
import subprocess
import tempfile
import unittest
from pathlib import Path

import check_runner_user as check
import test_release_workflow as workflow
import test_runner_python
from check_runner_user import Status

SCRIPT = Path(__file__).resolve().parent / "check_runner_user.py"
RUNNER_HOME = f"/Users/{check.RUNNER_USER}"
NOT_ADMIN = "user is not a member of the group"
# dsmemberutil's answers for a standard user, by group.
STANDARD = {group: NOT_ADMIN for group in check.PRIVILEGED_GROUPS}
# What the cleanup holds off until it is done.
CLEANUP_SIGNALS = {signal.SIGINT, signal.SIGTERM, signal.SIGHUP}
LOGIN = f"{RUNNER_HOME}/Library/Keychains/login.keychain-db"
# A stand-in certificate: certificate_sha1 hashes whatever the PEM holds.
CERTIFICATE = b"a stand-in certificate"
PEM = (
    "-----BEGIN CERTIFICATE-----\n"
    + base64.encodebytes(CERTIFICATE).decode("ascii")
    + "-----END CERTIFICATE-----\n"
)
SHA1 = hashlib.sha1(CERTIFICATE).hexdigest().upper()
# The stand-in passwords, in the order signing_results asks for them.
PASSWORDS = ("keychain-password-1", "p12-password-2")


def quoted(paths):
    """`paths` as `security list-keychains` prints them."""
    return "".join(f'    "{path}"\n' for path in paths)


def done(stdout="", returncode=0, stderr=""):
    return subprocess.CompletedProcess([], returncode, stdout, stderr)


class FakeTools:
    """Stands in for check_runner_user's tools on a Mac where each works:
    records every command and keeps a search list and a default keychain.
    `answers` maps a command's key (key()) to the CompletedProcess to
    return instead, or to an exception to raise. Unless `takes`, the
    search list never grows; unless `restores`, it never shrinks (as if
    the account's preferences couldn't be written); with
    `create_sets_default`, a new keychain becomes the default."""

    def __init__(self, search_list=(LOGIN,), answers=None):
        self.commands = []
        self.search_list = list(search_list)
        self.default = LOGIN
        self.answers = dict(answers or {})
        self.takes = True
        self.restores = True
        self.create_sets_default = False
        # The signals blocked as each command ran.
        self.masks = []

    @staticmethod
    def key(command):
        program = Path(command[0]).name
        if program in ("security", "codesign", "openssl", "xcrun"):
            return f"{program} {command[1]}"
        return program

    def __call__(self, command, timeout=check.TOOL_TIMEOUT):
        command = [str(word) for word in command]
        self.commands.append(command)
        self.masks.append(signal.pthread_sigmask(signal.SIG_BLOCK, []))
        key = self.key(command)
        if key in self.answers:
            answer = self.answers[key]
            if isinstance(answer, BaseException):
                raise answer
            return answer
        if key == "openssl req":
            Path(command[command.index("-out") + 1]).write_text(PEM, encoding="ascii")
        if key == "openssl pkcs12":
            Path(command[command.index("-out") + 1]).write_bytes(b"p12")
        if key == "security create-keychain":
            Path(command[-1]).write_bytes(b"keychain")
            if self.create_sets_default:
                self.default = command[-1]
        if key == "security delete-keychain":
            Path(command[-1]).unlink()
            if self.restores:
                self.search_list = [path for path in self.search_list if path != command[-1]]
        if key == "security list-keychains":
            if "-s" not in command:
                return done(quoted(self.search_list))
            given = command[command.index("-s") + 1 :]
            grows = len(given) > len(self.search_list)
            if self.takes if grows else self.restores:
                self.search_list = given
        if key == "security default-keychain":
            if "-s" in command:
                self.default = command[-1]
            return done(quoted([self.default]))
        if key == "security find-identity":
            return done(f'  1) {SHA1} "{check.IDENTITY_NAME}" (CSSMERR_TP_NOT_TRUSTED)\n')
        if key == "dsmemberutil":
            return done(NOT_ADMIN + "\n")
        if key == "launchctl":
            return done("0\n")
        if key == "open":
            return done(returncode=1, stderr="LSOpenURLsWithRole() failed with error -10810\n")
        if key == "xcrun --find":
            return done(check.DEVELOPER_DIR + "/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift\n")
        if key == "xcodebuild":
            return done(check.XCODE + "\nBuild version 27B52\n")
        if key == "python3":
            return done("3.9\n")
        return done()

    def ran(self, key):
        return [command for command in self.commands if self.key(command) == key]

    def keys(self):
        return [self.key(command) for command in self.commands]


class Folder(unittest.TestCase):
    """A fresh temporary folder per test, as self.folder."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name).resolve()


class AccountTests(unittest.TestCase):
    def test_passes_the_runner_user_standard_with_its_own_home(self):
        results = check.account_results(check.RUNNER_USER, RUNNER_HOME, RUNNER_HOME, STANDARD)

        self.assertEqual([result.status for result in results], [Status.PASS] * 3)

    def test_fails_another_user_a_privileged_one_or_another_home(self):
        member = "user is a member of the group"
        runner = (check.RUNNER_USER, RUNNER_HOME, RUNNER_HOME)
        cases = {
            "another user": ("owner", "/Users/owner", "/Users/owner", STANDARD, "owner"),
            "administrator": (*runner, {**STANDARD, "admin": member}, "admin"),
            "wheel": (*runner, {**STANDARD, "wheel": member}, "wheel"),
            "operator": (*runner, {**STANDARD, "operator": member}, "operator"),
            "unknown membership": (*runner, {**STANDARD, "admin": ""}, "admin"),
            # sudo -u without -i keeps the caller's HOME on macOS.
            "caller's HOME": (
                check.RUNNER_USER, "/Users/owner", RUNNER_HOME, STANDARD, "HOME is /Users/owner"
            ),
        }
        for case, (user, home, account_home, memberships, named) in cases.items():
            with self.subTest(case=case):
                results = check.account_results(user, home, account_home, memberships)

                failed = [result for result in results if result.status is Status.FAIL]
                self.assertEqual(len(failed), 1, results)
                self.assertIn(named, failed[0].text)

    def test_names_an_administrator_as_one(self):
        member = "user is a member of the group"
        admin = {**STANDARD, "admin": member}
        results = check.account_results(check.RUNNER_USER, RUNNER_HOME, RUNNER_HOME, admin)

        self.assertIn(f"an administrator ({member})", results[1].text)
        unknown = check.account_results(
            check.RUNNER_USER, RUNNER_HOME, RUNNER_HOME, {**STANDARD, "operator": "User not found"}
        )
        expected = "dsmemberutil can't tell (User not found) whether it is in the operator group"
        self.assertIn(expected, unknown[1].text)


@unittest.skipIf(os.geteuid() == 0, "root opens folders whatever their mode")
class IsolationTests(Folder):
    """Every person's home, made here: a folder with mode 000 is one this
    user can neither list nor enter."""

    def setUp(self):
        super().setUp()
        self.own = self.made("runner", 0o700)
        self.owner = self.made("owner", 0o000)
        self.other = self.made("other", 0o000)
        self.users = [
            check.User("_daemon", 200, "/var/empty"),
            check.User("nobody", -2, "/var/empty"),
            check.User("owner", 501, str(self.owner)),
            check.User("other", 502, str(self.other)),
            check.User(check.RUNNER_USER, 503, str(self.own)),
        ]

    def made(self, name, mode):
        path = self.folder / name
        path.mkdir()
        path.chmod(mode)
        self.addCleanup(path.chmod, 0o700)
        return path

    def isolation(self):
        return check.isolation_results(self.users, check.RUNNER_USER, self.own, self.owner)

    def failed(self, results):
        return [result.text for result in results if result.status is Status.FAIL]

    def test_passes_when_it_can_open_no_one_elses_home(self):
        results = self.isolation()

        self.assertEqual(self.failed(results), [], results)
        for home in (self.owner, self.other):
            with self.subTest(home=home.name):
                self.assertIn(f"can't open {home}", [r.text for r in results if r.status is Status.PASS])

    def test_fails_each_home_it_can_list_or_enter(self):
        for mode in (0o750, 0o755, 0o711, 0o400):
            with self.subTest(mode=oct(mode)):
                self.other.chmod(mode)

                failed = self.failed(self.isolation())

                self.assertEqual(len(failed), 1, failed)
                self.assertIn(f"can open {self.other}", failed[0])
                self.assertIn("chmod 700", failed[0])

    def test_counts_a_home_in_users_whatever_its_uid(self):
        self.users.append(check.User("hidden-admin", 400, "/Users/Shared"))
        if not os.access("/Users/Shared", os.R_OK):
            self.skipTest("/Users/Shared can't be listed here")

        failed = self.failed(self.isolation())

        self.assertEqual(len(failed), 1, failed)
        self.assertIn("can open /Users/Shared", failed[0])

    def test_passes_a_person_with_no_home_yet(self):
        self.users[3] = check.User("other", 502, str(self.folder / "never-logged-in"))

        results = self.isolation()

        self.assertEqual(self.failed(results), [], results)

    def test_fails_its_own_home_open_to_others_or_closed_to_itself(self):
        # Others: chmod 700 (RUNNER.md). Itself: without it, a closed home
        # elsewhere proves nothing.
        for mode, text in ((0o750, "chmod 700"), (0o755, "chmod 700"), (0o300, "can't list its own home")):
            with self.subTest(mode=oct(mode)):
                self.own.chmod(mode)

                failed = self.failed(self.isolation())

                self.assertEqual(len(failed), 1, failed)
                self.assertIn(text, failed[0])

    def test_fails_a_list_without_itself_or_the_owner(self):
        cases = {
            "without itself": [user for user in self.users if user.name != check.RUNNER_USER],
            "without the owner": [user for user in self.users if user.name != "owner"],
        }
        for case, users in cases.items():
            with self.subTest(case=case):
                self.users = users

                failed = self.failed(self.isolation())

                self.assertEqual(len(failed), 1, failed)
                self.assertIn("the list of users", failed[0])

    def test_refuses_its_own_home_as_the_owners(self):
        results = check.isolation_results(self.users, check.RUNNER_USER, self.own, self.own)

        self.assertIn("owner's home", self.failed(results)[0])


class SessionTests(unittest.TestCase):
    """launchctl, pbpaste and open are stand-ins."""

    UID = 503

    def session(self, manager, pasted="", opened=1):
        managed = done(f"{manager}\n") if manager is not None else done(returncode=1)
        tools = FakeTools(
            answers={
                "launchctl": managed,
                "pbpaste": done(pasted),
                "open": done(returncode=opened, stderr="LSOpenURLsWithRole() failed" if opened else ""),
            }
        )
        return tools, check.session_results(tools, self.UID)

    def test_passes_a_session_of_its_own_that_reaches_no_login_session(self):
        for manager in ("0", str(self.UID)):
            with self.subTest(manager=manager):
                tools, results = self.session(manager)

                self.assertEqual([r.status for r in results], [Status.PASS] * 3, results)
                self.assertEqual(tools.ran("launchctl"), [["/bin/launchctl", "manageruid"]])
                self.assertEqual(tools.ran("open"), [["/usr/bin/open", "-g", "-j", "-a", "Calculator"]])

    def test_fails_another_users_login_session_and_probes_nothing(self):
        # sudo -u keeps the caller's session: no app opened in it.
        for manager in ("501", None):
            with self.subTest(manager=manager):
                tools, results = self.session(manager)

                self.assertEqual([r.status for r in results], [Status.FAIL], results)
                self.assertIn("runner_session.py", results[0].text)
                self.assertEqual(tools.ran("pbpaste") + tools.ran("open"), [])

    def test_fails_a_pasteboard_or_an_app_it_reaches_without_showing_what_it_read(self):
        tools, results = self.session("0", pasted="the owner's clipboard text")

        failed = [r.text for r in results if r.status is Status.FAIL]
        self.assertEqual(len(failed), 1, results)
        self.assertIn("pasteboard", failed[0])
        self.assertNotIn("clipboard text", failed[0])

        tools, results = self.session("0", opened=0)

        failed = [r.text for r in results if r.status is Status.FAIL]
        self.assertEqual(len(failed), 1, results)
        self.assertIn("Calculator", failed[0])


class ToolTests(Folder):
    def setUp(self):
        super().setUp()
        self.homebrew = self.folder / "bin"
        self.homebrew.mkdir()
        tool = self.homebrew / "gitleaks"
        tool.write_text("#!/bin/sh\n", encoding="utf-8")
        tool.chmod(0o755)

    def results(self, tools):
        return {result.text: result.status for result in check.tool_results(tools, self.homebrew)}

    def test_passes_xcode_homebrew_and_python(self):
        tools = FakeTools()

        results = self.results(tools)

        self.assertEqual(set(results.values()), {Status.PASS}, results)
        self.assertEqual(len(results), 4)
        self.assertEqual(tools.ran("xcrun --find"), [["xcrun", "--find", "swift"]])
        self.assertEqual(tools.ran("xcodebuild"), [["xcodebuild", "-version"]])
        self.assertEqual(tools.ran("python3")[0][:2], [check.PYTHON, "-I"])

    def test_fails_another_xcode_a_missing_swift_or_an_old_python(self):
        cases = {
            "Xcode 26.6": {"xcodebuild": done("Xcode 26.6\nBuild version 17F\n")},
            "xcrun": {"xcrun --find": done(returncode=1, stderr="xcrun: error: unable to find utility")},
            "3.8": {"python3": done("3.8\n")},
            "python3 didn't run": {"python3": done(returncode=127, stderr="not found")},
        }
        for named, answers in cases.items():
            with self.subTest(case=named):
                results = check.tool_results(FakeTools(answers=answers), self.homebrew)

                failed = [result.text for result in results if result.status is Status.FAIL]
                self.assertEqual(len(failed), 1, results)
                self.assertIn(named.split()[0], failed[0])

    def test_fails_homebrew_tools_it_cannot_run(self):
        locked = self.homebrew / "swiftlint"
        locked.write_text("#!/bin/sh\n", encoding="utf-8")
        locked.chmod(0o600)
        (self.homebrew / "gone").symlink_to(self.folder / "nothing")
        # Homebrew keeps a placeholder there.
        (self.homebrew / ".keepme").write_text("", encoding="utf-8")

        result = check.homebrew_result(self.homebrew)

        self.assertIs(result.status, Status.FAIL)
        self.assertIn("swiftlint", result.text)
        self.assertNotIn("gitleaks", result.text)
        self.assertNotIn("gone", result.text)
        self.assertNotIn(".keepme", result.text)

    def test_fails_a_missing_homebrew(self):
        result = check.homebrew_result(self.folder / "no-homebrew")

        self.assertIs(result.status, Status.FAIL)

    def test_tools_get_only_what_they_need_from_the_environment(self):
        environ = {"HOME": RUNNER_HOME, "TMPDIR": "/tmp/x/", "GH_TOKEN": "secret", "PATH": "/elsewhere"}

        env = check.tool_env(environ)

        expected = {
            "HOME": RUNNER_HOME,
            "TMPDIR": "/tmp/x/",
            "PATH": check.RUNNER_PATH,
            "LANG": "en_US.UTF-8",
            "DEVELOPER_DIR": check.DEVELOPER_DIR,
        }
        self.assertEqual(env, expected)


class IntermediateTests(unittest.TestCase):
    def test_passes_when_the_system_keychain_holds_apples_g2_intermediate(self):
        listed = f"SHA-256 hash: 7AFC9D01\nSHA-256 hash: {check.DEVELOPER_ID_G2_SHA256}\nSHA-1 hash: 5B45\n"
        tools = FakeTools(answers={"security find-certificate": done(listed)})

        result = check.intermediate_result(tools)

        self.assertIs(result.status, Status.PASS)
        self.assertEqual(result.area, "certificates")
        command = tools.ran("security find-certificate")[0]
        self.assertEqual(command[-2:], [check.SYSTEM_KEYCHAIN, check.SYSTEM_ROOTS])
        self.assertRegex(check.DEVELOPER_ID_G2_SHA256, r"^[0-9A-F]{64}$")

    def test_fails_without_it(self):
        # macOS ships only the first Developer ID intermediate; the
        # release identity chains to G2.
        answer = done("SHA-256 hash: 7AFC9D01\n", 44, "could not be found")
        tools = FakeTools(answers={"security find-certificate": answer})

        result = check.intermediate_result(tools)

        self.assertIs(result.status, Status.FAIL)
        self.assertIn("RUNNER.md", result.text)


class SigningTests(Folder):
    """signing_results with stand-in tools: the keychain and the search
    list are the FakeTools' own."""

    def sign(self, tools):
        results = []
        passwords = iter(PASSWORDS)
        found = check.signing_results(tools, self.folder, results.append, lambda: next(passwords))
        self.assertEqual(found, results)
        return results

    @property
    def keychain(self):
        return str(self.folder / check.KEYCHAIN_NAME)

    def assert_cleaned_up(self, tools):
        self.assertEqual(tools.search_list, [LOGIN])
        self.assertFalse(Path(self.keychain).exists())
        deleted = tools.ran("security delete-keychain")
        self.assertEqual(deleted, [["security", "delete-keychain", self.keychain]])

    def test_sets_up_the_keychain_as_the_releases_keychain_step_does(self):
        # Same commands, same order: first in the search list, keeping
        # the others, then unlocked.
        tools = FakeTools()

        self.sign(tools)

        keychain, password = self.keychain, PASSWORDS[0]
        p12 = str(self.folder / "identity.p12")
        expected = [
            ["security", "create-keychain", "-p", password, keychain],
            ["security", "set-keychain-settings", keychain],
            ["security", "import", p12, "-k", keychain, "-f", "pkcs12"]
            + ["-P", PASSWORDS[1], "-T", "/usr/bin/codesign"],
            ["security", "set-key-partition-list", "-S", check.PARTITION_LIST]
            + ["-s", "-k", password, keychain],
            ["security", "list-keychains", "-d", "user", "-s", keychain, LOGIN],
            ["security", "unlock-keychain", "-p", password, keychain],
        ]
        start = tools.commands.index(expected[0])
        self.assertEqual(tools.commands[start : start + len(expected)], expected)

    def test_signs_and_verifies_a_test_binary_then_cleans_up(self):
        tools = FakeTools()

        results = self.sign(tools)

        self.assertEqual({result.status for result in results}, {Status.PASS, Status.NOTE}, results)
        probe = str(self.folder / check.PROBE_NAME)
        signing = ["codesign", "--force", "--options", "runtime", "--timestamp=none"]
        signing += ["--keychain", self.keychain, "--sign", SHA1, probe]
        self.assertEqual(tools.ran("codesign --force"), [signing])
        verify = ["codesign", "--verify", "--strict", "--verbose=2", probe]
        self.assertEqual(tools.ran("codesign --verify"), [verify])
        self.assertTrue(os.access(probe, os.X_OK))
        self.assert_cleaned_up(tools)
        keys = tools.keys()
        self.assertLess(keys.index("codesign --verify"), keys.index("security delete-keychain"))

    def test_a_signature_that_fails_still_restores_and_deletes(self):
        stderr = "probe: errSecInternalComponent\n"
        tools = FakeTools(answers={"codesign --force": done(returncode=1, stderr=stderr)})

        results = self.sign(tools)

        failed = [result.text for result in results if result.status is Status.FAIL]
        self.assertEqual(len(failed), 1, results)
        self.assertIn("errSecInternalComponent", failed[0])
        self.assertIn("headless", failed[0])
        self.assertEqual(tools.ran("codesign --verify"), [])
        self.assert_cleaned_up(tools)

    def test_an_interruption_still_restores_and_deletes(self):
        tools = FakeTools(answers={"codesign --force": KeyboardInterrupt()})

        with self.assertRaises(KeyboardInterrupt):
            self.sign(tools)

        self.assert_cleaned_up(tools)

    def test_a_keychain_the_search_list_does_not_take_fails_before_signing(self):
        tools = FakeTools()
        tools.takes = False

        results = self.sign(tools)

        failed = [result.text for result in results if result.status is Status.FAIL]
        self.assertEqual(len(failed), 1, results)
        self.assertIn("search list", failed[0])
        self.assertEqual(tools.ran("codesign --force"), [])
        self.assert_cleaned_up(tools)

    def test_a_search_list_that_does_not_come_back_fails_and_says_how_to_restore_it(self):
        tools = FakeTools()
        tools.restores = False

        results = self.sign(tools)

        failed = [result.text for result in results if result.status is Status.FAIL]
        self.assertEqual(len(failed), 1, results)
        self.assertIn(f"security list-keychains -d user -s {shlex.quote(LOGIN)}", failed[0])

    def test_a_changed_default_keychain_is_put_back(self):
        tools = FakeTools()
        tools.create_sets_default = True

        results = self.sign(tools)

        self.assertEqual(tools.default, LOGIN)
        warned = [result.text for result in results if result.status is Status.WARN]
        self.assertEqual(len(warned), 1, results)
        self.assertIn("default keychain", warned[0])

    def test_says_how_to_put_the_search_list_back_before_changing_anything(self):
        # So an end it can't catch, such as a KILL, leaves a way back.
        tools = FakeTools()
        seen = []
        passwords = iter(PASSWORDS)

        check.signing_results(tools, self.folder, lambda r: seen.append((r, len(tools.commands))),
                              lambda: next(passwords))

        notes = [(r, at) for r, at in seen if r.status is Status.NOTE]
        self.assertEqual(len(notes), 1, seen)
        note, at = notes[0]
        self.assertIn(f"security list-keychains -d user -s {shlex.quote(LOGIN)}", note.text)
        self.assertIn(f"security delete-keychain {shlex.quote(self.keychain)}", note.text)
        self.assertLessEqual(at, tools.keys().index("security create-keychain"))

    def test_holds_interruptions_off_until_the_clean_up_is_done(self):
        before = signal.pthread_sigmask(signal.SIG_BLOCK, [])
        tools = FakeTools()

        self.sign(tools)

        keys = tools.keys()
        cleaning = keys.index("security delete-keychain")
        for key, mask in list(zip(keys, tools.masks))[cleaning - 2 :]:
            with self.subTest(key=key):
                self.assertTrue(CLEANUP_SIGNALS <= set(mask), mask)
        self.assertFalse(CLEANUP_SIGNALS & set(tools.masks[keys.index("codesign --force")]))
        self.assertEqual(signal.pthread_sigmask(signal.SIG_BLOCK, []), before)

    def test_never_shows_a_password(self):
        echoed = f"create-keychain -p {PASSWORDS[0]}: failed\n"
        tools = FakeTools(answers={"security create-keychain": done(returncode=1, stderr=echoed)})

        results = self.sign(tools)

        text = "\n".join(result.text for result in results)
        for password in PASSWORDS:
            self.assertNotIn(password, text)
        self.assertIn("create-keychain -p ***", text)

    def test_signs_nothing_when_the_identity_cannot_be_made(self):
        tools = FakeTools(answers={"openssl req": done(returncode=1, stderr="req: unknown option")})

        results = self.sign(tools)

        self.assertEqual([result.status for result in results], [Status.FAIL])
        self.assertEqual([key for key in tools.keys() if key.startswith("security")], [])

    def test_the_identity_is_a_throwaway_code_signing_certificate(self):
        tools = FakeTools()

        self.sign(tools)

        config = (self.folder / "identity.cnf").read_text(encoding="utf-8")
        self.assertIn("extendedKeyUsage = critical,codeSigning", config)
        self.assertIn(f"CN = {check.IDENTITY_NAME}", config)
        request = tools.ran("openssl req")[0]
        self.assertEqual(request[0], check.OPENSSL)
        self.assertEqual(request[request.index("-days") + 1], "1")


class DiagnoseTests(unittest.TestCase):
    def test_explains_each_headless_keychain_error(self):
        cases = {
            "x: errSecInternalComponent": "headless",
            "User interaction is not allowed.": "prompt",
            "Warning: unable to build chain to self-signed root for signer": "intermediate",
            f"{SHA1}: no identity found": "search list",
            "timed out after 120 seconds": "prompt",
        }
        for text, named in cases.items():
            with self.subTest(text=text):
                self.assertIn(named, check.diagnose(text))
        self.assertEqual(check.diagnose("something else"), "")


class SearchListTests(unittest.TestCase):
    def test_reads_the_quoted_paths(self):
        paths = [LOGIN, "/Library/Keychains/System.keychain", "/tmp/with space/k.keychain-db"]

        self.assertEqual(check.parse_search_list(quoted(paths)), paths)
        self.assertEqual(check.parse_search_list(""), [])


class CertificateTests(unittest.TestCase):
    def test_hashes_the_pems_bytes(self):
        self.assertEqual(check.certificate_sha1(PEM), SHA1)


class VerdictTests(unittest.TestCase):
    def test_fails_when_any_check_failed_naming_the_areas(self):
        results = [
            check.Result(Status.PASS, "account", "a"),
            check.Result(Status.FAIL, "signing", "b"),
            check.Result(Status.FAIL, "isolation", "c"),
            check.Result(Status.WARN, "tools", "d"),
        ]

        text, code = check.verdict(results)

        self.assertEqual(code, 1)
        self.assertTrue(text.startswith("Verdict: FAIL (signing, isolation)"), text)
        self.assertIn("codesign", text)

    def test_blames_codesign_only_for_a_signing_failure(self):
        # A missing intermediate fails, but codesign itself signed.
        results = [
            check.Result(Status.FAIL, "certificates", "no G2"),
            check.Result(Status.PASS, "signing", "signed"),
        ]

        text, code = check.verdict(results)

        self.assertEqual(code, 1)
        self.assertTrue(text.startswith("Verdict: FAIL (certificates)"), text)
        self.assertNotIn("codesign", text)

    def test_passes_otherwise_claiming_only_what_was_checked(self):
        for statuses in ([Status.PASS], [Status.PASS, Status.WARN], [Status.NOTE, Status.PASS]):
            with self.subTest(statuses=statuses):
                text, code = check.verdict([check.Result(s, "tools", "x") for s in statuses])

                self.assertEqual(code, 0)
                self.assertTrue(text.startswith("Verdict: PASS. Every check above passed"), text)
                self.assertIn("throwaway identity, not the release's Developer ID", text)


class BrokenOutput:
    """An output that can't be written, as a closed Terminal's."""

    def write(self, text):
        raise BrokenPipeError(32, "Broken pipe")

    def flush(self):
        raise BrokenPipeError(32, "Broken pipe")


class MainTests(Folder):
    def main(self, argv, tools, out=None):
        out = io.StringIO() if out is None else out
        environ = {"HOME": RUNNER_HOME}
        users = [check.User(check.RUNNER_USER, 503, RUNNER_HOME)]
        code = check.main(argv, tools, out, (check.RUNNER_USER, RUNNER_HOME, 503), environ, users)
        return code, out.getvalue() if isinstance(out, io.StringIO) else ""

    def test_refuses_an_owner_home_that_is_not_an_absolute_folder(self):
        for owner in (str(self.folder / "missing"), "Users/owner"):
            with self.subTest(owner=owner):
                tools = FakeTools()
                errors = io.StringIO()

                with self.assertRaises(SystemExit) as raised, contextlib.redirect_stderr(errors):
                    self.main([owner], tools)

                self.assertEqual(raised.exception.code, 2)
                self.assertIn("isn't the absolute path of a folder", errors.getvalue())
                self.assertEqual(tools.commands, [])

    def test_reports_each_check_then_a_verdict(self):
        owner = self.folder / "owner"
        owner.mkdir()
        listed = done(f"SHA-256 hash: {check.DEVELOPER_ID_G2_SHA256}\n")
        tools = FakeTools(answers={"security find-certificate": listed})

        code, output = self.main([str(owner)], tools)

        lines = output.splitlines()
        self.assertTrue(lines[-1].startswith("Verdict: "), lines[-1])
        checks = [line for line in lines[1:-1] if line]
        for line in checks:
            with self.subTest(line=line):
                areas = "account|isolation|session|tools|certificates|signing"
                self.assertRegex(line, rf"^(PASS|WARN|FAIL|NOTE)  ({areas}): ")
        self.assertIn("signing", {line.split()[1].rstrip(":") for line in checks})
        # The stand-in owner's folders are missing or readable here.
        self.assertEqual(code, 0 if "FAIL" not in output else 1)
        memberships = [
            [check.DSMEMBERUTIL, "checkmembership", "-U", check.RUNNER_USER, "-G", group]
            for group in check.PRIVILEGED_GROUPS
        ]
        self.assertEqual(tools.ran("dsmemberutil"), memberships)
        self.assertEqual(check.PRIVILEGED_GROUPS, ("admin", "wheel", "operator"))

    def test_output_it_cant_write_doesnt_stop_the_clean_up(self):
        owner = self.folder / "owner"
        owner.mkdir()
        tools = FakeTools()

        code, _ = self.main([str(owner)], tools, BrokenOutput())

        self.assertEqual(code, 1)
        self.assertEqual(len(tools.ran("security delete-keychain")), 1)
        self.assertEqual(tools.search_list, [LOGIN])

    @unittest.skipUnless(Path(check.PYTHON).exists(), "needs macOS's /usr/bin/python3")
    def test_runs_from_standard_input_with_the_runners_python(self):
        # As RUNNER.md runs it under sudo: the runner's user can't read
        # the owner's checkout, so it reads the script from stdin.
        with SCRIPT.open("rb") as script:
            result = subprocess.run(
                [check.PYTHON, "-I", "-", "--help"],
                stdin=script,
                env=test_runner_python.RUNNER_ENV,
                capture_output=True,
                text=True,
                timeout=60,
            )

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("owner_home", result.stdout)


class ReleaseWorkflowAgreementTests(unittest.TestCase):
    """The check sets the account up as the release does."""

    @classmethod
    def setUpClass(cls):
        lines = workflow.RELEASE_WORKFLOW.read_text(encoding="utf-8").splitlines()
        cls.release_steps = workflow.steps(workflow.job(lines, "release"))

    def test_same_user_xcode_path_and_keychain_setup(self):
        self.assertEqual(check.RUNNER_USER, workflow.RUNNER_USER)
        expected = {"EXPECTED_USER": check.RUNNER_USER, "EXPECTED_HOME": check.RUNNER_HOME}
        self.assertEqual(self.release_steps[0]["env"], expected)
        self.assertEqual(f'if [ "$xcode" != "{check.XCODE}" ]; then', workflow.CHECK_XCODE[1])
        self.assertEqual(f"DEVELOPER_DIR: {check.DEVELOPER_DIR}", workflow.SELECT_XCODE)
        self.assertEqual(check.RUNNER_PATH, test_runner_python.RUNNER_ENV["PATH"])

        keychain = workflow.script(workflow.find_step(self.release_steps, "security create-keychain"))
        for text in (
            'security set-keychain-settings "$keychain"\n',
            "-T /usr/bin/codesign",
            f"security set-key-partition-list -S {check.PARTITION_LIST} -s",
            '| xargs security list-keychains -d user -s "$keychain"',
            'security unlock-keychain -p "$password" "$keychain"',
        ):
            with self.subTest(text=text):
                self.assertIn(text, keychain)


if __name__ == "__main__":
    unittest.main()
