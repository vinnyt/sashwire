"""Tests for release.py. Run: python3 -I -m unittest discover -s scripts

No test runs a tool: ReleaseRunner stands in for subprocess.run, and
FakeBucket for the update bucket curl reaches. Every file the script
writes goes to a temp dir, and SashwireVersion.swift is replaced by a
temp copy.
"""

import base64
import contextlib
import email.utils
import hashlib
import io
import itertools
import os
import plistlib
import re
import shutil
import stat
import subprocess
import tempfile
import unittest
import urllib.parse
import xml.etree.ElementTree as ElementTree
import zipfile
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest import mock

import build_app
import build_steps
import release
import release_sign
import release_site
import sparkle_bundle
import sparkle_tools
from test_build_app import (
    DEVELOPER_ID_HASH,
    FINDS_SPARKLE,
    SHELL_SECRET,
    TEAM_ID,
    identity_listing,
    make_executable,
)
from test_sparkle_bundle import make_framework

ROOT = str(build_app.ROOT)
VERSION = "1.2.3"
ZIP = "Sashwire-1.2.3.zip"
# The release before, which the bucket holds when a test starts.
LAST_VERSION = "1.2.2"
LAST_ZIP = "Sashwire-1.2.2.zip"
# Verbatim from the plan.
FEED_URL = "https://sashwire.homelab.digital/updates/appcast.xml"
# A made-up Cloudflare account, which --r2-account names: no tracked file
# holds the real one (test_no_tracked_file_names_an_r2_account).
R2_ACCOUNT = "0123456789abcdef0123456789abcdef"
OTHER_ACCOUNT = "fedcba9876543210fedcba9876543210"
# As the design (docs/superpowers/specs/2026-12-07-updates-on-r2-design.md)
# has it: the bucket's S3 API in that account, reached with the system's
# curl, signed for R2.
BUCKET_URL = f"https://{R2_ACCOUNT}.r2.cloudflarestorage.com/sashwire-updates/"
# A Cloudflare account's ID however it is written: 32 hex digits, in
# either case, that aren't part of a longer hex run such as a SHA-256.
# account_ids also looks in the percent-decoded text, where `%2F<id>`
# no longer puts a hex digit before it.
ACCOUNT_TOKEN = re.compile(rb"(?<![0-9A-Fa-f])[0-9A-Fa-f]{32}(?![0-9A-Fa-f])")
# The only ones a tracked file may hold: these tests' made-up accounts.
FAKE_ACCOUNTS = {R2_ACCOUNT.encode(), OTHER_ACCOUNT.encode()}
CURL = "/usr/bin/curl"
# git reads no config but the repository's and runs no hook or
# fsmonitor: in CI, the runner user's global config is the build job's
# to write.
GIT = [
    "/usr/bin/env",
    "GIT_CONFIG_GLOBAL=/dev/null",
    "GIT_CONFIG_NOSYSTEM=1",
    "git",
    "-c",
    "core.fsmonitor=false",
    "-c",
    "core.hooksPath=/dev/null",
]
SIGV4 = "aws:amz:auto:s3"
# What curl prints once a request is done: the status, the Content-Length
# and the ETag, |-separated.
WRITE_OUT = "%{http_code}|%header{content-length}|%header{etag}"
# A read is tried twice more, only while 60 s have passed since it began.
READ_RETRIES = ["--retry", "2", "--retry-max-time", "60"]
# The options that pick a mode other than a release, which takes
# --sign-update.
OTHER_MODES = ("--dry-run", "--build-only", "--wait-live", "--smoke-test")
# The scratch name --smoke-test tries the token on; the site never serves it.
SMOKE_TEST = "smoke-test"
# Bytes: the most a download from the bucket may hold.
DOWNLOAD_LIMIT = str(256 << 20)
# Stand in for the bucket's R2 token, in its curl config, which only curl
# may read.
TOKEN_ID = "token-id-never-shown"
TOKEN_SECRET = "token-secret-never-shown"
UPDATES_AUTH = f'user = "{TOKEN_ID}:{TOKEN_SECRET}"\n'
# S3's error codes for the statuses tests make the bucket answer.
S3_ERRORS = {
    400: "BadDigest",
    403: "AccessDenied",
    404: "NoSuchKey",
    412: "PreconditionFailed",
    500: "InternalError",
}
SPARKLE_NAMESPACE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
# Verbatim from the plan: the key release bundles hold (SUPublicEDKey).
PUBLIC_KEY = "lrUyB7L5xIw3PgqMQnQ6WX44bz2SMQm5OvlaaVPKPA8="
# Other Ed25519 public keys' shape (32 bytes in base64).
OTHER_KEY = "D" * 43 + "="
THIRD_KEY = "E" * 43 + "="
# An Ed25519 signature's shape (64 bytes in base64), low entropy on purpose.
SIGNATURE = "A" * 86 + "=="
SIGNED_LENGTH = 4321
SIGN_UPDATE_OUTPUT = f'sparkle:edSignature="{SIGNATURE}" length="{SIGNED_LENGTH}"\n'
SUBMISSION_ID = "2efe2717-52ef-43a5-96dc-0797e4ca1041"
IDENTITIES = identity_listing((DEVELOPER_ID_HASH, f"Developer ID Application: Example ({TEAM_ID})"))
IDENTITY_LOOKUP = ["security", "find-identity", "-v", "-p", "codesigning"]
# What spctl prints (on stderr) for a notarized app.
SPCTL_NOTARIZED = (
    "/tmp/Sashwire.app: accepted\n"
    "source=Notarized Developer ID\n"
    f"origin=Developer ID Application: Example ({TEAM_ID})\n"
)
SPCTL_UNNOTARIZED = "/tmp/Sashwire.app: rejected\nsource=Unnotarized Developer ID\n"
# What build_app.clean_env keeps of the tests' environment, and the one
# variable release.py adds: xcrun's lookup cache off.
CLEAN_ENV_KEYS = {"HOME", "PATH", "TMPDIR", "LANG", "xcrun_nocache"}
# Stand in for an App Store Connect API key's IDs (not secret) and a key
# file's content, which the script must never read.
NOTARY_KEY_ID = "ABCDEF1234"
NOTARY_ISSUER = "00000000-1111-2222-3333-444444444444"
KEY_CONTENT = "not a real key: must stay unread"
# An App Store Connect API key's options: all three, or none.
NOTARY_OPTIONS = ("--notary-key", "--notary-key-id", "--notary-issuer")
# notarytool's and sign_update's key options on the Mac: keychain names,
# which keep their pre-Sashwire names (see release_sign).
KEYCHAIN_NOTARY = ("--keychain-profile", "casement-notary")
KEYCHAIN_SPARKLE = ("--account", "org.vinnyt.casement")
PUBLISHED = datetime(2026, 12, 4, 18, 30, 5, tzinfo=timezone.utc)
# The one entry a stand-in ditto writes into each zip it makes.
ZIP_MARKER = "Sashwire.app/Contents/zip"
# The signature a stand-in sign_update embeds in a feed; Ed25519-shaped.
FEED_SIGNATURE = "B" * 86 + "=="
# The 0.4.0 feed as sign_update (Sparkle 2.10.1) leaves it when it signs
# with its warning: rewritten, with the warning before the root and
# Sparkle's signature block after it. The block's length counts every
# byte before the block. Signatures are placeholders of the same length.
SPARKLE_SIGNED_FEED = (
    '<?xml version="1.0" encoding="utf-8" standalone="yes"?><!-- sparkle-sign-warning:\n'
    "IMPORTANT: This file was signed by Sparkle. Any modifications to this file requires"
    " re-signing this file with generate_appcast or sign_update! The signed signature will"
    " be embedded at the end of this file.\n"
    f'--><rss xmlns:sparkle="{SPARKLE_NAMESPACE}" version="2.0">\n'
    "  <channel>\n"
    "    <title>Sashwire</title>\n"
    "    <link>https://sashwire.homelab.digital/</link>\n"
    "    <item>\n"
    "      <title>Sashwire 0.4.0</title>\n"
    "      <pubDate>Mon, 07 Dec 2026 14:37:16 +0000</pubDate>\n"
    "      <sparkle:version>0.4.0</sparkle:version>\n"
    "      <sparkle:shortVersionString>0.4.0</sparkle:shortVersionString>\n"
    "      <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>\n"
    '      <enclosure url="https://sashwire.homelab.digital/updates/Sashwire-0.4.0.zip"'
    ' length="3884379" type="application/octet-stream"'
    f' sparkle:edSignature="{SIGNATURE}"></enclosure>\n'
    "    </item>\n"
    "  </channel>\n"
    "</rss><!-- sparkle-signatures:\n"
    f"edSignature: {SIGNATURE}\n"
    "length: 1049\n"
    "-->\n"
)


def account_ids(data):
    """The account IDs `data` holds, as is or percent-decoded, in lower
    case."""
    decoded = urllib.parse.unquote_to_bytes(data)
    return {found.lower() for text in (data, decoded) for found in ACCOUNT_TOKEN.findall(text)}


def signed_feed(content, signature=FEED_SIGNATURE):
    """`content` as a stand-in sign_update signs it: Sparkle's block
    appended, holding `signature` and the length of every byte before it.
    The real tool also rewrites the XML (SPARKLE_SIGNED_FEED)."""
    length = len(content.encode("utf-8"))
    return f"{content}<!-- sparkle-signatures:\nedSignature: {signature}\nlength: {length}\n-->\n"


def feed_listing(*versions):
    """A feed with an item per version. Each item's shortVersionString is
    another version: only sparkle:version counts."""
    items = "".join(
        f"<item><sparkle:version>{version}</sparkle:version>"
        "<sparkle:shortVersionString>99.0.0</sparkle:shortVersionString></item>"
        for version in versions
    )
    channel = f"<channel>{items}</channel>"
    return f'<rss version="2.0" xmlns:sparkle="{SPARKLE_NAMESPACE}">{channel}</rss>'


def released_zip(key=PUBLIC_KEY):
    """A zip, as bytes, as a release published it, its app holding `key`
    as SUPublicEDKey (None: no key)."""
    info = {"CFBundleIdentifier": "org.vinnyt.sashwire"}
    if key is not None:
        info["SUPublicEDKey"] = key
    return zip_bytes(
        {
            "Sashwire.app/Contents/Info.plist": plistlib.dumps(info),
            "Sashwire.app/Contents/MacOS/Sashwire": b"binary",
        }
    )


def zip_bytes(entries, compression=zipfile.ZIP_STORED):
    """A zip holding `entries` (name: bytes), as bytes."""
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w", compression) as archive:
        for name, content in entries.items():
            archive.writestr(name, content)
    return buffer.getvalue()


def zip_marker(content):
    """Which zip the stand-in ditto made, given its bytes: "zip <n>"."""
    with zipfile.ZipFile(io.BytesIO(content)) as archive:
        return archive.read(ZIP_MARKER).decode()


def s3_error(code):
    """The XML body S3 answers an error with. As S3's own may, it echoes
    the token's ID and what was signed: only the code may be shown."""
    signed = f"AWS4-HMAC-SHA256\n20261207T120000Z\n20261207/auto/s3/aws4_request\n{TOKEN_ID}"
    return (
        "<?xml version='1.0' encoding='UTF-8'?><Error>"
        f"<Code>{code}</Code><AWSAccessKeyId>{TOKEN_ID}</AWSAccessKeyId>"
        f"<StringToSign>{signed}</StringToSign></Error>"
    ).encode()


def md5_header(content):
    """The Content-MD5 header for `content`: its MD5, in base64."""
    return "Content-MD5: " + base64.b64encode(hashlib.md5(content).digest()).decode()


def etag(content):
    """The ETag R2 gives an object put in one request: its MD5, quoted."""
    return f'"{hashlib.md5(content).hexdigest()}"'


def request_method(cmd):
    """The method of curl's bucket request `cmd`."""
    if "DELETE" in cmd:
        return "DELETE"
    return "PUT" if "--upload-file" in cmd else "HEAD" if "--head" in cmd else "GET"


def zip_commands(app, archive):
    """zip_app's commands: zip without resource forks, then unzip beside
    the zip and verify the app as it ships."""
    unzipped = archive.parent / "unzipped" / app.name
    return [
        ["ditto", "-c", "-k", "--norsrc", "--keepParent", str(app), str(archive)],
        ["ditto", "-x", "-k", str(archive), str(unzipped.parent)],
        ["codesign", "--verify", "--deep", "--strict", str(unzipped)],
    ]


def notary_output(status):
    """Mimics `xcrun notarytool submit --wait`."""
    return (
        "Conducting pre-submission checks for Sashwire-1.2.3.zip and initiating "
        "connection to the Apple notary service...\n"
        "Submission ID received\n"
        f"  id: {SUBMISSION_ID}\n"
        "Successfully uploaded file\n"
        f"  id: {SUBMISSION_ID}\n"
        "  path: /tmp/Sashwire-1.2.3.zip\n"
        "Waiting for processing to complete.\n"
        f"Current status: {status}....\n"
        "Processing complete\n"
        f"  id: {SUBMISSION_ID}\n"
        f"  status: {status}\n"
    )


class Reply:
    """What a stand-in tool prints, and how it exits; or what it raises.
    `effect`, if given, runs first, as the tool's side effect."""

    def __init__(self, stdout="", stderr="", code=0, raises=None, effect=None):
        self.stdout = stdout
        self.stderr = stderr
        self.code = code
        self.raises = raises
        self.effect = effect


class FakeBucket:
    """Stands in for the update bucket's S3 API, as /usr/bin/curl reaches
    it. `objects` maps names to bytes, and `types` names to the
    Content-Type they were put with; `etag_of` gives an object's ETag from
    its bytes (R2's: the MD5, quoted), or None for none.

    A PUT stores the bytes it received (`transit` may spoil them on the
    way, and `store` once they are checked) unless they don't match its
    Content-MD5 (400), or a condition fails (412): If-None-Match: * when
    the name is taken, If-Match when the object's ETag differs. It
    ignores a condition missing from `honours`. A DELETE removes the name (204,
    even when it is missing). A HEAD answers the size; a GET saves the
    bytes at --output, and notes the folder's mode in `downloads`. A
    missing name is 404. Errors come with S3's XML. curl prints the
    status, the Content-Length and the ETag (WRITE_OUT). `answers` maps
    "METHOD name" to a status that replaces the answer, or to a Reply:
    curl failing, or printing that Reply's stdout."""

    def __init__(self):
        self.objects = {}
        self.types = {}
        self.answers = {}
        self.downloads = []
        self.transit = lambda data: data
        self.store = lambda data: data
        self.etag_of = etag
        self.honours = {"If-None-Match", "If-Match"}

    def __call__(self, cmd):
        method = request_method(cmd)
        name = cmd[-1].removeprefix(BUCKET_URL)
        answer = self.answers.get(f"{method} {name}")
        if isinstance(answer, Reply):
            return answer

        status = answer or self.answer(method, name, cmd)
        body = b"" if status in (200, 204) else s3_error(S3_ERRORS[status])
        if method == "GET" and status == 200:
            body = self.objects[name]
        output = Path(cmd[cmd.index("--output") + 1])
        if method == "GET":
            self.downloads.append((name, stat.S_IMODE(output.parent.stat().st_mode)))
        if method != "HEAD":
            output.write_bytes(body)
        found = status == 200 and name in self.objects
        size = len(self.objects[name]) if method == "HEAD" and found else len(body)
        tag = self.etag_of(self.objects[name]) if found else None
        return Reply(stdout=f"{status}|{size or ''}|{tag or ''}")

    def answer(self, method, name, cmd):
        """The status the bucket answers with; a PUT stores the object, a
        DELETE removes it."""
        if method == "DELETE":
            self.objects.pop(name, None)
            return 204
        if method != "PUT":
            return 200 if name in self.objects else 404

        pairs = [cmd[index + 1] for index, arg in enumerate(cmd) if arg == "--header"]
        headers = dict(pair.split(": ", 1) for pair in pairs)
        data = self.transit(Path(cmd[cmd.index("--upload-file") + 1]).read_bytes())
        sent = headers.get("Content-MD5")
        if sent is not None and f"Content-MD5: {sent}" != md5_header(data):
            return 400
        held = self.objects.get(name)
        if "If-None-Match" in self.honours and headers.get("If-None-Match") == "*" and held:
            return 412
        if "If-Match" in self.honours and "If-Match" in headers:
            if held is None or self.etag_of(held) != headers["If-Match"]:
                return 412
        self.objects[name] = self.store(data)
        self.types[name] = headers["Content-Type"]
        return 200


