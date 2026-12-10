"""The release's side of the update site: the bucket the site serves
/updates/ from, and the URL installed copies read the feed at. Checks the
bucket before a release, reads the key installed copies hold from its
newest zip, puts the zip and the feed, then waits until the site serves
the feed; and tries the token on a scratch name (smoke_test). release.py
uses it; see there and docs/RELEASING.md.

The bucket is an R2 bucket, reached through its S3 API with the system's
curl, which signs each request (AWS Signature Version 4) with the R2
token in a curl config file (`user = "ID:SECRET"`, mode 0600). Only curl
reads that file: the token is never on a command line, in an environment
or in this process, and curl never prints it.
"""

import base64
import contextlib
import dataclasses
import hashlib
import os
import plistlib
import re
import stat
import subprocess
import sys
import tempfile
import time
import typing
import xml.etree.ElementTree as ElementTree
import zipfile
import zlib
from collections.abc import Callable
from http import HTTPStatus
from pathlib import Path, PurePosixPath
from xml.parsers.expat import ExpatError

from build_steps import BuildError, StepFailed, step

FEED_NAME = "appcast.xml"
SPARKLE_NAMESPACE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
# A released version, as the feed's sparkle:version and the tag hold it.
RELEASED_VERSION = re.compile(r"([0-9]+)\.([0-9]+)\.([0-9]+)")
# A zip's app: its folder's suffix, and its Info.plist inside that folder.
APP_SUFFIX = ".app"
INFO_PLIST = ("Contents", "Info.plist")
# Bytes. A release's Info.plist is a few kB; a bigger one is refused unread.
INFO_PLIST_LIMIT = 1 << 20

# The bucket's S3 API, at the host of the Cloudflare account it is in
# (bucket_url). The account's ID isn't secret, but no file in the
# repository holds it: release.py takes it as --r2-account. Objects are
# flat: the feed and the zips.
CURL = "/usr/bin/curl"
BUCKET_NAME = "sashwire-updates"
R2_ACCOUNT = re.compile(r"[0-9a-f]{32}")
# How curl signs for R2: provider aws:amz, region auto, service s3.
SIGV4 = "aws:amz:auto:s3"
# What curl prints once a request is done, |-separated: the HTTP status,
# the Content-Length (a HEAD's is the object's size) and the ETag, each
# empty when absent.
WRITE_OUT = "%{http_code}|%header{content-length}|%header{etag}"
ANSWER = re.compile(r"([0-9]{3})\|([0-9]*)\|(.*)")
# S3's error code, such as AccessDenied, in an error's XML body. Only the
# code is shown: the rest of a body may echo the token's ID.
ERROR_CODE = re.compile(rb"<Code>([A-Za-z]+)</Code>")
# Seconds per request. A read that fails on the way (a timeout, a 5xx) is
# tried this many times more, but only while READ_RETRY_WINDOW seconds
# have passed since it began, so a read ends within the window plus one
# try, before build_app's TOOL_TIMEOUT. A PUT or DELETE is never retried.
BUCKET_TIMEOUT = 120
READ_RETRIES = 2
READ_RETRY_WINDOW = 60
# Bytes. A release's zip is a few MB; a bigger download is refused.
DOWNLOAD_LIMIT = 256 << 20
ZIP_TYPE = "application/zip"
FEED_TYPE = "application/xml"
# Puts only to a name nobody has taken. R2 checks it atomically with the
# write and answers 412 otherwise (developers.cloudflare.com/r2/api/s3/
# conditional-operations/), so a published zip is never replaced.
ONLY_NEW = "If-None-Match: *"
# Downloads go to private folders (mkdtemp: 0700) in TMPDIR, named so,
# and are removed once read.
DOWNLOADS = "sashwire-bucket-"
RESPONSE = "response"
# The scratch object --smoke-test puts and deletes. The site's Worker
# serves only the feed and Sashwire-X.Y.Z.zip names, never this one.
SMOKE_TEST = "smoke-test"
SMOKE_TEST_CONTENT = b"Sashwire release smoke test\n"
SMOKE_TEST_TYPE = "application/octet-stream"
# An ETag no object has: If-Match with it must be refused.
STALE_ETAG = '"' + "0" * 32 + '"'
# A weak ETag's prefix (RFC 9110): If-Match never matches one.
WEAK_ETAG = "W/"
# The permission bits of a file that only its owner may use.
SHARED_BITS = stat.S_IRWXG | stat.S_IRWXO