class ReleaseRunner:
    """Stands in for subprocess.run. Records every call with its keyword
    arguments. Answers with the first reply whose key arguments all appear
    in the command (else exits 0 silently); a non-zero exit raises
    CalledProcessError when check is true, as subprocess.run does.
    `ditto -c` writes a real zip at the path it names, holding only
    ZIP_MARKER with "zip <n>", so a test can tell which zip was
    published. `sign_update` given a feed (.xml) signs it in place with
    `sign_feed`, which a test may replace to leave it unsigned or spoil it.
    `bucket` answers /usr/bin/curl. `curl` saves what `serve()` returns,
    the bytes the site serves now, at its --output path; or, if that is a
    Reply, answers with it instead."""

    def __init__(self, replies, bucket=None):
        self.replies = replies
        self.calls = []
        self.zips = 0
        self.sign_feed = signed_feed
        self.bucket = bucket or FakeBucket()
        self.serve = lambda: Reply(stderr="curl: (6) Could not resolve host\n", code=6)

    def __call__(self, cmd, **kwargs):
        self.calls.append((list(cmd), kwargs))
        if cmd[:2] == ["ditto", "-c"]:
            self.zips += 1
            with zipfile.ZipFile(cmd[-1], "w") as archive:
                archive.writestr(ZIP_MARKER, f"zip {self.zips}")
        if Path(cmd[0]).name == "sign_update" and cmd[-1].endswith(".xml"):
            feed = Path(cmd[-1])
            feed.write_text(self.sign_feed(feed.read_text(encoding="utf-8")), encoding="utf-8")

        reply = next(
            (reply for keys, reply in self.replies.items() if all(key in cmd for key in keys)),
            Reply(),
        )
        if cmd[0] == CURL:
            reply = self.bucket(cmd)
        if cmd[0] == "curl":
            served = self.serve()
            if isinstance(served, Reply):
                reply = served
            else:
                Path(cmd[cmd.index("--output") + 1]).write_bytes(served)
        if reply.effect is not None:
            reply.effect()
        if reply.raises is not None:
            raise reply.raises
        if reply.code != 0 and kwargs.get("check", True):
            raise subprocess.CalledProcessError(
                reply.code, cmd, output=reply.stdout, stderr=reply.stderr
            )
        return subprocess.CompletedProcess(
            cmd, reply.code, stdout=reply.stdout, stderr=reply.stderr
        )

    def commands(self):
        """Every command run, each download folder's random part as "*"."""
        downloads = re.compile(r"(sashwire-bucket-)[^/]+")
        return [[downloads.sub(r"\1*", arg) for arg in cmd] for cmd, _ in self.calls]

    def bucket_requests(self):
        """The bucket's requests, as "METHOD name"."""
        requests = []
        for cmd in self.commands():
            if cmd[0] == CURL:
                requests.append(f"{request_method(cmd)} {cmd[-1].removeprefix(BUCKET_URL)}")
        return requests

    def programs(self):
        return [cmd[0] for cmd in self.commands()]


class FakeClock:
    """Stands in for release_site.Clock: a sleep moves time on at once."""

    def __init__(self):
        self.time = 1000.0
        self.sleeps = []

    def now(self):
        return self.time

    def sleep(self, seconds):
        self.sleeps.append(seconds)
        self.time += seconds


def make_bin_folder(folder, app="binary", cli="binary"):
    """What `swift build` leaves in its bin folder for assemble: both
    executables and Sparkle.framework."""
    make_executable(folder / "SashwireApp", app)
    make_executable(folder / "sashwire", cli)
    make_framework(folder)
    return folder


class ReleaseTestCase(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name).resolve()

        self.bin_dir = make_bin_folder(self.tmp / "bin")
        # What --build-only built, for --prebuilt; not SwiftPM's bin folder.
        self.prebuilt = make_bin_folder(
            self.tmp / "prebuilt", app="prebuilt app", cli="prebuilt cli"
        )
        # Stand in for CI's key files.
        self.notary_key = self.tmp / "keys" / "notary.p8"
        self.sparkle_key = self.tmp / "keys" / "sparkle.key"
        self.notary_key.parent.mkdir()
        for key in (self.notary_key, self.sparkle_key):
            key.write_text(KEY_CONTENT)
        # Stands in for CI's release keychain; only its path reaches a tool,
        # after the preflight checks it is a file.
        self.keychain = self.tmp / "keys" / "release.keychain-db"
        self.keychain.write_text(KEY_CONTENT)

        # Stands in for the curl config holding the bucket's token, as CI
        # writes it: only its owner may read it.
        self.auth = self.tmp / "keys" / "r2.curlrc"
        self.auth.write_text(UPDATES_AUTH)
        self.auth.chmod(0o600)
        # Where --published copies what the release published.
        self.published = self.tmp / "github-release"

        # As the last release left it; its zip holds the key installed
        # copies check the next one with.
        self.bucket = FakeBucket()
        self.publish_feed(LAST_VERSION)
        self.temp_root = self.tmp / "temp"
        self.temp_root.mkdir()

        # Stands in for the sign_update sparkle_tools.py fetches, which a
        # release takes as --sign-update.
        self.sign_update = self.tmp / "sparkle" / "sign_update"
        make_executable(self.sign_update)

        self.version_source = self.tmp / "SashwireVersion.swift"
        self.set_release(VERSION)
        patcher = mock.patch.object(build_app, "VERSION_SOURCE", self.version_source)
        patcher.start()
        self.addCleanup(patcher.stop)

        self.clock = FakeClock()
        self.environ = {
            "HOME": str(self.tmp / "home"),
            "PATH": "/usr/bin:/bin",
            "TMPDIR": str(self.temp_root),
            "GITHUB_TOKEN": SHELL_SECRET,
        }

    def set_release(self, value):
        self.version_source.write_text(
            f'public enum SashwireVersion {{\n    public static let release = "{value}"\n}}\n'
        )

    def fake(self, **overrides):
        """A runner for a release that goes well. Each override replaces
        the reply to commands holding its key's arguments ("a|b": both a
        and b); a key must equal a default's or match no default command."""
        replies = {
            (ROOT, "status"): Reply(),
            (ROOT, "--points-at"): Reply(stdout=f"v{VERSION}\n"),
            ("--show-bin-path",): Reply(stdout=f"{self.bin_dir}\n"),
            ("find-identity",): Reply(stdout=IDENTITIES),
            ("otool",): Reply(stdout=FINDS_SPARKLE),
            ("notarytool",): Reply(stdout=notary_output("Accepted")),
            ("spctl",): Reply(stderr=SPCTL_NOTARIZED),
            ("--account",): Reply(stdout=SIGN_UPDATE_OUTPUT),
            ("--ed-key-file",): Reply(stdout=SIGN_UPDATE_OUTPUT),
        }
        replies.update({tuple(keys.split("|")): reply for keys, reply in overrides.items()})
        runner = ReleaseRunner(replies, self.bucket)
        # Once put, the site serves what the release published.
        runner.serve = self.published_feed_bytes
        return runner

    def published_feed_bytes(self):
        return self.bucket.objects["appcast.xml"]

    def run_main(self, fake, *args, auth=True):
        """main(`args`), with --updates-auth and --r2-account unless `auth`
        is false; and, for a release that names none, --sign-update with
        the stand-in."""
        argv = self.bucket_args() if auth else []
        releasing = not any(arg in OTHER_MODES for arg in args)
        if releasing and not any(arg.startswith("--sign-update") for arg in args):
            argv.append(f"--sign-update={self.sign_update}")
        self.bucket_before = self.bucket_files()
        stdout, stderr = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            code = release.main([*argv, *args], run=fake, environ=self.environ, clock=self.clock)
        return code, stdout.getvalue(), stderr.getvalue()

    def assert_refused(self, *args, auth=False):
        """argparse refuses `args`: exit 2 before any command runs or any
        folder is made. Returns what it printed on stderr."""
        fake = self.fake()
        argv = self.bucket_args() if auth else []
        stdout, stderr = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            with self.assertRaises(SystemExit) as raised:
                release.main([*argv, *args], run=fake, environ=self.environ, clock=self.clock)

        self.assertEqual(raised.exception.code, 2)
        self.assertEqual(stdout.getvalue(), "")
        self.assertEqual(fake.commands(), [])
        self.assertEqual(list(self.temp_root.iterdir()), [])
        return stderr.getvalue()

    def bucket_args(self, auth=None):
        """--updates-auth (`auth`, default the stand-in config) and
        --r2-account, which a run that reaches the bucket takes."""
        return [f"--updates-auth={auth or self.auth}", f"--r2-account={R2_ACCOUNT}"]

    def set_version(self, version):
        """SashwireVersion.release is `version`; returns the fake's override
        that tags HEAD v<version>."""
        self.set_release(version)
        return {f"{ROOT}|--points-at": Reply(stdout=f"v{version}\n")}

    def publish_feed(self, version, key=PUBLIC_KEY):
        """The bucket's feed lists `version`, as its release left it,
        beside that release's zip, whose app holds `key`."""
        self.write_feed(version)
        self.bucket.objects[f"Sashwire-{version}.zip"] = released_zip(key)

    def write_feed(self, version):
        """The bucket's feed lists `version`; no zip is added."""
        feed = release.appcast_xml(version, PUBLISHED, 1, SIGNATURE)
        self.bucket.objects["appcast.xml"] = feed.encode()

    def reset_bucket(self):
        """The bucket as setUp left it, for a test's next subtest."""
        self.bucket.objects.clear()
        self.publish_feed(LAST_VERSION)

    def bucket_files(self):
        """Every object in the bucket, by name, with its content."""
        return dict(self.bucket.objects)

    def notary_args(self):
        return [
            f"--notary-key={self.notary_key}",
            f"--notary-key-id={NOTARY_KEY_ID}",
            f"--notary-issuer={NOTARY_ISSUER}",
        ]

    def ci_args(self):
        """What the release workflow passes, but --updates-auth, --published
        and --no-wait."""
        prebuilt, sparkle = f"--prebuilt={self.prebuilt}", f"--sparkle-key={self.sparkle_key}"
        return [prebuilt, *self.notary_args(), sparkle, f"--sign-update={self.sign_update}"]

    def key_options(self):
        """notarytool's and sign_update's options for CI's key files."""
        notary = ("--key", str(self.notary_key), "--key-id", NOTARY_KEY_ID)
        return (*notary, "--issuer", NOTARY_ISSUER), ("--ed-key-file", str(self.sparkle_key))

    def assert_clean_envs(self, fake):
        """Every tool got clean_env, and nothing more: the bucket's token
        reaches curl only in its config file."""
        clean = {
            "HOME": str(self.tmp / "home"),
            "PATH": "/usr/bin:/bin",
            "TMPDIR": str(self.temp_root),
            "LANG": "en_US.UTF-8",
            "xcrun_nocache": "1",
        }
        for cmd, kwargs in fake.calls:
            with self.subTest(cmd=cmd[:4]):
                self.assertEqual(kwargs.get("env"), clean)

    def work(self):
        """The one folder the run made under TMPDIR."""
        folders = list(self.temp_root.iterdir())
        self.assertEqual(len(folders), 1, folders)
        return folders[0]

    # The commands of each stage, in order.

    def checks(self):
        """A release's preflight: the tree, the tag, the bucket, then the
        signature of the sign_update it was given."""
        return [
            [*GIT, "-C", ROOT, "status", "--porcelain"],
            [*GIT, "-C", ROOT, "tag", "--points-at", "HEAD"],
            *self.bucket_check(),
            self.tool_check(),
        ]

    def tool_check(self):
        """codesign checking --sign-update's tool is Sparkle's sign_update."""
        requirement = f"-R={sparkle_tools.TOOL_REQUIREMENT}"
        return ["/usr/bin/codesign", "--verify", "--strict", requirement, str(self.sign_update)]

    def bucket_check(self):
        """The feed, then whether this version's zip is there."""
        return [self.get("appcast.xml"), self.head(ZIP)]

    def bucket_call(self, name, *options, output):
        """curl's request for the object `name`: signed with the token in
        its config, its answer at `output`, its status and size printed."""
        signed = ["--disable", "--config", str(self.auth), "--aws-sigv4", SIGV4]
        limits = ["--silent", "--show-error", "--proto", "=https", "--max-time", "120"]
        answer = ["--output", output, "--write-out", WRITE_OUT, BUCKET_URL + name]
        return [CURL, *signed, *limits, *options, *answer]

    def downloads(self):
        """The private folders downloads go to, their random part as "*"."""
        return f"{self.temp_root}/sashwire-bucket-*"

    def get(self, name):
        retried = [*READ_RETRIES, "--max-filesize", DOWNLOAD_LIMIT]
        return self.bucket_call(name, *retried, output=f"{self.downloads()}/{name}")

    def head(self, name):
        return self.bucket_call(name, *READ_RETRIES, "--head", output=os.devnull)

    def put(self, path, content_type, *headers, content=None):
        """The PUT of the file `path`, with the Content-MD5 of `content`
        (default: the file's bytes, as they are now)."""
        content = path.read_bytes() if content is None else content
        options = ["--upload-file", str(path), "--header", f"Content-Type: {content_type}"]
        options += ["--header", md5_header(content)]
        options += [arg for header in headers for arg in ("--header", header)]
        return self.bucket_call(path.name, *options, output=f"{self.downloads()}/response")

    def delete(self, name):
        return self.bucket_call(name, "--request", "DELETE", output=f"{self.downloads()}/response")

    def universal_build(self):
        universal = ["swift", "build", "--scratch-path", f"{ROOT}/.build", "-c", "release"]
        universal += ["--arch", "arm64", "--arch", "x86_64"]
        return [
            universal + ["--product", "sashwire"],
            universal + ["--product", "SashwireApp"],
            universal + ["--show-bin-path"],
        ]

    def strip(self, work):
        """Strips the bundle's copies of both executables."""
        contents = work / "Sashwire.app" / "Contents"
        return [
            ["strip", "-S", str(contents / "MacOS" / "Sashwire")],
            ["strip", "-S", str(contents / "Helpers" / "sashwire")],
        ]

    def build_and_sign(self, work, keychain=None):
        """`keychain`: the one --keychain names, if any."""
        app = work / "Sashwire.app"
        iconset, icns = work / "AppIcon.iconset", app / "Contents" / "Resources" / "AppIcon.icns"
        resize = ["sips", "-s", "format", "png", "-z"]
        icon = [
            resize + [str(n), str(n), str(build_app.ICON_SOURCE), "--out", str(iconset / name)]
            for name, n in build_app.iconset_entries()
        ]
        sign = ["codesign", "--force", "--options", "runtime", "--timestamp"]
        sign += ["--keychain", str(keychain)] if keychain else []
        sparkle = f"{app}/Contents/Frameworks/Sparkle.framework"
        helper = f"{app}/Contents/Helpers/sashwire"
        return [
            IDENTITY_LOOKUP + ([str(keychain)] if keychain else []),
            *self.universal_build(),
            *self.strip(work),
            *icon,
            ["iconutil", "--convert", "icns", "--output", str(icns), str(iconset)],
            ["otool", "-arch", "all", "-l", f"{app}/Contents/MacOS/Sashwire"],
            sign + ["--sign", DEVELOPER_ID_HASH, f"{sparkle}/Versions/B/Autoupdate"],
            sign + ["--sign", DEVELOPER_ID_HASH, f"{sparkle}/Versions/B/Updater.app"],
            sign + ["--sign", DEVELOPER_ID_HASH, sparkle],
            sign + ["--identifier", "org.vinnyt.sashwire.cli", "--sign", DEVELOPER_ID_HASH, helper],
            sign + ["--sign", DEVELOPER_ID_HASH, str(app)],
            ["codesign", "--verify", "--strict", "--verbose=2", str(app)],
            ["codesign", "--verify", "--strict", f"-R={build_app.CLI_REQUIREMENT}", helper],
            ["codesign", "--verify", "--strict", f"-R={build_app.APP_REQUIREMENT}", str(app)],
            ["codesign", "--verify", "--deep", "--strict", str(app)],
            *zip_commands(app, work / ZIP),
        ]

    def prebuilt_build_and_sign(self, work, keychain=None):
        """build_and_sign, building nothing: no swift command at all."""
        return [cmd for cmd in self.build_and_sign(work, keychain) if cmd[0] != "swift"]

    def notarize_and_publish(self, work, notary=KEYCHAIN_NOTARY, sparkle=KEYCHAIN_SPARKLE):
        """`notary` and `sparkle` are notarytool's and sign_update's key options."""
        app, archive = str(work / "Sashwire.app"), str(work / ZIP)
        return [
            ["xcrun", "--no-cache", "notarytool", "submit", archive, *notary, "--wait"],
            ["xcrun", "--no-cache", "stapler", "staple", app],
            ["xcrun", "--no-cache", "stapler", "validate", app],
            *zip_commands(work / "Sashwire.app", work / ZIP),
            ["spctl", "-a", "-vv", "-t", "exec", app],
            # sign_update's signature again just before each use.
            self.tool_check(),
            [str(self.sign_update), *sparkle, archive],
            # The feed, with the zip's key, keeping Sparkle's warning.
            self.tool_check(),
            [str(self.sign_update), *sparkle, str(work / "appcast.xml")],
            # The bucket again, just before publishing, then the zip the
            # feed lists.
            *self.bucket_check(),
            self.get(LAST_ZIP),
            # Both, as installed copies will check them: with the key in
            # that zip.
            self.verify(work, PUBLIC_KEY),
            # The zip only under a name nobody took, then read back; the
            # feed last, only over the one the recheck read.
            self.put(work / ZIP, "application/zip", "If-None-Match: *"),
            self.get(ZIP),
            self.put(work / "appcast.xml", "application/xml", self.if_match()),
            self.fetch_live_feed(work),
        ]

    def if_match(self):
        """The feed's PUT condition: the ETag of the feed the bucket held
        when the run began."""
        return f"If-Match: {etag(self.bucket_before['appcast.xml'])}"

    def verify(self, work, key):
        """verify_sparkle.swift checking the zip's and the feed's signatures with `key`."""
        # Without xcrun's cache, and with a module cache of its own.
        verifier = ["xcrun", "--no-cache", "swift"]
        verifier += ["-module-cache-path", str(work / "module-cache")]
        verifier += [str(build_app.ROOT / "scripts" / "verify_sparkle.swift")]
        archive = ["--archive", str(work / ZIP), SIGNATURE]
        return [*verifier, key, *archive, "--feed", str(work / "appcast.xml")]

    def fetch_live_feed(self, work):
        """curl saving what the feed's URL serves now beside the zip."""
        options = ["--fail", "--silent", "--show-error", "--proto", "=https", "--max-time", "30"]
        return ["curl", "--disable", *options, "--output", str(work / "live-appcast.xml"), FEED_URL]

    def assert_failed(self, code, stdout, stderr, prefix):
        """Exit 1, nothing on stdout, and stderr's first line starts with `prefix`."""
        self.assertEqual(code, 1, stderr)
        self.assertEqual(stdout, "")
        self.assertTrue(stderr.startswith(prefix), stderr)

    def assert_names_work_folder(self, stderr):
        """stderr's last line names the run's work folder."""
        self.assertEqual(stderr.splitlines()[-1], f"release: work files are in {self.work()}")

    def assert_bucket_untouched(self, fake=None):
        """The last run_main left every object in the bucket as it was;
        with `fake`, it put nothing either."""
        self.assertEqual(self.bucket_files(), self.bucket_before)
        if fake is not None:
            puts = [request for request in fake.bucket_requests() if request.startswith("PUT")]
            self.assertEqual(puts, [])

    def published_feed_date(self, feed_text):
        published = re.search(r"<pubDate>([^<]*)</pubDate>", feed_text)
        self.assertIsNotNone(published, feed_text)
        return email.utils.parsedate_to_datetime(published.group(1))


class ConstantsTests(unittest.TestCase):
    def test_a_read_with_its_retries_ends_before_the_tool_timeout(self):
        # Retries start only within the window; each try takes at most
        # BUCKET_TIMEOUT, so the last ends before build_app kills curl.
        worst = release_site.READ_RETRY_WINDOW + release_site.BUCKET_TIMEOUT
        self.assertLess(worst, build_app.TOOL_TIMEOUT)

    def test_values(self):
        # Verbatim from the plan. test_release_sign checks the keychain's names.
        self.assertEqual(release.DOWNLOAD_BASE, "https://sashwire.homelab.digital/updates/")

    def test_takes_no_tool_from_swiftpms_folder(self):
        # sign_update comes from --sign-update (sparkle_tools.py): CI's
        # release job runs no SwiftPM, so it has no .build (CAS-105).
        swiftpm = build_app.ROOT / ".build"
        paths = [value for value in vars(release).values() if isinstance(value, Path)]
        self.assertEqual([path for path in paths if swiftpm in path.parents], [])

    def test_the_feed_sits_beside_the_zips(self):
        self.assertEqual(build_app.FEED_URL, FEED_URL)
        self.assertEqual(release.DOWNLOAD_BASE + "appcast.xml", FEED_URL)

    def test_a_published_feed_has_about_10_minutes_to_go_live(self):
        # The site serves the bucket's objects at once; CI's release job has 90.
        self.assertEqual(release_site.LIVE_TIMEOUT, 600)
        self.assertEqual(release_site.LIVE_INTERVAL, 15)

    def test_the_bucket_is_reached_with_the_systems_curl(self):
        # Not whatever curl PATH finds first: it gets the token.
        self.assertEqual(release_site.CURL, CURL)
        self.assertEqual(release_site.bucket_url(R2_ACCOUNT), BUCKET_URL)
        self.assertEqual(release_site.SIGV4, SIGV4)

    def test_no_tracked_file_names_an_r2_account(self):
        # The account reaches the release only as --r2-account: CI's
        # R2_ACCOUNT_ID secret, the Mac's keychain (docs/RELEASING.md).
        listed = subprocess.run(
            [*GIT, "-C", ROOT, "ls-files", "-z"], check=True, capture_output=True
        ).stdout.decode()
        names = [name for name in listed.split("\0") if name]
        named = {}
        for name in names:
            path = build_app.ROOT / name
            if not path.is_file():
                continue
            found = account_ids(path.read_bytes()) - FAKE_ACCOUNTS
            if found:
                # The file and how many, never the IDs themselves.
                named[name] = len(found)

        # The controls: git listed this file, which holds the fakes. Any
        # other ID is reported only by file and count: CI's log of this
        # job isn't masked.
        self.assertIn("scripts/test_release.py", names)
        fakes = account_ids((build_app.ROOT / "scripts/test_release.py").read_bytes())
        self.assertTrue(FAKE_ACCOUNTS <= fakes, "test_release.py lost its fake accounts")
        self.assertEqual(named, {})

    def test_the_check_finds_an_account_id_in_any_form(self):
        # Made up, and built here, so no tracked file holds it.
        planted = hashlib.md5(b"planted").hexdigest()
        forms = [
            f"(`{planted}`), holds the feed",
            f'DEFAULT_ACCOUNT = "{planted}"',
            f"https://{planted}.r2.cloudflarestorage.com/sashwire-updates/",
            f"https://{planted}%2Er2.cloudflarestorage.com/",
            f"https%3A%2F%2F{planted}.r2.cloudflarestorage.com%2Fsashwire-updates",
            f'"\\n{planted}"',
            f"\\t{planted}",
            f"0x{planted}",
            planted.upper(),
            planted,
        ]
        # Part of a longer hex run: a SHA-256, 33 digits, 31.
        others = [planted * 2, (planted * 2).upper(), planted + "0", "a" + planted, planted[:-1]]
        for text in forms:
            with self.subTest(text=text):
                self.assertEqual(account_ids(text.encode()), {planted.encode()})
        for text in others:
            with self.subTest(text=text):
                self.assertEqual(account_ids(text.encode()), set())


class AppcastTests(unittest.TestCase):
    PUBLISHED = datetime(2026, 12, 4, 18, 30, 5, tzinfo=timezone.utc)

    def test_the_document(self):
        expected = (
            '<?xml version="1.0" encoding="utf-8"?>\n'
            f'<rss version="2.0" xmlns:sparkle="{SPARKLE_NAMESPACE}">\n'
            "  <channel>\n"
            "    <title>Sashwire</title>\n"
            "    <link>https://sashwire.homelab.digital/</link>\n"
            "    <item>\n"
            "      <title>Sashwire 1.2.3</title>\n"
            "      <pubDate>Fri, 04 Dec 2026 18:30:05 +0000</pubDate>\n"
            "      <sparkle:version>1.2.3</sparkle:version>\n"
            "      <sparkle:shortVersionString>1.2.3</sparkle:shortVersionString>\n"
            "      <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>\n"
            '      <enclosure url="https://sashwire.homelab.digital/updates/Sashwire-1.2.3.zip"'
            f' length="{SIGNED_LENGTH}" type="application/octet-stream"'
            f' sparkle:edSignature="{SIGNATURE}"/>\n'
            "    </item>\n"
            "  </channel>\n"
            "</rss>\n"
        )

        feed = release.appcast_xml("1.2.3", self.PUBLISHED, SIGNED_LENGTH, SIGNATURE)

        self.assertEqual(feed, expected)

    def test_published_is_rfc_2822(self):
        for published in (self.PUBLISHED, self.PUBLISHED.astimezone(timezone(timedelta(hours=-5)))):
            with self.subTest(published=published):
                feed = release.appcast_xml("1.2.3", published, 1, SIGNATURE)

                date = re.search(r"<pubDate>([^<]*)</pubDate>", feed).group(1)
                self.assertEqual(email.utils.parsedate_to_datetime(date), published)
                self.assertRegex(date, r"^\w{3}, \d{2} \w{3} \d{4} \d{2}:\d{2}:\d{2} [+-]\d{4}$")

    def test_values_are_escaped(self):
        version, signature = '1<2>&"3', 'a"b&c<d>'

        feed = release.appcast_xml(version, self.PUBLISHED, 7, signature)

        self.assertIn(f'sparkle:edSignature="a&quot;b&amp;c&lt;d&gt;"', feed)
        # Well-formed, and every value reads back as given.
        item = ElementTree.fromstring(feed).find("channel/item")
        sparkle = f"{{{SPARKLE_NAMESPACE}}}"
        self.assertEqual(item.findtext("title"), f"Sashwire {version}")
        self.assertEqual(item.findtext(f"{sparkle}version"), version)
        self.assertEqual(item.findtext(f"{sparkle}shortVersionString"), version)
        enclosure = item.find("enclosure")
        self.assertEqual(enclosure.get("url"), f"{release.DOWNLOAD_BASE}Sashwire-{version}.zip")
        self.assertEqual(enclosure.get("length"), "7")
        self.assertEqual(enclosure.get(f"{sparkle}edSignature"), signature)


class RefusalTests(ReleaseTestCase):
    def test_refuses_a_dev_release(self):
        for value in ("1.2.3-dev", "1.2.3-rc.1", "1.2.3+7"):
            with self.subTest(release=value):
                self.set_release(value)
                fake = self.fake()

                code, stdout, stderr = self.run_main(fake)

                self.assert_failed(code, stdout, stderr, "release: version: ")
                self.assertIn(value, stderr)
                self.assertEqual(fake.commands(), [])

    def test_refuses_a_dirty_tree(self):
        for args in ((), ("--dry-run",)):
            with self.subTest(args=args):
                fake = self.fake(**{f"{ROOT}|status": Reply(stdout=" M Sources/x.swift\n")})

                code, stdout, stderr = self.run_main(fake, *args)

                self.assert_failed(code, stdout, stderr, "release: repository: ")
                self.assertEqual(len(stderr.splitlines()), 1, stderr)
                self.assertEqual(fake.commands(), self.checks()[:1])
                self.assertEqual(list(self.temp_root.iterdir()), [])

    def test_refuses_head_without_the_matching_tag(self):
        for tags in ("", "v1.2.4\n", "1.2.3\n", "v1.2.30\nlatest\n"):
            with self.subTest(tags=tags):
                fake = self.fake(**{f"{ROOT}|--points-at": Reply(stdout=tags)})

                code, stdout, stderr = self.run_main(fake)

                self.assert_failed(code, stdout, stderr, "release: repository: ")
                self.assertIn("v1.2.3", stderr)
                self.assertEqual(fake.commands(), self.checks()[:2])

    def test_accepts_the_tag_among_others(self):
        fake = self.fake(**{f"{ROOT}|--points-at": Reply(stdout="latest\nv1.2.3\n")})

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        self.assertIn(ZIP, self.bucket.objects)

    def test_refuses_a_version_already_in_the_bucket(self):
        # A released zip is never replaced, not even by a re-run at the same tag.
        self.bucket.objects[ZIP] = b"released"
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        self.assert_failed(code, stdout, stderr, "release: bucket: ")
        self.assertIn(f"{ZIP} is in the bucket; a version is released only once", stderr)
        self.assertEqual(fake.commands(), self.checks()[:-1])
        self.assertEqual(self.bucket.objects[ZIP], b"released")

    def test_refuses_without_sign_update_before_building(self):
        cases = {"missing": self.sign_update.unlink, "not executable": self.make_unexecutable}
        for case, spoil in cases.items():
            with self.subTest(case=case):
                make_executable(self.sign_update)
                spoil()
                fake = self.fake()

                code, stdout, stderr = self.run_main(fake)

                self.assert_failed(code, stdout, stderr, "release: sparkle tools: ")
                self.assertIn(f"{self.sign_update} isn't an executable file", stderr)
                # No keychain access: nothing is signed, not even looked up.
                self.assertEqual(fake.commands(), self.checks()[:-1])

    def test_refuses_a_sign_update_signed_otherwise_before_building(self):
        # It reads the Sparkle key: only Sparkle's own, as fetched, runs.
        fake = self.fake(**{"--verify|-R=" + sparkle_tools.TOOL_REQUIREMENT: Reply(code=3)})

        code, stdout, stderr = self.run_main(fake)

        self.assert_failed(code, stdout, stderr, "release: sparkle tools: ")
        self.assertIn(f"{self.sign_update} isn't Sparkle 2.10.1's sign_update", stderr)
        self.assertEqual(fake.commands(), self.checks())

    def make_unexecutable(self):
        self.sign_update.chmod(0o644)

    def test_refuses_a_link_to_sign_update_before_building(self):
        # Taken as given, not resolved: a link could be pointed elsewhere
        # between the check and the use.
        link = self.tmp / "link" / "sign_update"
        link.parent.mkdir()
        link.symlink_to(self.sign_update)
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake, f"--sign-update={link}")

        self.assert_failed(code, stdout, stderr, "release: sparkle tools: ")
        self.assertIn(f"{link} isn't an executable file", stderr)
        self.assertEqual(fake.commands(), self.checks()[:-1])

    def test_refuses_sign_update_in_a_linked_swiftpm_folder(self):
        # .build itself may be a link to a folder elsewhere.
        elsewhere = self.tmp / "elsewhere"
        (elsewhere / "bin").mkdir(parents=True)
        linked = self.tmp / "checkout" / ".build"
        linked.parent.mkdir()
        linked.symlink_to(elsewhere)
        with mock.patch.object(release, "SWIFTPM_FOLDER", linked):
            for case, path in {
                "through .build": linked / "bin" / "sign_update",
                "where .build points": elsewhere / "bin" / "sign_update",
            }.items():
                with self.subTest(case=case):
                    stderr = self.assert_refused(f"--sign-update={path}", auth=True)

                    self.assertIn("--sign-update names a file in SwiftPM's .build", stderr)

    def test_refuses_swiftpms_sign_update(self):
        # A build's packages and plugins can change what is in .build.
        swiftpms = build_app.ROOT / ".build" / "artifacts" / "sparkle" / "Sparkle" / "bin"
        through_link = self.tmp / "checkout-build"
        through_link.symlink_to(build_app.ROOT / ".build")
        for case, path in {
            "in .build": swiftpms / "sign_update",
            "through a link": through_link / "artifacts" / "sign_update",
        }.items():
            with self.subTest(case=case):
                stderr = self.assert_refused(f"--sign-update={path}", auth=True)

                self.assertIn("--sign-update names a file in SwiftPM's .build", stderr)

    def test_refuses_a_token_file_others_may_use_before_any_request(self):
        # It holds the bucket's token: only its owner may read it.
        for mode in (0o640, 0o604, 0o620, 0o644):
            with self.subTest(mode=oct(mode)):
                self.auth.chmod(mode)
                fake = self.fake()

                code, stdout, stderr = self.run_main(fake)

                self.assert_failed(code, stdout, stderr, "release: bucket: ")
                self.assertIn(f"{self.auth} is open to other users (mode {mode:o})", stderr)
                self.assertIn("chmod 600", stderr)
                self.assertEqual(fake.commands(), self.checks()[:2])

    def test_refuses_a_missing_token_file_before_any_request(self):
        missing = self.tmp / "keys" / "missing"
        for case, path in {"missing": missing, "a folder": missing.parent}.items():
            with self.subTest(case=case):
                fake = self.fake()

                code, stdout, stderr = self.run_main(fake, *self.bucket_args(path), auth=False)

                self.assert_failed(code, stdout, stderr, "release: bucket: ")
                self.assertIn(f"{path} is not a file", stderr)
                self.assertEqual(fake.commands(), self.checks()[:2])