# Seconds. The site serves the bucket's new objects at once; the release
# waits this long for the feed's URL to serve the new feed, fetching it
# this often, each fetch taking at most FETCH_TIMEOUT.
LIVE_TIMEOUT = 600
LIVE_INTERVAL = 15
FETCH_TIMEOUT = 30
# Beside the zip: what the feed's URL served last.
LIVE_COPY = "live-appcast.xml"


@dataclasses.dataclass(frozen=True)
class Clock:
    """What the wait for the live feed reads the time with and sleeps
    with; tests pass their own."""

    now: Callable[[], float] = time.monotonic
    sleep: Callable[[float], None] = time.sleep


class Answer(typing.NamedTuple):
    """The bucket's answer to a request: its status, and its
    Content-Length and ETag, or None for either when it gave none."""

    status: int
    length: typing.Optional[int]
    etag: typing.Optional[str]


class Listing(typing.NamedTuple):
    """The bucket's feed at a check: the newest version it lists, as
    (X, Y, Z), and its ETag; both None when there is no feed."""

    newest: typing.Optional[tuple]
    etag: typing.Optional[str]


@dataclasses.dataclass(frozen=True)
class Bucket:
    """The update bucket, in the Cloudflare account `account`. `run` is
    build_app.runner's; `auth` the curl config holding the token;
    downloads go to private folders in `temp`."""

    run: Callable
    auth: Path
    temp: Path
    # Not in the repr: no file in the repository names it.
    account: str = dataclasses.field(repr=False)

    def __post_init__(self):
        # Refused before any request, never shown.
        bucket_url(self.account)

    def check(self, version):
        """Refuses to release `version` unless the token's file is private,
        the feed lists only older versions, and the bucket has no zip of
        `version`. Returns the feed's Listing.

        A released zip is never replaced: one version, one build. Right
        after a release HEAD is still at its tag, so a re-run would pass
        every other check. Nor does the feed ever go back: installs only
        move to a newer version."""
        _check_auth(self.auth)
        listing = Listing(None, None)
        with self._downloads() as folder:
            feed = folder / FEED_NAME
            answer = self._get(FEED_NAME, feed)
            if answer is not None:
                # publish replaces the feed only while it has this ETag.
                _check_etag("GET", FEED_NAME, answer)
                listing = Listing(newest_version(feed.read_bytes()), answer.etag)
        published = listing.newest
        if published is not None and _numbers(version, "the release") <= published:
            raise BuildError(
                f"the bucket's {FEED_NAME} lists {_dotted(published)}; {version} is not newer"
            )

        name = zip_name(version)
        if self._head(name) is not None:
            raise BuildError(f"{name} is in the bucket; a version is released only once")
        return listing

    def published_key(self, listing):
        """The newest version `listing` (check's answer) names, and its
        app's SUPublicEDKey: the key installed copies hold. The newest
        release is the version the feed lists, never an object's date.
        Fails without one: no other key will do."""
        published = listing.newest
        if published is None:
            reason = "no release says which key installed copies hold"
            raise BuildError(f"the bucket has no {FEED_NAME}: {reason}")
        version = _dotted(published)
        name = zip_name(version)
        with self._downloads() as folder:
            archive = folder / name
            if self._get(name, archive) is None:
                reason = "it says which key installed copies hold"
                raise BuildError(f"the bucket has no {name}: {reason}")
            return version, _app_key(archive)

    def publish(self, archive, feed, listing):
        """Puts `archive` under a name nobody has taken, reads it back to
        check the bucket holds those bytes, then puts `feed`, last, so the
        feed never names a zip the bucket lacks, and only over the feed
        `listing` (the recheck's) saw. Older zips stay. Each stage is its
        own step, so a failure says how far it got; docs/RELEASING.md says
        how to finish from each."""
        with contextlib.ExitStack() as stack:
            with step("upload zip"):
                folder = stack.enter_context(self._downloads())
                status = self._put(archive, ZIP_TYPE, folder, ONLY_NEW)
                if status == HTTPStatus.PRECONDITION_FAILED:
                    taken = "is already in the bucket; a version is released only once"
                    raise BuildError(f"{archive.name} {taken}")
                _expect("PUT", archive.name, status, folder / RESPONSE)
            with step("check zip"):
                self._check_upload(archive, folder / archive.name)
            with step("upload feed"):
                unchanged = ONLY_NEW if listing.etag is None else f"If-Match: {listing.etag}"
                status = self._put(feed, FEED_TYPE, folder, unchanged)
                if status == HTTPStatus.PRECONDITION_FAILED:
                    changed = "changed since the recheck, so it wasn't replaced"
                    raise BuildError(f"the bucket's {feed.name} {changed}")
                _expect("PUT", feed.name, status, folder / RESPONSE)

    def smoke_test(self):
        """Tries the token with the release's own requests on SMOKE_TEST, a
        name the site never serves: a put, a second put that ONLY_NEW must
        refuse, a head, a put If-Match its ETag, one If-Match another that
        must be refused, a get, a delete, and a head that finds nothing.
        Each is its own step; a failure after the first put deletes the
        object again. Never names the feed or a zip. Returns lines saying
        what it found."""
        with contextlib.ExitStack() as stack:
            with step("smoke put"):
                _check_auth(self.auth)
                folder = stack.enter_context(self._downloads())
                scratch = folder / SMOKE_TEST
                scratch.write_bytes(SMOKE_TEST_CONTENT)
                status = self._put(scratch, SMOKE_TEST_TYPE, folder, ONLY_NEW)
                if status == HTTPStatus.PRECONDITION_FAILED:
                    left = f"{SMOKE_TEST} is already in the bucket, left by an earlier smoke test"
                    raise BuildError(f"{left}: delete it as docs/RELEASING.md says")
                _expect("PUT", SMOKE_TEST, status, folder / RESPONSE)
            try:
                md5 = self._smoke_reads(scratch, folder)
            except StepFailed:
                # Best effort: the failure already says what went wrong.
                errors = (BuildError, OSError, ValueError, subprocess.SubprocessError)
                with contextlib.suppress(*errors):
                    self._delete(SMOKE_TEST, folder)
                raise
            with step("smoke delete"):
                status = self._delete(SMOKE_TEST, folder)
                _expect("DELETE", SMOKE_TEST, status, folder / RESPONSE, HTTPStatus.NO_CONTENT)
            with step("smoke gone"):
                if self._head(SMOKE_TEST) is not None:
                    raise BuildError(f"{SMOKE_TEST} is still in the bucket after its delete")
        return [
            f"smoke test passed: the token puts, reads and deletes in {BUCKET_NAME}",
            f"{ONLY_NEW} refused a second put of {SMOKE_TEST} (HTTP 412)",
            f"If-Match took {SMOKE_TEST}'s ETag and refused another (HTTP 412)",
            f"the ETag of an object put in one request is its MD5: {'yes' if md5 else 'no'}",
        ]

    def _smoke_reads(self, scratch, folder):
        """The smoke test's steps between its put and its delete. Returns
        whether the ETag is the content's MD5, as S3's is."""
        with step("smoke put again"):
            status = self._put(scratch, SMOKE_TEST_TYPE, folder, ONLY_NEW)
            if status == HTTPStatus.OK:
                raise BuildError(f"the bucket replaced {SMOKE_TEST} despite {ONLY_NEW}")
            if status != HTTPStatus.PRECONDITION_FAILED:
                _expect("PUT", SMOKE_TEST, status, folder / RESPONSE)
        with step("smoke head"):
            answer = self._head(SMOKE_TEST)
            if answer is None:
                raise BuildError(f"the bucket has no {SMOKE_TEST} after its put")
            _check_etag("HEAD", SMOKE_TEST, answer)
            expected = len(SMOKE_TEST_CONTENT)
            if answer.length != expected:
                held = f"the bucket holds {answer.length} bytes as {SMOKE_TEST}"
                raise BuildError(f"{held}, not {expected}")
        with step("smoke put matching"):
            status = self._put(scratch, SMOKE_TEST_TYPE, folder, f"If-Match: {answer.etag}")
            if status == HTTPStatus.PRECONDITION_FAILED:
                refused = f"the bucket refused a put of {SMOKE_TEST} with its own ETag"
                raise BuildError(f"{refused} ({answer.etag})")
            _expect("PUT", SMOKE_TEST, status, folder / RESPONSE)
        with step("smoke put stale"):
            stale = f"If-Match: {STALE_ETAG}"
            status = self._put(scratch, SMOKE_TEST_TYPE, folder, stale)
            if status == HTTPStatus.OK:
                raise BuildError(f"the bucket replaced {SMOKE_TEST} despite {stale}")
            if status != HTTPStatus.PRECONDITION_FAILED:
                _expect("PUT", SMOKE_TEST, status, folder / RESPONSE)
        with step("smoke get"):
            # Over the scratch file: SMOKE_TEST_CONTENT is what was put.
            read = self._get(SMOKE_TEST, scratch)
            if read is None:
                raise BuildError(f"the bucket has no {SMOKE_TEST} after its put")
            _check_etag("GET", SMOKE_TEST, read)
            if scratch.read_bytes() != SMOKE_TEST_CONTENT:
                other = f"the bucket returned other bytes for {SMOKE_TEST} than were put"
                raise BuildError(other)
        return answer.etag == f'"{_md5(SMOKE_TEST_CONTENT).hexdigest()}"'

    def _check_upload(self, archive, held):
        """The bucket holds `archive`, just put, byte for byte: read back
        into `held`, and compared by size, then by SHA-256."""
        if self._get(archive.name, held) is None:
            raise BuildError(f"the bucket has no {archive.name} after its upload")
        size, expected = held.stat().st_size, archive.stat().st_size
        if size != expected:
            raise BuildError(f"the bucket holds {size} bytes as {archive.name}, not {expected}")
        put, read = _sha256(archive), _sha256(held)
        if read != put:
            other = f"the bucket holds other bytes as {archive.name} than were put"
            raise BuildError(f"{other} (SHA-256 {read}, not {put})")

    @contextlib.contextmanager
    def _downloads(self):
        with tempfile.TemporaryDirectory(prefix=DOWNLOADS, dir=self.temp) as folder:
            yield Path(folder)

    def _get(self, name, output):
        """Saves the object `name` at `output`; returns the Answer, or None
        when there is no such object."""
        options = [*_read_retries(), "--max-filesize", str(DOWNLOAD_LIMIT)]
        answer = self._request("GET", name, options, output)
        if answer.status == HTTPStatus.NOT_FOUND:
            return None
        _expect("GET", name, answer.status, output)
        return answer

    def _head(self, name):
        """The Answer to a HEAD of `name`, whose length is the object's size,
        or None when there is no such object."""
        answer = self._request("HEAD", name, [*_read_retries(), "--head"], Path(os.devnull))
        if answer.status == HTTPStatus.NOT_FOUND:
            return None
        _expect("HEAD", name, answer.status)
        if answer.length is None:
            raise BuildError(f"HEAD {name}: the bucket answered without a Content-Length")
        return answer

    def _put(self, path, content_type, folder, *headers):
        """Puts the file `path` as the object of its name; returns the
        status. Content-MD5 makes the bucket refuse bytes other than the
        file's (400 BadDigest). The answer's body goes to `folder`."""
        digest = base64.b64encode(_md5(path.read_bytes()).digest()).decode()
        options = ["--upload-file", str(path), "--header", f"Content-Type: {content_type}"]
        options += ["--header", f"Content-MD5: {digest}"]
        options += [arg for header in headers for arg in ("--header", header)]
        return self._request("PUT", path.name, options, folder / RESPONSE).status

    def _delete(self, name, folder):
        """Deletes the object `name`; returns the status (204, even when
        there was none). The answer's body goes to `folder`."""
        options = ["--request", "DELETE"]
        return self._request("DELETE", name, options, folder / RESPONSE).status

    def _request(self, method, name, options, output):
        """curl's `method` request for the object `name`, its answer's body
        at `output`; returns its Answer.
        --disable first: no ~/.curlrc, which HOME would otherwise find.
        No --fail: a missing object (404) is an answer, not an error."""
        signed = ["--disable", "--config", str(self.auth), "--aws-sigv4", SIGV4]
        limits = ["--silent", "--show-error", "--proto", "=https"]
        limits += ["--max-time", str(BUCKET_TIMEOUT)]
        url = bucket_url(self.account) + name
        answer = ["--output", str(output), "--write-out", WRITE_OUT, url]
        result = self.run([CURL, *signed, *limits, *options, *answer], check=False)
        if result.returncode != 0:
            reason = f"{method} {name}: curl exited with status {result.returncode}"
            raise BuildError(reason, result.stderr)

        printed = ANSWER.fullmatch(result.stdout.strip())
        if printed is None:
            raise BuildError(f"{method} {name}: curl printed no HTTP status")
        status, length, etag = printed.groups()
        return Answer(int(status), int(length) if length else None, etag or None)