class ReleaseRunTests(ReleaseTestCase):
    def test_a_full_runs_commands_in_order(self):
        fake = self.fake()

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        work = self.work()
        expected = self.checks() + self.build_and_sign(work) + self.notarize_and_publish(work)
        self.assertEqual(fake.commands(), expected)

    def test_sign_update_is_checked_after_the_build_before_each_use(self):
        # A package's plugin may write where the tool lies while SwiftPM
        # builds; sign_update reads the Sparkle key.
        fake = self.fake()

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        commands = fake.commands()
        last_build = max(i for i, cmd in enumerate(commands) if cmd[0] == "swift")
        uses = [i for i, cmd in enumerate(commands) if cmd[0] == str(self.sign_update)]
        self.assertEqual(len(uses), 2, commands)
        for use in uses:
            with self.subTest(use=commands[use][-1]):
                self.assertEqual(commands[use - 1], self.tool_check())
                self.assertGreater(use - 1, last_build)

    def test_a_sign_update_changed_during_the_build_is_never_run(self):
        def swapped():
            self.sign_update.unlink()
            self.sign_update.symlink_to("/bin/sh")

        fake = self.fake(**{"--product|SashwireApp": Reply(effect=swapped)})

        code, stdout, stderr = self.run_main(fake)

        self.assert_failed(code, stdout, stderr, "release: sparkle tools: ")
        self.assertIn(f"{self.sign_update} isn't an executable file", stderr)
        self.assertNotIn(str(self.sign_update), fake.programs())
        self.assert_names_work_folder(stderr)
        self.assert_bucket_untouched(fake)

    def test_the_work_folder_is_made_after_the_build(self):
        # Package plugins may write the temporary folder while SwiftPM
        # builds; none runs once the work folder exists.
        during_build = []

        def building():
            during_build.extend(self.temp_root.iterdir())

        fake = self.fake(**{"--product|SashwireApp": Reply(effect=building)})

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        self.assertEqual(during_build, [])
        self.assertTrue(self.work().is_dir())

    def test_every_xcrun_call_skips_its_cache(self):
        # Sandboxed plugins can write xcrun's lookup cache, which xcrun and
        # the tools it stands in for (/usr/bin/git, strip, otool) read.
        fake = self.fake()

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        xcrun = [cmd for cmd in fake.commands() if cmd[0] == "xcrun"]
        self.assertEqual([cmd[2] for cmd in xcrun], ["notarytool", "stapler", "stapler", "swift"])
        for cmd in xcrun:
            with self.subTest(cmd=cmd[:3]):
                self.assertEqual(cmd[1], "--no-cache")
        for cmd, kwargs in fake.calls:
            with self.subTest(cmd=cmd[:3]):
                self.assertEqual(kwargs["env"]["xcrun_nocache"], "1")

    def test_the_verifier_gets_a_new_module_cache_of_its_own(self):
        # Not the per-user one, which sandboxed plugins can write and which
        # holds text modules naming where CryptoKit's code is.
        modes = []

        def verifying():
            cache = self.work() / "module-cache"
            modes.append((stat.S_IMODE(cache.lstat().st_mode), cache.is_dir()))

        fake = self.fake(**{"--feed": Reply(effect=verifying)})

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        verifier = [cmd for cmd in fake.commands() if "--feed" in cmd]
        self.assertEqual(verifier, [self.verify(self.work(), PUBLIC_KEY)])
        self.assertEqual(modes, [(0o700, True)])

    def test_the_module_cache_is_removed_once_verified(self):
        # Some 30 MB, of no use once the signatures verified.
        def compiled():
            (self.work() / "module-cache" / "CryptoKit.swiftmodule").write_text("module")

        fake = self.fake(**{"--feed": Reply(effect=compiled)})

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        self.assertFalse((self.work() / "module-cache").exists())

    def test_a_module_cache_made_meanwhile_is_refused(self):
        def made():
            (self.work() / "module-cache").mkdir()

        fake = self.fake(**{"notarytool": Reply(stdout=notary_output("Accepted"), effect=made)})

        code, stdout, stderr = self.run_main(fake)

        self.assert_failed(code, stdout, stderr, "release: verify signatures: ")
        self.assertIn("module-cache", stderr)
        self.assertNotIn("--feed", [arg for cmd in fake.commands() for arg in cmd])
        self.assert_bucket_untouched()

    def test_the_release_bundle_updates_itself(self):
        code, _, stderr = self.run_main(self.fake())

        self.assertEqual(code, 0, stderr)
        with open(self.work() / "Sashwire.app" / "Contents" / "Info.plist", "rb") as handle:
            info = plistlib.load(handle)
        self.assertEqual(info["SUFeedURL"], FEED_URL)
        self.assertIs(info["SUEnableAutomaticChecks"], True)
        self.assertIs(info["SUAutomaticallyUpdate"], False)
        self.assertEqual(info["CFBundleVersion"], VERSION)

    def test_publishes_the_stapled_zip_and_its_feed(self):
        code, _, stderr = self.run_main(self.fake())

        self.assertEqual(code, 0, stderr)
        # The second zip, made after stapling.
        self.assertEqual(zip_marker(self.bucket.objects[ZIP]), "zip 2")
        feed = self.bucket.objects["appcast.xml"].decode()
        published = self.published_feed_date(feed)
        self.assertLess(abs(datetime.now(timezone.utc) - published), timedelta(minutes=5))
        unsigned = release.appcast_xml(VERSION, published, SIGNED_LENGTH, SIGNATURE)
        # Signed for Sparkle: copies that require it read no other feed.
        self.assertEqual(feed, signed_feed(unsigned))

    def test_the_last_feeds_signature_is_replaced(self):
        # A fresh feed, signed once: the last release's signature, which
        # covered other bytes, doesn't stay behind to fail verification.
        old_signature = "C" * 86 + "=="
        last = signed_feed(release.appcast_xml("1.2.2", PUBLISHED, 1, SIGNATURE), old_signature)
        self.bucket.objects["appcast.xml"] = last.encode()

        code, _, stderr = self.run_main(self.fake())

        self.assertEqual(code, 0, stderr)
        feed = self.bucket.objects["appcast.xml"].decode()
        self.assertNotIn(old_signature, feed)
        published = self.published_feed_date(feed)
        unsigned = release.appcast_xml(VERSION, published, SIGNED_LENGTH, SIGNATURE)
        self.assertEqual(feed, signed_feed(unsigned))

    def test_publishes_the_zip_and_then_the_feed_each_with_its_type(self):
        fake = self.fake()

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        # The feed last, once the zip it names is there, read back whole.
        requests = fake.bucket_requests()
        self.assertEqual(requests[-3:], [f"PUT {ZIP}", f"GET {ZIP}", "PUT appcast.xml"])
        types = {ZIP: "application/zip", "appcast.xml": "application/xml"}
        self.assertEqual(self.bucket.types, types)
        # R2 refuses the zip's PUT if the name is taken, and the feed's if
        # the feed changed since the recheck.
        conditional = [cmd[-1] for cmd in fake.commands() if "If-None-Match: *" in cmd]
        self.assertEqual(conditional, [BUCKET_URL + ZIP])
        matched = [cmd[-1] for cmd in fake.commands() if self.if_match() in cmd]
        self.assertEqual(matched, [BUCKET_URL + "appcast.xml"])

    def test_every_put_carries_its_contents_md5(self):
        # R2 refuses bytes that don't match it (400 BadDigest).
        fake = self.fake()

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        puts = [cmd for cmd in fake.commands() if "--upload-file" in cmd]
        self.assertEqual(len(puts), 2)
        for cmd in puts:
            with self.subTest(name=cmd[-1]):
                content = Path(cmd[cmd.index("--upload-file") + 1]).read_bytes()
                self.assertIn(md5_header(content), cmd)

    def test_older_zips_stay(self):
        self.bucket.objects["Sashwire-1.2.1.zip"] = b"older zip"
        last = self.bucket.objects[LAST_ZIP]

        code, _, stderr = self.run_main(self.fake())

        self.assertEqual(code, 0, stderr)
        self.assertEqual(self.bucket.objects["Sashwire-1.2.1.zip"], b"older zip")
        self.assertEqual(self.bucket.objects[LAST_ZIP], last)
        self.assertEqual(zip_marker(self.bucket.objects[ZIP]), "zip 2")

    def test_prints_the_version_and_the_zips_sha256(self):
        code, stdout, stderr = self.run_main(self.fake())

        self.assertEqual(code, 0, stderr)
        digest = hashlib.sha256(self.bucket.objects[ZIP]).hexdigest()
        self.assertIn("Sashwire 1.2.3", stdout)
        self.assertIn(f"SHA-256 {digest}", stdout)

    def test_copies_what_it_published_to_the_published_folder(self):
        # CI waits for this feed, and uploads both for github-release.
        code, _, stderr = self.run_main(self.fake(), f"--published={self.published}")

        self.assertEqual(code, 0, stderr)
        copies = {path.name: path.read_bytes() for path in self.published.iterdir()}
        expected = {name: self.bucket.objects[name] for name in (ZIP, "appcast.xml")}
        self.assertEqual(copies, expected)

    def test_an_existing_published_folder_is_refused_before_building(self):
        # Only what this release published goes into it: never into a
        # folder that holds something already, found before anything is
        # built or published.
        for existing in ("folder", "file"):
            with self.subTest(existing=existing):
                self.reset_bucket()
                shutil.rmtree(self.published, ignore_errors=True)
                self.published.unlink(missing_ok=True)
                if existing == "folder":
                    self.published.mkdir()
                else:
                    self.published.write_text("")
                fake = self.fake()

                code, stdout, stderr = self.run_main(fake, f"--published={self.published}")

                made = "--published names the folder the release makes"
                failure = f"release: published folder: {self.published} already exists; {made}"
                self.assert_failed(code, stdout, stderr, failure)
                self.assertEqual(fake.commands(), self.checks())
                self.assert_bucket_untouched(fake)
                self.assertEqual(list(self.temp_root.iterdir()), [])

    def test_a_published_folder_made_meanwhile_fails_its_step_once_published(self):
        def made():
            self.published.mkdir()

        fake = self.fake(**{"notarytool": Reply(stdout=notary_output("Accepted"), effect=made)})

        code, stdout, stderr = self.run_main(fake, f"--published={self.published}")

        self.assert_failed(code, stdout, stderr, "release: published files: ")
        self.assertEqual(list(self.published.iterdir()), [])
        self.assertEqual(zip_marker(self.bucket.objects[ZIP]), "zip 2")
        self.assertNotIn("curl", fake.programs())
        self.assert_names_work_folder(stderr)

    def test_a_failed_publish_copies_nothing(self):
        self.bucket.answers[f"PUT {ZIP}"] = 500

        code, stdout, stderr = self.run_main(self.fake(), f"--published={self.published}")

        self.assert_failed(code, stdout, stderr, "release: upload zip: ")
        self.assertFalse(self.published.exists())

    def test_a_relative_token_file_is_resolved(self):
        previous = Path.cwd()
        os.chdir(self.tmp)
        self.addCleanup(os.chdir, previous)
        fake = self.fake()

        # Unresolved, "-x" style names could reach curl as options.
        code, _, stderr = self.run_main(fake, *self.bucket_args("keys/r2.curlrc"), auth=False)

        self.assertEqual(code, 0, stderr)
        self.assertEqual(fake.commands()[: len(self.checks())], self.checks())


class StopTests(ReleaseTestCase):
    def test_a_failed_requirement_check_stops_before_ditto(self):
        for requirement in (build_app.CLI_REQUIREMENT, build_app.APP_REQUIREMENT):
            with self.subTest(requirement=requirement):
                reply = Reply(stderr="failed to satisfy specified code requirement(s)", code=3)
                fake = self.fake(**{f"-R={requirement}": reply})

                code, stdout, stderr = self.run_main(fake)

                failure = "release: sign: codesign exited with status 3"
                self.assert_failed(code, stdout, stderr, failure)
                self.assertNotIn("ditto", fake.programs())
                self.assertNotIn("xcrun", fake.programs())

    def test_a_zip_with_appledouble_entries_stops_before_notarizing(self):
        def resource_fork():
            # Into the newest zip: the one ditto just made.
            with zipfile.ZipFile(self.work() / ZIP, "a") as archive:
                archive.writestr("__MACOSX/Sashwire.app/._Sashwire.app", "resource fork")

        fake = self.fake(**{"--norsrc": Reply(effect=resource_fork)})

        code, stdout, stderr = self.run_main(fake)

        self.assert_failed(code, stdout, stderr, "release: zip: ")
        self.assertIn("__MACOSX/", stderr)
        self.assertNotIn("xcrun", fake.programs())
        self.assert_bucket_untouched()

    def test_a_bundle_without_the_feed_stops_before_ditto(self):
        # Such a release would never update itself, would install updates
        # without asking, or would trust a feed that isn't signed.
        changes = {
            "no feed": {"SUFeedURL": None, "SUEnableAutomaticChecks": None},
            "silent installs": {"SUAutomaticallyUpdate": True},
            "another feed": {"SUFeedURL": "https://example.com/appcast.xml"},
            "unsigned feed": {"SURequireSignedFeed": None},
            "unpacks before verifying": {"SUVerifyUpdateBeforeExtraction": False},
            "verifies with no key": {"SUPublicEDKey": None},
        }
        assemble = build_app.assemble
        for case, change in changes.items():
            with self.subTest(case=case):

                def changed(*args, change=change, **kwargs):
                    app = assemble(*args, **kwargs)
                    plist = app / "Contents" / "Info.plist"
                    info = plistlib.loads(plist.read_bytes())
                    info.update(change)
                    info = {key: value for key, value in info.items() if value is not None}
                    plist.write_bytes(plistlib.dumps(info))
                    return app

                fake = self.fake()
                with mock.patch.object(build_app, "assemble", changed):
                    code, stdout, stderr = self.run_main(fake)

                self.assert_failed(code, stdout, stderr, "release: feed keys: ")
                for key in change:
                    self.assertIn(key, stderr)
                self.assertNotIn("ditto", fake.programs())

    def test_notarization_not_accepted_stops_before_stapling(self):
        replies = {
            "invalid": Reply(stdout=notary_output("Invalid")),
            "invalid, exit 1": Reply(stdout=notary_output("Invalid"), code=1),
            "no answer": Reply(
                stdout=notary_output("In Progress").rsplit("Processing", 1)[0],
                stderr="Error: timed out waiting for the submission\n",
                code=69,
            ),
        }
        for case, reply in replies.items():
            with self.subTest(case=case):
                fake = self.fake(notarytool=reply)

                code, stdout, stderr = self.run_main(fake)

                self.assert_failed(code, stdout, stderr, "release: notarize: ")
                submit = ["xcrun", "--no-cache", "notarytool", "submit"]
                self.assertEqual(fake.commands()[-1][:4], submit)
                # notarytool's own lines, which name the submission.
                self.assertIn(f"id: {SUBMISSION_ID}", stderr)
                self.assert_bucket_untouched()

    def test_a_notarization_timeout_still_names_the_submission(self):
        # subprocess.run attaches the output so far, as bytes, to the timeout.
        so_far = notary_output("In Progress").rsplit("Processing", 1)[0].encode()
        timeout = subprocess.TimeoutExpired(["xcrun"], release_sign.NOTARY_TIMEOUT, output=so_far)
        fake = self.fake(notarytool=Reply(raises=timeout))

        code, stdout, stderr = self.run_main(fake)

        self.assert_failed(code, stdout, stderr, "release: notarize: notarytool timed out")
        self.assertIn(f"id: {SUBMISSION_ID}", stderr)
        self.assertNotIn("stapler", [arg for cmd in fake.commands() for arg in cmd])

    def test_gatekeeper_without_notarized_developer_id_stops_before_sign_update(self):
        replies = {
            "rejected": Reply(stderr=SPCTL_UNNOTARIZED, code=3),
            "accepted otherwise": Reply(stderr="Sashwire.app: accepted\nsource=Developer ID\n"),
        }
        for case, reply in replies.items():
            with self.subTest(case=case):
                fake = self.fake(spctl=reply)

                code, stdout, stderr = self.run_main(fake)

                self.assert_failed(code, stdout, stderr, "release: gatekeeper: ")
                self.assertEqual(fake.programs()[-1], "spctl")
                # spctl's verdict. Its source= line reads like NAME=value, so
                # the shared filter hides it; the reason names the one wanted.
                verdict = reply.stderr.splitlines()[0]
                self.assertIn(f"    {verdict}", stderr.splitlines())
                self.assert_bucket_untouched()

    def test_unexpected_sign_update_output_stops_before_publishing(self):
        fake = self.fake(**{"--account": Reply(stdout="something else\n")})

        code, stdout, stderr = self.run_main(fake)

        self.assert_failed(code, stdout, stderr, "release: sign for Sparkle: ")
        self.assertEqual(fake.commands()[-1][0], str(self.sign_update))
        self.assert_bucket_untouched()

    def test_a_feed_not_signed_over_all_of_it_stops_before_publishing(self):
        # Installed copies that require a signed feed stop updating at such a feed.
        spoils = {
            "left unsigned": lambda text: text,
            "edited after signing": lambda text: signed_feed(text).replace("<title>", "<title>x"),
            "text after the signature": lambda text: signed_feed(text) + "<!-- later -->\n",
        }
        for case, spoil in spoils.items():
            with self.subTest(case=case):
                self.reset_bucket()
                shutil.rmtree(self.temp_root)
                self.temp_root.mkdir()
                fake = self.fake()
                fake.sign_feed = spoil

                code, stdout, stderr = self.run_main(fake)

                self.assert_failed(code, stdout, stderr, "release: sign feed: ")
                self.assertIn("appcast.xml", stderr)
                feed = str(self.work() / "appcast.xml")
                sign_feed = [str(self.sign_update), *KEYCHAIN_SPARKLE, feed]
                self.assertEqual(fake.commands()[-1], sign_feed)
                self.assert_bucket_untouched()
                self.assert_names_work_folder(stderr)

    def test_signatures_that_dont_verify_with_the_published_key_stop_before_publishing(self):
        # Installed copies would refuse the feed and the zip, and stop
        # updating: whatever signed them isn't the key they hold.
        line = "Sashwire-1.2.3.zip isn't signed with this public key"
        fake = self.fake(**{"--feed": Reply(stderr=f"{line}\n", code=65)})

        code, stdout, stderr = self.run_main(fake)

        self.assert_failed(code, stdout, stderr, "release: verify signatures: ")
        reason = stderr.splitlines()[0]
        self.assertIn(PUBLIC_KEY, reason)
        self.assertIn("nothing was published", reason)
        self.assertIn(f"    {line}", stderr.splitlines())
        self.assertEqual(fake.commands()[-1], self.verify(self.work(), PUBLIC_KEY))
        self.assert_bucket_untouched()
        self.assert_names_work_folder(stderr)

    def test_a_verifier_that_doesnt_run_isnt_called_a_key_mismatch(self):
        error = "verify_sparkle.swift:9:8: error: no such module 'CryptoKit'"
        fake = self.fake(**{"--feed": Reply(stderr=f"{error}\n", code=1)})

        code, stdout, stderr = self.run_main(fake)

        failure = "release: verify signatures: verify_sparkle.swift exited with status 1"
        self.assert_failed(code, stdout, stderr, failure)
        self.assertNotIn(PUBLIC_KEY, stderr.splitlines()[0])
        self.assertIn(f"    {error}", stderr.splitlines())
        self.assert_bucket_untouched()

    def test_a_failed_run_names_its_work_folder(self):
        fake = self.fake(notarytool=Reply(stdout=notary_output("Invalid")))

        code, stdout, stderr = self.run_main(fake)

        self.assert_failed(code, stdout, stderr, "release: notarize: ")
        self.assert_names_work_folder(stderr)


class BucketTests(ReleaseTestCase):
    """How the bucket's requests fail: each names its request, never the
    token, which curl reads from its config and never prints."""

    def test_a_request_curl_cant_make_names_it(self):
        error = "curl: (6) Could not resolve host: example.r2.cloudflarestorage.com"
        self.bucket.answers["GET appcast.xml"] = Reply(stderr=f"{error}\n", code=6)
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        failure = "release: bucket: GET appcast.xml: curl exited with status 6"
        self.assert_failed(code, stdout, stderr, failure)
        self.assertIn(error, stderr)
        self.assertEqual(fake.commands(), self.checks()[:3])

    def test_an_answer_other_than_found_or_missing_fails(self):
        cases = {
            "GET appcast.xml": (403, "AccessDenied"),
            f"HEAD {ZIP}": (500, ""),
        }
        for request, (status, code_name) in cases.items():
            with self.subTest(request=request):
                self.bucket.answers = {request: status}
                fake = self.fake()

                code, stdout, stderr = self.run_main(fake)

                self.assert_failed(code, stdout, stderr, f"release: bucket: {request}: ")
                answered = f"the bucket answered HTTP {status}"
                self.assertIn(f"{answered} ({code_name})" if code_name else answered, stderr)
                self.assertEqual(fake.commands()[-1][-1], BUCKET_URL + request.split()[1])

    def test_a_head_without_a_content_length_fails(self):
        self.bucket.answers[f"HEAD {ZIP}"] = Reply(stdout="200||")
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        answered = "the bucket answered without a Content-Length"
        self.assert_failed(code, stdout, stderr, f"release: bucket: HEAD {ZIP}: {answered}")

    def test_an_answer_without_a_status_fails(self):
        self.bucket.answers["GET appcast.xml"] = Reply(stdout="")
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        failure = "release: bucket: GET appcast.xml: curl printed no HTTP status"
        self.assert_failed(code, stdout, stderr, failure)
        self.assertEqual(fake.commands(), self.checks()[:3])

    def test_a_feed_without_an_etag_fails(self):
        # The feed is replaced only if it still has the ETag read here.
        self.bucket.etag_of = lambda data: None
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        answered = "the bucket answered without an ETag"
        self.assert_failed(code, stdout, stderr, f"release: bucket: GET appcast.xml: {answered}")

    def test_a_feed_with_a_weak_etag_fails(self):
        # If-Match compares strong ETags only: a weak one would never match.
        self.bucket.etag_of = lambda data: f'W/"{hashlib.md5(data).hexdigest()}"'
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        weak = "the bucket answered a weak ETag (W/…), which If-Match can't use"
        self.assert_failed(code, stdout, stderr, f"release: bucket: GET appcast.xml: {weak}")

    def test_without_a_feed_the_feed_is_put_only_while_there_is_none(self):
        # A release stops before publishing without a feed (no installed
        # key); the bucket's own rule still holds for a missing feed.
        self.bucket.objects.clear()
        fake = self.fake()
        bucket = release_site.Bucket(fake, self.auth, self.temp_root, R2_ACCOUNT)
        archive, feed = self.tmp / ZIP, self.tmp / "appcast.xml"
        archive.write_bytes(b"zip")
        feed.write_bytes(b"feed")

        listing = bucket.check(VERSION)
        self.bucket.objects["appcast.xml"] = b"put meanwhile"
        with self.assertRaises(build_steps.StepFailed) as raised:
            bucket.publish(archive, feed, listing)

        self.assertEqual(listing, release_site.Listing(None, None))
        changed = "the bucket's appcast.xml changed since the recheck, so it wasn't replaced"
        self.assertEqual(raised.exception.lines[0], f"upload feed: {changed}")
        self.assertEqual(fake.commands()[-1], self.put(feed, "application/xml", "If-None-Match: *"))
        self.assertEqual(self.bucket.objects["appcast.xml"], b"put meanwhile")

    def test_no_folder_for_the_requests_fails_the_upload_step(self):
        # Its scratch folder is made inside the first step, so a failure
        # to make it reads as that step's, never as a traceback.
        fake = self.fake()
        archive, feed = self.tmp / ZIP, self.tmp / "appcast.xml"
        archive.write_bytes(b"zip")
        feed.write_bytes(b"feed")
        bucket = release_site.Bucket(fake, self.auth, self.tmp / "missing", R2_ACCOUNT)

        with self.assertRaises(build_steps.StepFailed) as raised:
            bucket.publish(archive, feed, release_site.Listing(None, None))

        self.assertTrue(raised.exception.lines[0].startswith("upload zip: "))
        self.assertEqual(fake.commands(), [])

    def test_a_failed_request_never_shows_the_token(self):
        # curl reads the config and never prints it; nor does the release,
        # which shows only S3's error code from the body.
        failures = {
            "no answer": Reply(stderr="curl: (28) Operation timed out after 120000 ms\n", code=28),
            "refused": 403,
        }
        for case, answer in failures.items():
            with self.subTest(case=case):
                self.bucket.answers = {f"PUT {ZIP}": answer}

                code, stdout, stderr = self.run_main(self.fake())

                self.assert_failed(code, stdout, stderr, "release: upload zip: ")
                for hidden in (TOKEN_ID, TOKEN_SECRET):
                    self.assertNotIn(hidden, stdout + stderr)


class PublishStepTests(ReleaseTestCase):
    """The bucket is read again just before publishing; each stage of
    publishing fails as its own step, and docs/RELEASING.md says how to
    finish from each. The feed is put last, so it never names a zip the
    bucket lacks."""

    def meanwhile(self, change):
        """Overrides that make `change` happen while the release notarizes."""
        return {"notarytool": Reply(stdout=notary_output("Accepted"), effect=change)}

    def test_a_version_released_meanwhile_is_never_replaced(self):
        def released():
            self.bucket.objects[ZIP] = b"released"

        fake = self.fake(**self.meanwhile(released))

        code, stdout, stderr = self.run_main(fake)

        self.assert_failed(code, stdout, stderr, "release: bucket recheck: ")
        self.assertIn(f"{ZIP} is in the bucket; a version is released only once", stderr)
        self.assertEqual(fake.commands()[-1], self.head(ZIP))
        self.assertEqual(self.bucket.objects[ZIP], b"released")
        self.assert_names_work_folder(stderr)

    def test_a_failed_recheck_publishes_nothing(self):
        def unreachable():
            self.bucket.answers["GET appcast.xml"] = Reply(stderr="curl: (7) Failed\n", code=7)

        fake = self.fake(**self.meanwhile(unreachable))

        code, stdout, stderr = self.run_main(fake)

        failure = "release: bucket recheck: GET appcast.xml: curl exited with status 7"
        self.assert_failed(code, stdout, stderr, failure)
        self.assert_bucket_untouched(fake)
        self.assert_names_work_folder(stderr)

    def test_a_zip_put_meanwhile_is_kept_and_nothing_else_is_put(self):
        # Released from elsewhere after the recheck: R2 refuses the PUT
        # (If-None-Match: *), so the other zip stays and the feed with it.
        def released():
            self.bucket.objects[ZIP] = b"released"

        fake = self.fake(**{"--feed": Reply(effect=released)})

        code, stdout, stderr = self.run_main(fake)

        taken = "is already in the bucket; a version is released only once"
        failure = f"release: upload zip: {ZIP} {taken}"
        self.assert_failed(code, stdout, stderr, failure)
        self.assertEqual(fake.bucket_requests()[-1], f"PUT {ZIP}")
        self.assertEqual(self.bucket.objects[ZIP], b"released")
        self.assertEqual(self.bucket.objects["appcast.xml"], self.bucket_before["appcast.xml"])
        self.assert_names_work_folder(stderr)

    def test_a_failed_zip_upload_names_its_step(self):
        self.bucket.answers[f"PUT {ZIP}"] = 500
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        failure = f"release: upload zip: PUT {ZIP}: the bucket answered HTTP 500 (InternalError)"
        self.assert_failed(code, stdout, stderr, failure)
        self.assert_bucket_untouched()
        self.assert_names_work_folder(stderr)

    def test_a_zip_the_bucket_holds_at_another_size_stops_before_the_feed(self):
        self.bucket.store = lambda data: data[:-1]
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        self.assert_failed(code, stdout, stderr, "release: check zip: ")
        size = (self.work() / ZIP).stat().st_size
        self.assertIn(f"the bucket holds {size - 1} bytes as {ZIP}, not {size}", stderr)
        self.assertEqual(fake.bucket_requests()[-1], f"GET {ZIP}")
        self.assertEqual(self.bucket.objects["appcast.xml"], self.bucket_before["appcast.xml"])
        self.assert_names_work_folder(stderr)

    def test_a_zip_the_bucket_holds_with_other_bytes_stops_before_the_feed(self):
        self.bucket.store = lambda data: bytes(reversed(data))
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        self.assert_failed(code, stdout, stderr, "release: check zip: ")
        put = hashlib.sha256((self.work() / ZIP).read_bytes()).hexdigest()
        held = hashlib.sha256(self.bucket.objects[ZIP]).hexdigest()
        other = f"the bucket holds other bytes as {ZIP} than were put"
        self.assertIn(f"{other} (SHA-256 {held}, not {put})", stderr)
        self.assertEqual(fake.bucket_requests()[-1], f"GET {ZIP}")
        self.assertEqual(self.bucket.objects["appcast.xml"], self.bucket_before["appcast.xml"])

    def test_a_zip_gone_after_its_upload_stops_before_the_feed(self):
        self.bucket.answers[f"GET {ZIP}"] = 404
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        failure = f"release: check zip: the bucket has no {ZIP} after its upload"
        self.assert_failed(code, stdout, stderr, failure)
        self.assertEqual(self.bucket.objects["appcast.xml"], self.bucket_before["appcast.xml"])

    def test_a_zip_spoiled_on_the_way_is_refused(self):
        # Content-MD5: R2 refuses bytes other than those sent.
        self.bucket.transit = lambda data: data[:-1]
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        answered = "the bucket answered HTTP 400 (BadDigest)"
        self.assert_failed(code, stdout, stderr, f"release: upload zip: PUT {ZIP}: {answered}")
        self.assert_bucket_untouched()

    def test_a_feed_changed_since_the_recheck_is_kept(self):
        # Changed after the recheck read it: R2 refuses the PUT (If-Match),
        # so the feed put meanwhile stays.
        def changed():
            self.write_feed("1.2.2")
            self.bucket.objects["appcast.xml"] += b"<!-- changed -->"

        fake = self.fake(**{"--feed": Reply(effect=changed)})

        code, stdout, stderr = self.run_main(fake)

        changed_feed = "the bucket's appcast.xml changed since the recheck, so it wasn't replaced"
        self.assert_failed(code, stdout, stderr, f"release: upload feed: {changed_feed}")
        self.assertTrue(self.bucket.objects["appcast.xml"].endswith(b"<!-- changed -->"))
        self.assertEqual(zip_marker(self.bucket.objects[ZIP]), "zip 2")
        self.assert_names_work_folder(stderr)

    def test_a_failed_feed_upload_names_its_step(self):
        self.bucket.answers["PUT appcast.xml"] = 403
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        answered = "the bucket answered HTTP 403 (AccessDenied)"
        failure = f"release: upload feed: PUT appcast.xml: {answered}"
        self.assert_failed(code, stdout, stderr, failure)
        # The zip is out, under its own name; the feed doesn't list it yet.
        self.assertEqual(zip_marker(self.bucket.objects[ZIP]), "zip 2")
        self.assertEqual(self.bucket.objects["appcast.xml"], self.bucket_before["appcast.xml"])
        self.assert_names_work_folder(stderr)


class InstalledKeyTests(ReleaseTestCase):
    """The zip and the feed are verified with the key installed copies
    hold: the one in the newest published zip. The bundle may carry
    another only in the release that changes keys, which names the
    published one in PREVIOUS_PUBLIC_KEY."""

    def release_with(self, bundle_key=PUBLIC_KEY, previous=None, **overrides):
        """Runs a release whose bundle carries `bundle_key`, with
        PREVIOUS_PUBLIC_KEY set to `previous`."""
        fake = self.fake(**overrides)
        with (
            mock.patch.object(sparkle_bundle, "SPARKLE_PUBLIC_KEY", bundle_key),
            mock.patch.object(sparkle_bundle, "PREVIOUS_PUBLIC_KEY", previous),
        ):
            code, stdout, stderr = self.run_main(fake)
        return fake, code, stdout, stderr

    def verified_key(self, fake):
        """The key the verifier was given."""
        verifier = [cmd for cmd in fake.commands() if "--feed" in cmd]
        self.assertEqual(len(verifier), 1, fake.commands())
        return verifier[0][verifier[0].index("--archive") - 1]

    def assert_refused_before_verifying(self, fake, code, stdout, stderr):
        """Stopped once the bucket was read again: no verifier, nothing
        published."""
        self.assert_failed(code, stdout, stderr, "release: verify signatures: ")
        self.assertEqual(fake.commands()[-1][0], CURL)
        self.assertNotIn("--feed", [arg for cmd in fake.commands() for arg in cmd])
        self.assert_bucket_untouched(fake)
        self.assert_names_work_folder(stderr)

    def test_signatures_are_verified_with_the_published_key(self):
        self.publish_feed(LAST_VERSION, OTHER_KEY)

        fake, code, _, stderr = self.release_with(bundle_key=OTHER_KEY)

        self.assertEqual(code, 0, stderr)
        self.assertEqual(self.verified_key(fake), OTHER_KEY)

    def test_the_key_comes_from_the_zip_of_the_version_the_feed_lists(self):
        # Not the last name: 1.2.9 sorts after 1.2.10.
        self.publish_feed("1.2.10")
        self.bucket.objects["Sashwire-1.2.9.zip"] = released_zip(OTHER_KEY)

        fake, code, _, stderr = self.release_with(**self.set_version("1.3.0"))

        self.assertEqual(code, 0, stderr)
        self.assertEqual(self.verified_key(fake), PUBLIC_KEY)
        self.assertIn("GET Sashwire-1.2.10.zip", fake.bucket_requests())

    def test_the_key_is_read_from_the_bucket_as_it_is_before_publishing(self):
        # Released elsewhere meanwhile: 1.2.5 changed keys, so copies that
        # took it hold the new one.
        changed = Reply(
            stdout=notary_output("Accepted"), effect=lambda: self.publish_feed("1.2.5", OTHER_KEY)
        )

        fake, code, _, stderr = self.release_with(
            bundle_key=OTHER_KEY, notarytool=changed, **self.set_version("1.3.0")
        )

        self.assertEqual(code, 0, stderr)
        self.assertEqual(self.verified_key(fake), OTHER_KEY)

    def test_the_zip_is_read_from_a_private_folder_removed_after(self):
        fake, code, _, stderr = self.release_with()

        self.assertEqual(code, 0, stderr)
        self.assertIn((LAST_ZIP, 0o700), self.bucket.downloads)
        self.assertEqual(
            [path.name for path in self.temp_root.iterdir()], [self.work().name]
        )

    def test_the_release_that_changes_the_key_verifies_with_the_published_one(self):
        # Installed copies hold the published key; the bundle carries the next.
        fake, code, _, stderr = self.release_with(bundle_key=OTHER_KEY, previous=PUBLIC_KEY)

        self.assertEqual(code, 0, stderr)
        self.assertEqual(self.verified_key(fake), PUBLIC_KEY)
        with open(self.work() / "Sashwire.app" / "Contents" / "Info.plist", "rb") as handle:
            self.assertEqual(plistlib.load(handle)["SUPublicEDKey"], OTHER_KEY)

    def test_after_a_key_change_a_release_still_signing_with_the_old_key_is_refused(self):
        # The release that changed keys is out, so copies hold the new one.
        # Left set, PREVIOUS_PUBLIC_KEY would have the old key checked.
        self.publish_feed(LAST_VERSION, OTHER_KEY)

        result = self.release_with(bundle_key=OTHER_KEY, previous=PUBLIC_KEY)

        self.assert_refused_before_verifying(*result)
        stderr = result[-1]
        self.assertIn("clear PREVIOUS_PUBLIC_KEY: the rotation is already out", stderr)

    def test_a_previous_key_without_a_key_change_is_refused(self):
        result = self.release_with(previous=OTHER_KEY)

        self.assert_refused_before_verifying(*result)
        self.assertIn("clear PREVIOUS_PUBLIC_KEY: the rotation is already out", result[-1])

    def test_a_key_change_without_the_published_key_as_previous_is_refused(self):
        for previous in (None, THIRD_KEY):
            with self.subTest(previous=previous):
                self.reset_bucket()
                shutil.rmtree(self.temp_root)
                self.temp_root.mkdir()

                result = self.release_with(bundle_key=OTHER_KEY, previous=previous)

                self.assert_refused_before_verifying(*result)
                reason = result[-1].splitlines()[0]
                for key in (PUBLIC_KEY, OTHER_KEY, "PREVIOUS_PUBLIC_KEY"):
                    self.assertIn(key, reason)

    def test_a_zip_holding_two_apps_is_refused(self):
        # Which app's key installed copies hold would be a guess.
        info = plistlib.dumps({"SUPublicEDKey": PUBLIC_KEY})
        self.bucket.objects[LAST_ZIP] = zip_bytes(
            {"Sashwire.app/Contents/Info.plist": info, "Other.app/Contents/Info.plist": info}
        )

        result = self.release_with()

        self.assert_refused_before_verifying(*result)
        self.assertIn(f"{LAST_ZIP} holds 2 apps", result[-1].splitlines()[0])

    def test_an_oversized_info_plist_is_refused_unread(self):
        # A zip bomb in the bucket can't fill memory: the size the zip
        # declares is checked first, and zipfile reads no more than it.
        padding = "x" * release_site.INFO_PLIST_LIMIT
        info = plistlib.dumps({"SUPublicEDKey": PUBLIC_KEY, "Padding": padding})
        entries = {"Sashwire.app/Contents/Info.plist": info}
        self.bucket.objects[LAST_ZIP] = zip_bytes(entries, zipfile.ZIP_DEFLATED)

        reads = mock.patch.object(
            zipfile.ZipFile, "read", autospec=True, side_effect=zipfile.ZipFile.read
        )
        with reads as read:
            result = self.release_with()

        self.assert_refused_before_verifying(*result)
        reason = result[-1].splitlines()[0]
        self.assertIn(f"{LAST_ZIP}'s Info.plist is {len(info)} bytes", reason)
        self.assertIn("more than 1 MiB", reason)
        read.assert_not_called()

    def test_without_a_published_key_the_release_stops(self):
        # Never the bundle's key instead: that is what this check is for.
        objects = self.bucket.objects
        spoils = {
            "no feed": (lambda: objects.pop("appcast.xml"), "the bucket has no appcast.xml"),
            "no zip": (lambda: objects.pop(LAST_ZIP), f"the bucket has no {LAST_ZIP}"),
            "no key in the app": (
                lambda: objects.update({LAST_ZIP: released_zip(None)}),
                f"{LAST_ZIP}'s app has no SUPublicEDKey",
            ),
            "no app in the zip": (
                lambda: objects.update({LAST_ZIP: zip_bytes({"README": b"no app"})}),
                f"{LAST_ZIP} holds 0 apps",
            ),
            "not a zip": (
                lambda: objects.update({LAST_ZIP: b"not a zip"}),
                f"{LAST_ZIP} can't be read as a released zip",
            ),
        }
        for case, (spoil, named) in spoils.items():
            with self.subTest(case=case):
                self.reset_bucket()
                shutil.rmtree(self.temp_root)
                self.temp_root.mkdir()
                spoil()

                result = self.release_with()

                self.assert_refused_before_verifying(*result)
                self.assertIn(named, result[-1].splitlines()[0])