def bucket_url(account):
    """The bucket's S3 URL in the Cloudflare account whose ID is `account`.
    Refuses anything but 32 lowercase hex digits, without showing it: it
    becomes the URL's host."""
    if not isinstance(account, str) or R2_ACCOUNT.fullmatch(account) is None:
        raise BuildError("the bucket's account ID isn't 32 lowercase hex digits")
    return f"https://{account}.r2.cloudflarestorage.com/{BUCKET_NAME}/"


def _read_retries():
    return ["--retry", str(READ_RETRIES), "--retry-max-time", str(READ_RETRY_WINDOW)]


def _md5(content):
    # Against damage on the way, as S3's Content-MD5 and ETag use it.
    return hashlib.md5(content, usedforsecurity=False)


def _sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def _check_auth(auth):
    """The curl config `auth` is a file only its owner may use: it holds
    the bucket's token. Only stat'ed: curl reads it, this process never
    does."""
    if not auth.is_file():
        raise BuildError(f"{auth} is not a file")
    mode = stat.S_IMODE(auth.stat().st_mode)
    if mode & SHARED_BITS:
        reason = f"{auth} is open to other users (mode {mode:o})"
        raise BuildError(f"{reason}; it holds the bucket's token: chmod 600 it")


def _check_etag(method, name, answer):
    """The bucket answered `method name` with a strong ETag, the kind
    If-Match compares."""
    if not answer.etag:
        raise BuildError(f"{method} {name}: the bucket answered without an ETag")
    if answer.etag.startswith(WEAK_ETAG):
        weak = f"the bucket answered a weak ETag ({WEAK_ETAG}…), which If-Match can't use"
        raise BuildError(f"{method} {name}: {weak}")


def _expect(method, name, status, body=None, expected=HTTPStatus.OK):
    """Fails unless the bucket answered `method name` with `expected`,
    naming S3's error code from `body` (a file), if it holds one."""
    if status == expected:
        return
    code = None
    if body is not None and body.is_file():
        code = ERROR_CODE.search(body.read_bytes())
    shown = f" ({code.group(1).decode()})" if code else ""
    raise BuildError(f"{method} {name}: the bucket answered HTTP {status}{shown}")


def zip_name(version):
    """The zip a release of `version` publishes."""
    return f"Sashwire-{version}.zip"


def newest_version(feed):
    """The newest sparkle:version in `feed`, the bucket's feed as bytes, as
    (X, Y, Z). A feed it can't read fails: whatever it lists, a release
    mustn't replace it unseen."""
    source = f"the bucket's {FEED_NAME}"
    try:
        root = ElementTree.fromstring(feed)
    except ElementTree.ParseError as error:
        raise BuildError(f"{source} is not valid XML: {error}") from error
    versions = [
        _numbers(element.text, source) for element in root.iter(f"{{{SPARKLE_NAMESPACE}}}version")
    ]
    if not versions:
        raise BuildError(f"{source} lists no sparkle:version")
    # Tuples compare as numbers do: (0, 1, 10) > (0, 1, 9).
    return max(versions)