class LiveFeedTests(ReleaseTestCase):
    """Once the feed is put, the release waits until the feed's URL serves
    it: installed copies see it."""

    def serve_after(self, fetches, before):
        """A serve() that answers `before` (bytes, or a Reply) to the first
        `fetches` fetches, then the published feed."""
        fetched = itertools.count()
        return lambda: before if next(fetched) < fetches else self.published_feed_bytes()

    def test_waits_until_the_url_serves_the_published_feed(self):
        fake = self.fake()
        fake.serve = self.serve_after(3, b"the last release's feed")

        code, stdout, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        self.assertIn("Sashwire 1.2.3 published", stdout)
        self.assertEqual(fake.commands().count(self.fetch_live_feed(self.work())), 4)
        self.assertEqual(self.clock.sleeps, [15, 15, 15])
        waiting = f"release: waiting up to 10 minutes for {FEED_URL} to serve the published feed"
        self.assertEqual(stderr.splitlines(), [waiting, "release: live after 45 s"])

    def test_a_failed_fetch_is_tried_again(self):
        fake = self.fake()
        not_yet = "curl: (22) The requested URL returned error: 404"
        fake.serve = self.serve_after(2, Reply(stderr=f"{not_yet}\n", code=22))

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        self.assertEqual(fake.commands().count(self.fetch_live_feed(self.work())), 3)

    def test_a_feed_not_served_within_10_minutes_fails_loudly(self):
        for case, served in {
            "another feed": b"the last release's feed",
            "no answer": Reply(stderr="curl: (28) Operation timed out\n", code=28),
        }.items():
            with self.subTest(case=case):
                self.reset_bucket()
                shutil.rmtree(self.temp_root)
                self.temp_root.mkdir()
                self.clock.sleeps.clear()
                fake = self.fake()
                fake.serve = lambda served=served: served

                code, stdout, stderr = self.run_main(fake)

                self.assertEqual(code, 1, stderr)
                self.assertEqual(stdout, "")
                published = hashlib.sha256(self.published_feed_bytes()).hexdigest()
                failure = next(line for line in stderr.splitlines() if "live feed" in line)
                self.assertTrue(failure.startswith("release: live feed: after 600 s, "), failure)
                for named in (FEED_URL, published, "just published"):
                    self.assertIn(named, failure)
                # Every 15 s for 10 minutes, then no more.
                self.assertEqual(self.clock.sleeps, [15] * 40)
                self.assertEqual(fake.commands()[-1], self.fetch_live_feed(self.work()))
                self.assertEqual(zip_marker(self.bucket.objects[ZIP]), "zip 2")
                self.assert_names_work_folder(stderr)

    def test_without_waiting_the_release_fetches_nothing(self):
        # CI waits in a step of its own, once the keys are gone.
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake, "--no-wait")

        self.assertEqual(code, 0, stderr)
        work = self.work()
        published = self.checks() + self.build_and_sign(work) + self.notarize_and_publish(work)
        self.assertEqual(published[-1], self.fetch_live_feed(work))
        self.assertEqual(fake.commands(), published[:-1])
        self.assertNotIn("waiting", stderr)
        self.assertEqual(stdout.splitlines()[0], f"Sashwire {VERSION} published")

    def test_waiting_alone_fetches_until_the_url_serves_the_published_feed(self):
        # As CI's Release step left it, with --no-wait.
        published = f"--published={self.published}"
        self.assertEqual(self.run_main(self.fake(), published, "--no-wait")[0], 0)
        shutil.rmtree(self.temp_root)
        self.temp_root.mkdir()
        fake = ReleaseRunner({})
        fake.serve = self.serve_after(2, b"the last release's feed")

        code, stdout, stderr = self.run_main(fake, "--wait-live", published, auth=False)

        self.assertEqual(code, 0, stderr)
        self.assertEqual(stdout, "")
        # No tool but curl, so neither a tag nor the token is needed.
        self.assertEqual(fake.commands(), [self.fetch_live_feed(self.work())] * 3)
        self.assertEqual(self.clock.sleeps, [15, 15])
        self.assertIn(f"release: waiting up to 10 minutes for {FEED_URL}", stderr)
        self.assert_bucket_untouched()

    def test_waiting_alone_fails_as_the_release_would(self):
        self.published.mkdir()
        (self.published / "appcast.xml").write_bytes(self.published_feed_bytes())
        fake = ReleaseRunner({})
        fake.serve = lambda: b"the last release's feed"

        published = f"--published={self.published}"
        code, stdout, stderr = self.run_main(fake, "--wait-live", published, auth=False)

        self.assertEqual(code, build_app.EXIT_FAILED, stderr)
        self.assertEqual(stdout, "")
        failure = next(line for line in stderr.splitlines() if "live feed" in line)
        self.assertTrue(failure.startswith("release: live feed: after 600 s, "), failure)
        self.assertIn(hashlib.sha256(self.published_feed_bytes()).hexdigest(), failure)
        self.assertEqual(self.clock.sleeps, [15] * 40)
        self.assert_names_work_folder(stderr)

    def test_curl_reads_no_config_file_but_the_tokens(self):
        # HOME is passed, so curl would otherwise read ~/.curlrc. The
        # live fetch needs no token; the bucket's requests read only it.
        fake = self.fake()

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        fetches = [cmd for cmd in fake.commands() if cmd[0] in ("curl", CURL)]
        self.assertEqual({cmd[0] for cmd in fetches}, {"curl", CURL})
        for cmd in fetches:
            with self.subTest(cmd=cmd[-1]):
                self.assertEqual(cmd[1], "--disable")
                configs = [cmd[i + 1] for i, arg in enumerate(cmd) if arg in ("--config", "-K")]
                self.assertEqual(configs, [str(self.auth)] if cmd[0] == CURL else [])

    def test_a_failure_shows_what_the_url_served_last(self):
        fake = self.fake()
        fake.serve = lambda: b"the last release's feed"

        _, _, stderr = self.run_main(fake)

        served = hashlib.sha256(b"the last release's feed").hexdigest()
        self.assertIn(f"    it serves SHA-256 {served}", stderr.splitlines())


class EnvironmentTests(ReleaseTestCase):
    def test_git_reads_no_global_config_and_runs_no_hook_or_fsmonitor(self):
        fake = self.fake()

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        gits = [cmd for cmd in fake.commands() if "git" in cmd]
        self.assertEqual(len(gits), 2)
        for cmd in gits:
            with self.subTest(cmd=cmd[-2:]):
                self.assertEqual(cmd[: len(GIT)], GIT)

    def test_every_tool_gets_the_clean_env(self):
        fake = self.fake()

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        self.assert_clean_envs(fake)

    def test_every_call_is_captured_and_timed_and_checked_unless_its_output_is(self):
        fake = self.fake()

        code, _, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        self.assertEqual(fake.commands()[-1][-1], FEED_URL)
        for cmd, kwargs in fake.calls:
            with self.subTest(cmd=cmd[:3]):
                self.assertIs(kwargs.get("capture_output"), True)
                self.assertIs(kwargs.get("text"), True)
                self.assertGreater(kwargs.get("timeout") or 0, 0)
                # notarytool's, spctl's, the verifier's, curl's and the
                # tool check's answers are read, whatever their exit.
                read = "notarytool" in cmd or cmd[0] in ("spctl", "curl", CURL) or "--feed" in cmd
                read = read or cmd == self.tool_check()
                self.assertIs(kwargs.get("check"), not read)

    def test_notarization_may_take_an_hour(self):
        fake = self.fake()

        self.run_main(fake)

        notarize = next(kwargs for cmd, kwargs in fake.calls if "notarytool" in cmd)
        self.assertEqual(notarize.get("timeout"), release_sign.NOTARY_TIMEOUT)
        self.assertGreaterEqual(release_sign.NOTARY_TIMEOUT, 3600)

    def test_nothing_prints_a_secret(self):
        # A failing tool that prints its environment, as some do.
        dump = f"GITHUB_TOKEN={SHELL_SECRET}\nerror: failed to sign\n"
        failing = {"--account": Reply(stderr=dump, code=1)}
        for override, expected_code in (({}, 0), (failing, 1)):
            with self.subTest(override=list(override)):
                code, stdout, stderr = self.run_main(self.fake(**override))

                self.assertEqual(code, expected_code, stderr)
                for hidden in (SHELL_SECRET, TOKEN_ID, TOKEN_SECRET):
                    self.assertNotIn(hidden, stdout + stderr)

    def test_the_token_is_never_read_and_reaches_curl_only_as_its_configs_path(self):
        # Unreadable: any read would fail the run. stat still works.
        self.auth.chmod(0)
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake)

        self.assertEqual(code, 0, stderr)
        with_token = [cmd[0] for cmd in fake.commands() if str(self.auth) in cmd]
        self.assertEqual(set(with_token), {CURL})
        self.assertEqual(len(with_token), len(fake.bucket_requests()))
        self.assert_clean_envs(fake)
        for hidden in (TOKEN_ID, TOKEN_SECRET):
            with self.subTest(hidden=hidden):
                self.assertNotIn(hidden, stdout + stderr)
                self.assertNotIn(hidden, " ".join(arg for cmd in fake.commands() for arg in cmd))


class DryRunTests(ReleaseTestCase):
    def setUp(self):
        super().setUp()
        # A branch: a -dev release, no tag.
        self.set_release("1.2.3-dev")

    def dry_run(self, fake, auth=False):
        """A dry run, without the bucket's token unless `auth`."""
        return self.run_main(fake, "--dry-run", auth=auth)

    def test_builds_signs_and_zips_then_stops(self):
        fake = self.fake(**{f"{ROOT}|--points-at": Reply(stdout="")})

        code, _, stderr = self.dry_run(fake)

        self.assertEqual(code, 0, stderr)
        expected = self.checks()[:1] + self.build_and_sign(self.work())
        self.assertEqual(fake.commands(), expected)
        # No notarytool, stapler, spctl, sign_update or bucket request.
        self.assert_bucket_untouched()

    def test_writes_the_feed_beside_the_zip(self):
        code, _, stderr = self.dry_run(self.fake())

        self.assertEqual(code, 0, stderr)
        work = self.work()
        self.assertEqual(zip_marker((work / ZIP).read_bytes()), "zip 1")
        feed = (work / "appcast.xml").read_text(encoding="utf-8")
        published = self.published_feed_date(feed)
        # Never signed for Sparkle, so it can't be published by mistake.
        size = (work / ZIP).stat().st_size
        expected = release.appcast_xml("1.2.3", published, size, release.DRY_RUN_SIGNATURE)
        self.assertEqual(feed, expected)

    def test_the_bundle_updates_itself_as_a_release_would(self):
        code, _, stderr = self.dry_run(self.fake())

        self.assertEqual(code, 0, stderr)
        with open(self.work() / "Sashwire.app" / "Contents" / "Info.plist", "rb") as handle:
            info = plistlib.load(handle)
        self.assertEqual(info["SUFeedURL"], FEED_URL)
        self.assertEqual(info["CFBundleVersion"], "1.2.3")

    def test_needs_no_sign_update(self):
        self.sign_update.unlink()

        code, _, stderr = self.dry_run(self.fake())

        self.assertEqual(code, 0, stderr)

    def test_prints_the_version_hash_and_folder(self):
        code, stdout, stderr = self.dry_run(self.fake())

        self.assertEqual(code, 0, stderr)
        self.assertIn("Sashwire 1.2.3", stdout)
        digest = hashlib.sha256((self.work() / ZIP).read_bytes()).hexdigest()
        self.assertIn(f"SHA-256 {digest}", stdout)
        self.assertIn(str(self.work()), stdout)
        self.assertIn("dry run", stdout.lower())

    def test_every_tool_gets_the_clean_env(self):
        fake = self.fake()

        code, _, stderr = self.dry_run(fake)

        self.assertEqual(code, 0, stderr)
        self.assertEqual(fake.commands()[-1][:2], ["codesign", "--verify"])
        for cmd, kwargs in fake.calls:
            with self.subTest(cmd=cmd[:3]):
                self.assertEqual(set(kwargs.get("env")), CLEAN_ENV_KEYS)

    def test_with_the_token_it_reads_the_bucket_as_a_release_would(self):
        # Read only: the feed and the zip's name before building, then the
        # key installed copies hold.
        fake = self.fake()

        code, _, stderr = self.dry_run(fake, auth=True)

        self.assertEqual(code, 0, stderr)
        expected = self.checks()[:1] + self.bucket_check() + self.build_and_sign(self.work())
        self.assertEqual(fake.commands(), expected + [self.get(LAST_ZIP)])
        self.assert_bucket_untouched(fake)

    def test_with_the_token_it_refuses_what_a_release_would(self):
        self.write_feed("1.2.3")
        fake = self.fake()

        code, stdout, stderr = self.dry_run(fake, auth=True)

        self.assert_failed(code, stdout, stderr, "release: bucket: ")
        self.assertIn("the bucket's appcast.xml lists 1.2.3; 1.2.3 is not newer", stderr)
        self.assertEqual(fake.commands(), self.checks()[:1] + [self.get("appcast.xml")])

    def test_with_the_token_the_app_must_carry_the_key_installed_copies_hold(self):
        fake = self.fake()

        with mock.patch.object(sparkle_bundle, "SPARKLE_PUBLIC_KEY", OTHER_KEY):
            code, stdout, stderr = self.dry_run(fake, auth=True)

        self.assert_failed(code, stdout, stderr, "release: installed key: ")
        mismatch = f"the app carries {OTHER_KEY}, but installed copies hold {PUBLIC_KEY}"
        self.assertIn(mismatch, stderr)
        self.assertEqual(fake.commands()[-1], self.get(LAST_ZIP))
        self.assert_bucket_untouched(fake)


class BuildOnlyTests(ReleaseTestCase):
    """CI's first phase: the build, with no key or token on the runner."""

    def run_build(self, fake):
        return self.run_main(fake, "--build-only", auth=False)

    def test_builds_universal_and_prints_only_the_bin_folder(self):
        fake = self.fake()

        code, stdout, stderr = self.run_build(fake)

        self.assertEqual(code, 0, stderr)
        self.assertEqual(stdout, f"{self.bin_dir}\n")
        # No find-identity, codesign, ditto, notarytool or bucket request.
        self.assertEqual(fake.commands(), self.checks()[:2] + self.universal_build())
        self.assert_bucket_untouched()
        # Nothing assembled, so no work folder.
        self.assertEqual(list(self.temp_root.iterdir()), [])

    def test_every_tool_gets_the_clean_env(self):
        fake = self.fake()

        code, _, stderr = self.run_build(fake)

        self.assertEqual(code, 0, stderr)
        for cmd, kwargs in fake.calls:
            with self.subTest(cmd=cmd[:3]):
                self.assertEqual(set(kwargs.get("env")), CLEAN_ENV_KEYS)

    def test_refuses_a_dev_release(self):
        self.set_release("1.2.3-dev")
        fake = self.fake()

        code, stdout, stderr = self.run_build(fake)

        self.assert_failed(code, stdout, stderr, "release: version: ")
        self.assertEqual(fake.commands(), [])

    def test_refuses_head_without_the_matching_tag(self):
        fake = self.fake(**{f"{ROOT}|--points-at": Reply(stdout="v1.2.4\n")})

        code, stdout, stderr = self.run_build(fake)

        self.assert_failed(code, stdout, stderr, "release: repository: ")
        self.assertEqual(fake.commands(), self.checks()[:2])

    def test_needs_no_sign_update(self):
        # The release job fetches its own (sparkle_tools.py).
        self.sign_update.unlink()
        fake = self.fake()

        code, _, stderr = self.run_build(fake)

        self.assertEqual(code, 0, stderr)
        self.assertEqual(fake.commands(), self.checks()[:2] + self.universal_build())

    def test_a_failed_build_prints_no_folder(self):
        # CI reads stdout as the folder to release.
        fake = self.fake(**{"--product|SashwireApp": Reply(stderr="error: no space\n", code=1)})

        code, stdout, stderr = self.run_build(fake)

        self.assert_failed(code, stdout, stderr, "release: build: swift exited with status 1")


class PrebuiltTests(ReleaseTestCase):
    """CI's second phase: releases what --build-only built, building nothing."""

    def test_skips_the_build(self):
        fake = self.fake()

        code, _, stderr = self.run_main(fake, f"--prebuilt={self.prebuilt}")

        self.assertEqual(code, 0, stderr)
        work = self.work()
        expected = self.checks() + self.prebuilt_build_and_sign(work)
        self.assertEqual(fake.commands(), expected + self.notarize_and_publish(work))

    def test_runs_nothing_from_swiftpms_folder(self):
        # CI's release job runs no SwiftPM, so it has no .build (CAS-105).
        fake = self.fake()

        code, _, stderr = self.run_main(fake, *self.ci_args())

        self.assertEqual(code, 0, stderr)
        swiftpm = f"{ROOT}/.build"
        self.assertEqual([cmd for cmd in fake.commands() if any(swiftpm in arg for arg in cmd)], [])

    def test_assembles_from_the_folder(self):
        code, _, stderr = self.run_main(self.fake(), f"--prebuilt={self.prebuilt}")

        self.assertEqual(code, 0, stderr)
        contents = self.work() / "Sashwire.app" / "Contents"
        self.assertEqual((contents / "MacOS" / "Sashwire").read_text(), "prebuilt app")
        self.assertEqual((contents / "Helpers" / "sashwire").read_text(), "prebuilt cli")
        self.assertTrue((contents / "Frameworks" / "Sparkle.framework").is_dir())

    def test_a_folder_missing_a_piece_is_refused_before_signing(self):
        spoils = {
            "SashwireApp": lambda folder: (folder / "SashwireApp").unlink(),
            "sashwire": lambda folder: (folder / "sashwire").chmod(0o644),
            "Sparkle.framework": lambda folder: shutil.rmtree(folder / "Sparkle.framework"),
        }
        for index, (piece, spoil) in enumerate(spoils.items()):
            with self.subTest(piece=piece):
                folder = make_bin_folder(self.tmp / f"spoiled-{index}")
                spoil(folder)
                fake = self.fake()

                code, stdout, stderr = self.run_main(fake, f"--prebuilt={folder}")

                self.assert_failed(code, stdout, stderr, "release: prebuilt: ")
                self.assertIn(piece, stderr)
                # No find-identity: nothing is looked up, let alone signed.
                self.assertEqual(fake.commands(), self.checks())
                self.assertEqual(list(self.temp_root.iterdir()), [])


class KeychainTests(ReleaseTestCase):
    """CI's release keychain. On a self-hosted runner the Mac's own
    keychains may hold the same identity, which the lookup would count
    too; so the lookup and codesign use only this keychain."""

    def test_the_lookup_and_signing_use_only_the_keychain(self):
        fake = self.fake()

        code, _, stderr = self.run_main(
            fake, f"--prebuilt={self.prebuilt}", f"--keychain={self.keychain}"
        )

        self.assertEqual(code, 0, stderr)
        work = self.work()
        expected = self.checks() + self.prebuilt_build_and_sign(work, self.keychain)
        self.assertEqual(fake.commands(), expected + self.notarize_and_publish(work))


class PrivatePathTests(ReleaseTestCase):
    """No shipped executable may hold this Mac's checkout or home folder.
    The bundle's copies are stripped of debug symbols, then searched; the
    stand-in strip leaves them as they are."""

    def assert_fails_at_paths(self, fake, *args, path, executable):
        code, stdout, stderr = self.run_main(fake, *args)

        self.assert_failed(code, stdout, stderr, "release: paths: ")
        self.assertIn(path, stderr)
        self.assertIn(executable, stderr)
        # Stripped, then nothing more: no icon, no codesign.
        self.assertEqual(fake.commands()[-2:], self.strip(self.work()))
        self.assertNotIn("codesign", fake.programs())
        self.assert_names_work_folder(stderr)
        self.assert_bucket_untouched()

    def test_the_checkout_path_fails_before_signing(self):
        make_executable(self.bin_dir / "SashwireApp", f"built in {ROOT}/Sources/SashwireApp")
        fake = self.fake()

        self.assert_fails_at_paths(fake, path=ROOT, executable="Contents/MacOS/Sashwire")
        expected = [*self.checks(), IDENTITY_LOOKUP, *self.universal_build()]
        self.assertEqual(fake.commands(), expected + self.strip(self.work()))

    def test_the_home_folder_fails_before_signing(self):
        home = self.environ["HOME"]
        make_executable(self.bin_dir / "sashwire", f"cache in {home}/Library")

        self.assert_fails_at_paths(self.fake(), path=home, executable="Contents/Helpers/sashwire")

    def test_a_prebuilt_folder_is_checked_too(self):
        make_executable(self.prebuilt / "sashwire", f"built in {ROOT}/Sources/sashwire")

        prebuilt = f"--prebuilt={self.prebuilt}"
        self.assert_fails_at_paths(
            self.fake(), prebuilt, path=ROOT, executable="Contents/Helpers/sashwire"
        )

    def test_a_dry_run_is_checked_too(self):
        self.set_release("1.2.3-dev")
        make_executable(self.bin_dir / "SashwireApp", f"built in {ROOT}/Sources/SashwireApp")
        fake = self.fake(**{f"{ROOT}|--points-at": Reply(stdout="")})

        self.assert_fails_at_paths(
            fake, "--dry-run", path=ROOT, executable="Contents/MacOS/Sashwire"
        )


class OptionTests(ReleaseTestCase):
    """Options that don't go together are refused before anything runs."""

    def release_options(self):
        """The options only a release that publishes takes, with values,
        --published aside."""
        return {
            "--prebuilt": [f"--prebuilt={self.prebuilt}"],
            "--notary-key": self.notary_args(),
            "--sparkle-key": [f"--sparkle-key={self.sparkle_key}"],
            "--sign-update": [f"--sign-update={self.sign_update}"],
            "--keychain": [f"--keychain={self.keychain}"],
            "--no-wait": ["--no-wait"],
        }

    def test_a_release_needs_the_token(self):
        # It reads the bucket before building, and publishes to it.
        for args in ([], self.ci_args()):
            with self.subTest(args=args):
                error = self.assert_refused(*args).splitlines()[-1]

                self.assertIn("a release needs --updates-auth", error)

    def test_a_release_needs_sign_update(self):
        # sign_update as sparkle_tools.py fetched it, never SwiftPM's.
        for args in ([], self.ci_args()[:-1]):
            with self.subTest(args=args):
                error = self.assert_refused(*args, auth=True).splitlines()[-1]

                self.assertIn("a release needs --sign-update", error)
                self.assertIn("scripts/sparkle_tools.py", error)

    def test_a_dry_run_takes_no_release_option(self):
        # A dry run neither notarizes, signs for Sparkle nor publishes.
        options = {**self.release_options(), "--published": [f"--published={self.published}"]}
        for option, args in options.items():
            with self.subTest(option=option):
                error = self.assert_refused("--dry-run", *args).splitlines()[-1]

                self.assertIn(f"--dry-run doesn't take {option}", error)

    def test_a_build_takes_no_token_and_no_release_option(self):
        # In CI the token and the keys are written after the build.
        options = {
            "--updates-auth": [f"--updates-auth={self.auth}"],
            "--r2-account": [f"--r2-account={R2_ACCOUNT}"],
            "--dry-run": ["--dry-run"],
            "--published": [f"--published={self.published}"],
            **self.release_options(),
        }
        for option, args in options.items():
            with self.subTest(option=option):
                error = self.assert_refused("--build-only", *args).splitlines()[-1]

                self.assertIn(f"--build-only doesn't take {option}", error)

    def test_waiting_takes_only_the_published_folder(self):
        # It needs no token: it fetches the feed's public URL.
        options = {
            "--updates-auth": [f"--updates-auth={self.auth}"],
            "--r2-account": [f"--r2-account={R2_ACCOUNT}"],
            "--dry-run": ["--dry-run"],
            "--build-only": ["--build-only"],
            **self.release_options(),
        }
        published = f"--published={self.published}"
        for option, args in options.items():
            with self.subTest(option=option):
                error = self.assert_refused("--wait-live", published, *args).splitlines()[-1]

                self.assertIn(f"--wait-live doesn't take {option}", error)

    def test_a_smoke_test_needs_the_token(self):
        error = self.assert_refused("--smoke-test").splitlines()[-1]

        self.assertIn("--smoke-test needs --updates-auth", error)

    def test_a_smoke_test_takes_only_the_token(self):
        # It tries the token, and nothing else.
        options = {
            "--dry-run": ["--dry-run"],
            "--build-only": ["--build-only"],
            "--wait-live": ["--wait-live"],
            "--published": [f"--published={self.published}"],
            **self.release_options(),
        }
        for option, args in options.items():
            with self.subTest(option=option):
                refused = self.assert_refused("--smoke-test", *args, auth=True)

                self.assertIn(f"--smoke-test doesn't take {option}", refused.splitlines()[-1])

    def test_waiting_needs_the_published_folder(self):
        error = self.assert_refused("--wait-live").splitlines()[-1]

        self.assertIn("--wait-live needs --published", error)

    def test_the_notary_options_go_together(self):
        values = dict(zip(NOTARY_OPTIONS, self.notary_args()))
        for count in (1, 2):
            for given in itertools.combinations(NOTARY_OPTIONS, count):
                with self.subTest(given=given):
                    args = [values[option] for option in given]

                    error = self.assert_refused(*args, auth=True).splitlines()[-1]

                    for option in NOTARY_OPTIONS:
                        self.assertIn(option, error)

    def test_an_empty_id_is_refused(self):
        # A missing CI secret reads as an empty value.
        for option in ("--notary-key-id", "--notary-issuer"):
            with self.subTest(option=option):
                args = [
                    f"{option}=" if arg.startswith(f"{option}=") else arg
                    for arg in self.notary_args()
                ]

                error = self.assert_refused(*args, auth=True).splitlines()[-1]

                self.assertIn(f"argument {option}: empty", error)


class R2AccountTests(ReleaseTestCase):
    """The bucket's S3 URL names the Cloudflare account --r2-account
    gives, which no file in the repository names. A malformed one is
    refused before anything runs, and never shown."""

    # Not an account ID, which is 32 lowercase hex digits and nothing else.
    MALFORMED = (
        "",
        R2_ACCOUNT[:-1],
        R2_ACCOUNT + "0",
        R2_ACCOUNT.upper(),
        R2_ACCOUNT + "\n",
        " " + R2_ACCOUNT,
        "g" * 32,
        "evil.example/x?y=",
    )

    def test_the_bucket_url_names_the_account_given(self):
        other = f"https://{OTHER_ACCOUNT}.r2.cloudflarestorage.com/sashwire-updates/"

        self.assertEqual(release_site.bucket_url(R2_ACCOUNT), BUCKET_URL)
        self.assertEqual(release_site.bucket_url(OTHER_ACCOUNT), other)

    def test_every_request_goes_to_the_accounts_bucket(self):
        fake = self.fake()
        args = ["--smoke-test", f"--updates-auth={self.auth}", f"--r2-account={OTHER_ACCOUNT}"]

        code, _, stderr = self.run_main(fake, *args, auth=False)

        self.assertEqual(code, 0, stderr)
        urls = [cmd[-1] for cmd in fake.commands() if cmd[0] == CURL]
        scratch = f"https://{OTHER_ACCOUNT}.r2.cloudflarestorage.com/sashwire-updates/{SMOKE_TEST}"
        self.assertEqual(urls, [scratch] * 8)

    def test_a_run_that_reaches_the_bucket_needs_the_account(self):
        # No default: the repository names no account.
        runs = {
            "release": [f"--sign-update={self.sign_update}"],
            "dry run": ["--dry-run"],
            "smoke test": ["--smoke-test"],
        }
        for case, args in runs.items():
            with self.subTest(case=case):
                error = self.assert_refused(f"--updates-auth={self.auth}", *args)

                self.assertIn("--updates-auth needs --r2-account", error.splitlines()[-1])

    def test_the_account_goes_only_with_the_token(self):
        # Without the token nothing reaches the bucket, so nothing needs it.
        error = self.assert_refused("--dry-run", f"--r2-account={R2_ACCOUNT}")

        self.assertIn("--r2-account goes with --updates-auth", error.splitlines()[-1])

    def test_a_malformed_account_is_refused_and_never_shown(self):
        for value in self.MALFORMED:
            with self.subTest(value=value):
                args = [f"--updates-auth={self.auth}", f"--r2-account={value}", "--smoke-test"]

                error = self.assert_refused(*args)

                expected = "argument --r2-account: not a Cloudflare account ID"
                self.assertIn(expected, error.splitlines()[-1])
                self.assertIn("32 lowercase hex digits", error.splitlines()[-1])
                if value.strip():
                    self.assertNotIn(value.strip(), error)

    def test_a_buckets_repr_never_shows_the_account(self):
        bucket = release_site.Bucket(self.fake(), self.auth, self.temp_root, R2_ACCOUNT)

        self.assertNotIn(R2_ACCOUNT, repr(bucket))

    def test_the_bucket_refuses_a_malformed_account(self):
        # release.py refuses one first; the bucket never builds a URL
        # from one either.
        for value in (*self.MALFORMED, None):
            with self.subTest(value=value):
                with self.assertRaises(build_steps.BuildError) as raised:
                    release_site.Bucket(self.fake(), self.auth, self.temp_root, value)

                self.assertIn("32 lowercase hex digits", str(raised.exception))
                if value and value.strip():
                    self.assertNotIn(value.strip(), str(raised.exception))
                with self.assertRaises(build_steps.BuildError):
                    release_site.bucket_url(value)