def _numbers(version, source):
    match = RELEASED_VERSION.fullmatch((version or "").strip())
    if match is None:
        raise BuildError(f"{source} has version {version!r}, not X.Y.Z")
    return tuple(int(number) for number in match.groups())


def _dotted(numbers):
    return ".".join(str(number) for number in numbers)


def _app_key(archive):
    """The SUPublicEDKey of the one app in `archive`."""
    try:
        with zipfile.ZipFile(archive) as handle:
            plists = [entry for entry in handle.infolist() if _is_app_info(entry.filename)]
            if len(plists) != 1:
                raise BuildError(f"{archive.name} holds {len(plists)} apps, not one")
            # zipfile reads no more than the size the zip declares.
            size = plists[0].file_size
            if size > INFO_PLIST_LIMIT:
                limit = INFO_PLIST_LIMIT >> 20
                raise BuildError(
                    f"{archive.name}'s Info.plist is {size} bytes, more than {limit} MiB: "
                    "not one a release made"
                )
            info = plistlib.loads(handle.read(plists[0]))
    except (zipfile.BadZipFile, zlib.error, ValueError, ExpatError) as error:
        raise BuildError(f"{archive.name} can't be read as a released zip: {error}") from error

    key = info.get("SUPublicEDKey") if isinstance(info, dict) else None
    if not isinstance(key, str) or not key:
        raise BuildError(f"{archive.name}'s app has no SUPublicEDKey")
    return key


def _is_app_info(name):
    """Whether `name` is X.app/Contents/Info.plist, at the zip's top."""
    folder, *rest = PurePosixPath(name).parts
    return folder.endswith(APP_SUFFIX) and tuple(rest) == INFO_PLIST


def wait_until_live(run, feed, url, folder, clock):
    """Fetches `url` every LIVE_INTERVAL seconds until it serves `feed`,
    the feed just published, byte for byte, or fails after LIVE_TIMEOUT:
    the release is out, but installed copies don't see it. Logs the wait
    on stderr."""
    published = hashlib.sha256(feed.read_bytes()).hexdigest()
    live = folder / LIVE_COPY
    _log(f"waiting up to {LIVE_TIMEOUT // 60} minutes for {url} to serve the published feed")
    started = clock.now()
    while True:
        served, seen = _fetch(run, url, live)
        waited = clock.now() - started
        if served == published:
            _log(f"live after {waited:.0f} s")
            return
        if waited >= LIVE_TIMEOUT:
            reason = f"after {waited:.0f} s, {url} still doesn't serve the feed just published"
            outcome = "the release is out, but installed copies don't see it"
            raise BuildError(f"{reason} (SHA-256 {published}): {outcome}", seen)
        clock.sleep(LIVE_INTERVAL)


def _fetch(run, url, live):
    """Fetches `url` into `live`. Returns the SHA-256 of what it served, or
    None, and a line saying what happened."""
    live.unlink(missing_ok=True)
    # --disable first: no ~/.curlrc, which HOME would otherwise find.
    options = ["--disable", "--fail", "--silent", "--show-error", "--proto", "=https"]
    options += ["--max-time", str(FETCH_TIMEOUT), "--output", str(live)]
    result = run(["curl", *options, url], check=False)
    if result.returncode != 0 or not live.exists():
        return None, result.stderr.strip() or f"curl exited with status {result.returncode}"
    served = hashlib.sha256(live.read_bytes()).hexdigest()
    return served, f"it serves SHA-256 {served}"


def _log(line):
    print(f"release: {line}", file=sys.stderr, flush=True)