class SmokeTestTests(ReleaseTestCase):
    """--smoke-test tries the token with the release's own requests, on a
    scratch name the site never serves: a put, a second put that
    If-None-Match: * must refuse, a head, a put If-Match its ETag, one
    If-Match another ETag that must be refused, a get, a delete, and a
    head that finds nothing. It never names the feed or a zip."""

    def smoke_requests(self, held=release_site.SMOKE_TEST_CONTENT):
        """The smoke test's requests; `held` is what the bucket holds once
        put, whose ETag the put over it names."""
        scratch = Path(self.downloads()) / SMOKE_TEST
        content = release_site.SMOKE_TEST_CONTENT

        def put(condition):
            return self.put(scratch, "application/octet-stream", condition, content=content)

        head, get, delete = self.head(SMOKE_TEST), self.get(SMOKE_TEST), self.delete(SMOKE_TEST)
        only_new, matching = put("If-None-Match: *"), put(f"If-Match: {self.bucket.etag_of(held)}")
        stale = put(f'If-Match: "{"0" * 32}"')
        return [only_new, only_new, head, matching, stale, get, delete, head]

    def smoke_test(self, fake):
        return self.run_main(fake, "--smoke-test")

    def test_no_folder_for_the_requests_fails_its_first_step(self):
        self.temp_root.rmdir()
        fake = self.fake()

        code, stdout, stderr = self.smoke_test(fake)

        self.assert_failed(code, stdout, stderr, "release: smoke put: ")
        self.assertEqual(fake.commands(), [])

    def test_tries_each_request_on_the_scratch_name_only(self):
        fake = self.fake()

        code, _, stderr = self.smoke_test(fake)

        self.assertEqual(code, 0, stderr)
        self.assertEqual(fake.commands(), self.smoke_requests())
        names = {request.split()[1] for request in fake.bucket_requests()}
        self.assertEqual(names, {SMOKE_TEST})
        self.assert_bucket_untouched()
        self.assertEqual(list(self.temp_root.iterdir()), [])
        self.assert_clean_envs(fake)
        self.assertLess(len(release_site.SMOKE_TEST_CONTENT), 100)

    def test_says_what_it_found(self):
        for etag_of, md5 in ((etag, "yes"), (lambda data: '"not-an-md5"', "no")):
            with self.subTest(md5=md5):
                self.bucket.etag_of = etag_of

                code, stdout, stderr = self.smoke_test(self.fake())

                self.assertEqual(code, 0, stderr)
                expected = [
                    "smoke test passed: the token puts, reads and deletes in sashwire-updates",
                    "If-None-Match: * refused a second put of smoke-test (HTTP 412)",
                    "If-Match took smoke-test's ETag and refused another (HTTP 412)",
                    f"the ETag of an object put in one request is its MD5: {md5}",
                ]
                self.assertEqual(stdout.splitlines(), expected)

    def test_a_bucket_that_ignores_the_condition_fails_and_is_cleaned_up(self):
        self.bucket.honours = {"If-Match"}
        fake = self.fake()

        code, stdout, stderr = self.smoke_test(fake)

        failure = f"release: smoke put again: the bucket replaced {SMOKE_TEST} "
        self.assert_failed(code, stdout, stderr, failure + "despite If-None-Match: *")
        self.assertEqual(fake.commands(), self.smoke_requests()[:2] + [self.delete(SMOKE_TEST)])
        self.assert_bucket_untouched()

    def test_a_bucket_that_ignores_if_match_fails_and_is_cleaned_up(self):
        self.bucket.honours = {"If-None-Match"}
        fake = self.fake()

        code, stdout, stderr = self.smoke_test(fake)

        replaced = f'the bucket replaced {SMOKE_TEST} despite If-Match: "{"0" * 32}"'
        self.assert_failed(code, stdout, stderr, f"release: smoke put stale: {replaced}")
        self.assertEqual(fake.commands(), self.smoke_requests()[:5] + [self.delete(SMOKE_TEST)])
        self.assert_bucket_untouched()

    def test_a_bucket_that_refuses_its_own_etag_fails(self):
        # The put over the object names the ETag HEAD answered.
        self.bucket.honours = {"If-None-Match", "If-Match"}
        self.bucket.answers[f"HEAD {SMOKE_TEST}"] = Reply(stdout='200|28|"head-etag"')
        fake = self.fake()

        code, stdout, stderr = self.smoke_test(fake)

        refused = f'the bucket refused a put of {SMOKE_TEST} with its own ETag ("head-etag")'
        self.assert_failed(code, stdout, stderr, f"release: smoke put matching: {refused}")
        self.assertIn('If-Match: "head-etag"', fake.commands()[3])
        self.assertEqual(fake.commands()[-1], self.delete(SMOKE_TEST))

    def test_answers_without_an_etag_fail_and_are_cleaned_up(self):
        content = release_site.SMOKE_TEST_CONTENT
        cases = {
            "HEAD": (lambda: setattr(self.bucket, "etag_of", lambda data: None), 3),
            "GET": (
                lambda: self.bucket.answers.update(
                    {f"GET {SMOKE_TEST}": Reply(stdout=f"200|{len(content)}|")}
                ),
                6,
            ),
        }
        for method, (spoil, asked) in cases.items():
            with self.subTest(method=method):
                self.bucket.etag_of = etag
                self.bucket.answers = {}
                expected = self.smoke_requests()[:asked] + [self.delete(SMOKE_TEST)]
                spoil()
                fake = self.fake()

                code, stdout, stderr = self.smoke_test(fake)

                step = {"HEAD": "smoke head", "GET": "smoke get"}[method]
                answered = f"{method} {SMOKE_TEST}: the bucket answered without an ETag"
                self.assert_failed(code, stdout, stderr, f"release: {step}: {answered}")
                self.assertEqual(fake.commands(), expected)
                self.assert_bucket_untouched()

    def test_other_bytes_read_back_fail_and_are_cleaned_up(self):
        self.bucket.store = lambda data: data.upper()
        fake = self.fake()

        code, stdout, stderr = self.smoke_test(fake)

        failure = f"release: smoke get: the bucket returned other bytes for {SMOKE_TEST}"
        self.assert_failed(code, stdout, stderr, failure + " than were put")
        held = release_site.SMOKE_TEST_CONTENT.upper()
        expected = self.smoke_requests(held)[:6] + [self.delete(SMOKE_TEST)]
        self.assertEqual(fake.commands(), expected)
        self.assert_bucket_untouched()

    def test_a_cleanup_that_raises_keeps_the_first_failure(self):
        # The delete after a failure is best effort: whatever its request
        # raises, the failure shown is the step's.
        for raised in (OSError("no curl"), ValueError("embedded null byte")):
            with self.subTest(raised=type(raised).__name__):
                self.reset_bucket()
                self.bucket.store = lambda data: data.upper()
                self.bucket.answers[f"DELETE {SMOKE_TEST}"] = Reply(raises=raised)
                fake = self.fake()

                code, stdout, stderr = self.smoke_test(fake)

                failure = f"release: smoke get: the bucket returned other bytes for {SMOKE_TEST}"
                self.assert_failed(code, stdout, stderr, failure + " than were put")

    def test_a_scratch_object_left_before_is_kept_and_named(self):
        self.bucket.objects[SMOKE_TEST] = b"left by an earlier smoke test"
        fake = self.fake()

        code, stdout, stderr = self.smoke_test(fake)

        left = f"{SMOKE_TEST} is already in the bucket, left by an earlier smoke test"
        self.assert_failed(code, stdout, stderr, f"release: smoke put: {left}")
        self.assertIn("docs/RELEASING.md", stderr)
        self.assertEqual(fake.commands(), self.smoke_requests()[:1])
        self.assert_bucket_untouched()

    def test_a_refused_delete_names_its_step(self):
        self.bucket.answers[f"DELETE {SMOKE_TEST}"] = 403

        code, stdout, stderr = self.smoke_test(self.fake())

        answered = "the bucket answered HTTP 403 (AccessDenied)"
        failure = f"release: smoke delete: DELETE {SMOKE_TEST}: {answered}"
        self.assert_failed(code, stdout, stderr, failure)
        for hidden in (TOKEN_ID, TOKEN_SECRET):
            self.assertNotIn(hidden, stdout + stderr)

    def test_an_object_still_there_after_its_delete_fails(self):
        self.bucket.answers[f"DELETE {SMOKE_TEST}"] = 204

        code, stdout, stderr = self.smoke_test(self.fake())

        failure = f"release: smoke gone: {SMOKE_TEST} is still in the bucket after its delete"
        self.assert_failed(code, stdout, stderr, failure)

    def test_an_open_token_file_is_refused_before_any_request(self):
        self.auth.chmod(0o644)
        fake = self.fake()

        code, stdout, stderr = self.smoke_test(fake)

        self.assert_failed(code, stdout, stderr, f"release: smoke put: {self.auth} is open")
        self.assertEqual(fake.commands(), [])
        self.assertEqual(list(self.temp_root.iterdir()), [])


class KeyFileTests(ReleaseTestCase):
    """CI's keys come as files: notarytool and sign_update read them; this
    script only passes their paths."""

    def test_notarytool_takes_the_api_key_instead_of_the_profile(self):
        fake = self.fake()

        code, _, stderr = self.run_main(fake, *self.notary_args())

        self.assertEqual(code, 0, stderr)
        work = self.work()
        notary, _ = self.key_options()
        publish = self.notarize_and_publish(work, notary=notary)
        self.assertEqual(fake.commands(), self.checks() + self.build_and_sign(work) + publish)

    def test_sign_update_takes_the_key_file_instead_of_the_account(self):
        fake = self.fake()

        code, _, stderr = self.run_main(fake, f"--sparkle-key={self.sparkle_key}")

        self.assertEqual(code, 0, stderr)
        work = self.work()
        _, sparkle = self.key_options()
        publish = self.notarize_and_publish(work, sparkle=sparkle)
        self.assertEqual(fake.commands(), self.checks() + self.build_and_sign(work) + publish)

    def test_a_ci_release_runs_commands_in_order(self):
        fake = self.fake()

        code, _, stderr = self.run_main(fake, *self.ci_args())

        self.assertEqual(code, 0, stderr)
        work = self.work()
        notary, sparkle = self.key_options()
        expected = self.checks() + self.prebuilt_build_and_sign(work)
        expected += self.notarize_and_publish(work, notary=notary, sparkle=sparkle)
        self.assertEqual(fake.commands(), expected)

    def test_a_missing_key_file_is_refused_before_building(self):
        missing = self.tmp / "keys" / "missing"
        cases = {
            "notary key missing": [*self.notary_args()[1:], f"--notary-key={missing}"],
            "sparkle key missing": [f"--sparkle-key={missing}"],
            "a folder": [f"--sparkle-key={missing.parent}"],
            "keychain missing": [f"--keychain={missing}"],
        }
        for case, args in cases.items():
            with self.subTest(case=case):
                fake = self.fake()

                code, stdout, stderr = self.run_main(fake, *args)

                self.assert_failed(code, stdout, stderr, "release: key files: ")
                path = args[-1].split("=", 1)[1]
                self.assertIn(path, stderr)
                self.assertEqual(fake.commands(), self.checks())
                self.assertEqual(list(self.temp_root.iterdir()), [])

    def test_relative_paths_are_resolved(self):
        # Unresolved, "-" would be sign_update's standard input.
        (self.tmp / "-").write_text(KEY_CONTENT)
        previous = Path.cwd()
        os.chdir(self.tmp)
        self.addCleanup(os.chdir, previous)
        fake = self.fake()
        relative = [
            "--prebuilt=prebuilt",
            "--notary-key=keys/notary.p8",
            f"--notary-key-id={NOTARY_KEY_ID}",
            f"--notary-issuer={NOTARY_ISSUER}",
            "--sparkle-key=-",
            "--sign-update=sparkle/sign_update",
            "--keychain=keys/release.keychain-db",
        ]

        code, _, stderr = self.run_main(fake, *relative)

        self.assertEqual(code, 0, stderr)
        work = self.work()
        notary, _ = self.key_options()
        sparkle = ("--ed-key-file", str(self.tmp / "-"))
        expected = self.checks() + self.prebuilt_build_and_sign(work, self.keychain)
        expected += self.notarize_and_publish(work, notary=notary, sparkle=sparkle)
        self.assertEqual(fake.commands(), expected)

    def test_keys_are_never_read_and_reach_only_their_tools(self):
        # Unreadable: any read would fail the run.
        for key in (self.notary_key, self.sparkle_key):
            key.chmod(0)
        fake = self.fake()

        code, stdout, stderr = self.run_main(fake, *self.ci_args())

        self.assertEqual(code, 0, stderr)
        paths = {str(self.notary_key), str(self.sparkle_key)}
        with_keys = [cmd[:3] for cmd in fake.commands() if paths & set(cmd)]
        # sign_update twice: the zip, then the feed.
        sign_update = [str(self.sign_update), "--ed-key-file", str(self.sparkle_key)]
        notarytool = ["xcrun", "--no-cache", "notarytool"]
        self.assertEqual(with_keys, [notarytool, sign_update, sign_update])
        self.assert_clean_envs(fake)
        for hidden in (*paths, KEY_CONTENT):
            with self.subTest(hidden=hidden):
                self.assertNotIn(hidden, stdout + stderr)
                for _, kwargs in fake.calls:
                    self.assertNotIn(hidden, " ".join(kwargs["env"].values()))
        self.assertNotIn(KEY_CONTENT, " ".join(arg for cmd in fake.commands() for arg in cmd))


class NotNewerTests(ReleaseTestCase):
    """A release never publishes a version older than, or equal to, the
    newest one in the bucket's feed: installs never go backwards."""

    def setUp(self):
        super().setUp()
        # Each test publishes the versions it compares.
        self.bucket.objects.clear()

    def test_refuses_a_version_not_newer_than_the_feeds_before_building(self):
        self.write_feed("0.1.1")
        for version in ("0.1.0", "0.1.1"):
            with self.subTest(version=version):
                fake = self.fake(**self.set_version(version))

                code, stdout, stderr = self.run_main(fake)

                self.assert_failed(code, stdout, stderr, "release: bucket: ")
                listed = f"the bucket's appcast.xml lists 0.1.1; {version} is not newer"
                self.assertIn(listed, stderr)
                self.assertEqual(fake.commands(), self.checks()[:3])

    def test_a_newer_version_released_meanwhile_is_refused(self):
        self.write_feed("0.1.0")
        newer = Reply(stdout=notary_output("Accepted"), effect=lambda: self.write_feed("0.1.2"))
        fake = self.fake(notarytool=newer, **self.set_version("0.1.1"))

        code, stdout, stderr = self.run_main(fake)

        self.assert_failed(code, stdout, stderr, "release: bucket recheck: ")
        self.assertIn("lists 0.1.2", stderr)
        self.assertEqual(fake.bucket_requests()[-1], "GET appcast.xml")
        # Nothing put: the newer feed stays, and no zip is added.
        self.assertEqual(list(self.bucket.objects), ["appcast.xml"])
        self.assertIn(b"<sparkle:version>0.1.2<", self.bucket.objects["appcast.xml"])

    def test_without_a_feed_no_version_is_refused(self):
        fake = self.fake(**self.set_version("0.1.0"))

        code, stdout, stderr = self.run_main(fake)

        # Past both version checks; only the key check, which needs a
        # published release, stops it.
        self.assert_failed(code, stdout, stderr, "release: verify signatures: ")
        self.assertEqual(fake.bucket_requests().count("GET appcast.xml"), 2)
        self.assertEqual(self.bucket.objects, {})

    def test_versions_compare_as_numbers(self):
        # As text, 0.1.10 sorts before 0.1.9.
        cases = {
            ("0.1.9", "0.1.10"): build_app.EXIT_OK,
            ("0.9.9", "0.10.0"): build_app.EXIT_OK,
            ("0.1.10", "0.1.9"): build_app.EXIT_FAILED,
            ("1.0.0", "0.10.10"): build_app.EXIT_FAILED,
        }
        for (published, version), expected in cases.items():
            with self.subTest(published=published, version=version):
                self.bucket.objects.clear()
                self.publish_feed(published)
                fake = self.fake(**self.set_version(version))

                code, _, stderr = self.run_main(fake)

                self.assertEqual(code, expected, stderr)


class NewestVersionTests(unittest.TestCase):
    """The newest version a feed, as the bucket holds it, lists."""

    def test_reads_a_releases_feed(self):
        feed = release.appcast_xml("0.1.1", PUBLISHED, 1, SIGNATURE).encode()

        self.assertEqual(release_site.newest_version(feed), (0, 1, 1))

    def test_reads_a_signed_feed(self):
        # Sparkle's comments before and after the root are still XML.
        feed = SPARKLE_SIGNED_FEED.encode()

        self.assertEqual(release_site.newest_version(feed), (0, 4, 0))

    def test_the_newest_of_several_by_number(self):
        feed = feed_listing("0.1.9", "0.1.10", "0.1.2").encode()

        self.assertEqual(release_site.newest_version(feed), (0, 1, 10))

    def test_refuses_a_feed_it_cant_read(self):
        # A release can't tell what it would replace; someone has to look.
        feeds = {
            "not XML": "<rss><channel>",
            "no version": feed_listing(),
            "an empty version": feed_listing(""),
            "not X.Y.Z": feed_listing("0.1"),
            "a suffix": feed_listing("0.1.1-dev"),
        }
        for case, text in feeds.items():
            with self.subTest(case=case):
                with self.assertRaises(release_site.BuildError) as raised:
                    release_site.newest_version(text.encode())

                self.assertIn("the bucket's appcast.xml", str(raised.exception))


if __name__ == "__main__":
    unittest.main()
