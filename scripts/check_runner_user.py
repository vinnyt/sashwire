#!/usr/bin/env python3
"""Checks the Mac account the release runner runs as (docs/RUNNER.md),
in the session the runner runs in. The owner runs it through
scripts/runner_session.py, which starts it as that account from a
LaunchDaemon, as it starts the runner, once the account exists and
again after changing the Mac:

    sudo /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py check "$HOME"

It needs no secret. It prints PASS, WARN or FAIL for each check, and
NOTE for what to do if it is stopped:

- account: it runs as sashwire-runner, outside the admin, wheel and
  operator groups, with its own HOME, as the jobs' Runner user step
  requires;
- isolation: it can list its own home, which no one else can open, and
  can neither list nor enter any person's home (each user from UID 501
  up, or with a home in /Users), the owner's among them;
- session: launchd's own session or its own, not another user's login
  session, and from it neither the pasteboard nor an app opens;
- tools: Xcode 27.2 through DEVELOPER_DIR, /opt/homebrew/bin and
  /usr/bin/python3;
- certificates: the System keychain holds Apple's Developer ID G2
  intermediate, which the release identity chains to;
- signing: codesign signs and verifies a copy of /usr/bin/true with a
  throwaway self-signed identity, in a temporary keychain set up as the
  release's Keychain step sets up its own. That puts the keychain first
  in this account's search list for a moment; then the list is put back
  as it was and the keychain deleted, with interruptions held off until
  that is done. Signing here is where headless keychain problems show.

Then a verdict: it exits 0 only if no check failed. Python 3.9 and the
standard library only, in this one file.
"""

import argparse
import base64
import contextlib
import enum
import hashlib
import os
import pwd
import secrets
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import typing
from pathlib import Path

# The runner's own user and home; release.yml's Runner user step
# requires them.
RUNNER_USER = "sashwire-runner"
RUNNER_HOME = f"/Users/{RUNNER_USER}"
# What the release jobs build with, chosen without sudo (release.yml).
XCODE = "Xcode 27.2"
DEVELOPER_DIR = "/Applications/Xcode.app/Contents/Developer"
# The runner's .path (docs/RUNNER.md): what jobs, and these tools, find.
RUNNER_PATH = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
HOMEBREW_BIN = Path("/opt/homebrew/bin")
PYTHON = "/usr/bin/python3"
OLDEST_PYTHON = (3, 9)
# LibreSSL: `security import` reads the PKCS#12 it writes.
OPENSSL = "/usr/bin/openssl"
# Tools whose answers decide a check, by absolute path.
DSMEMBERUTIL = "/usr/bin/dsmemberutil"
LAUNCHCTL = "/bin/launchctl"
PBPASTE = "/usr/bin/pbpaste"
OPEN = "/usr/bin/open"
# Groups that may administer the Mac or read raw disks.
PRIVILEGED_GROUPS = ("admin", "wheel", "operator")
# dsmemberutil's answers for a user outside the group and in it.
NOT_A_MEMBER = "user is not a member of the group"
MEMBER = "user is a member of the group"
# A person's account: from this UID up, or with a home in /Users.
FIRST_PERSON_UID = 501
USERS_FOLDER = "/Users/"
# Mode bits for anyone but the owner.
OTHERS_BITS = 0o077
# The app the session check tries to open: one every Mac has.
PROBE_APP = "Calculator"
# As release.yml's Keychain step: only codesign and Apple's tools may use
# the key, so nothing prompts.
PARTITION_LIST = "apple-tool:,apple:,codesign:"
CODESIGN = "/usr/bin/codesign"
# Apple's Developer ID Certification Authority G2, which the release's
# Developer ID Application certificate is issued by. macOS ships only the
# first one. SHA-256 of https://www.apple.com/certificateauthority/
# DeveloperIDG2CA.cer, the same certificate a released app's signature
# carries.
DEVELOPER_ID_CA = "Developer ID Certification Authority"
DEVELOPER_ID_G2_SHA256 = "F16CD3C54C7F83CEA4BF1A3E6A0819C8AAA8E4A1528FD144715F350643D2DF3A"
SYSTEM_KEYCHAIN = "/Library/Keychains/System.keychain"
SYSTEM_ROOTS = "/System/Library/Keychains/SystemRootCertificates.keychain"
# The throwaway identity: self-signed, for code signing only, one day.
IDENTITY_NAME = "Sashwire runner check"
IDENTITY_CONFIG = """[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = {name}
[ext]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
"""
KEYCHAIN_NAME = "check.keychain-db"
PROBE_NAME = "probe"
PROBE_SOURCE = "/usr/bin/true"
# Seconds. codesign may wait on a keychain prompt no one can answer.
TOOL_TIMEOUT = 60
SIGN_TIMEOUT = 120
# How much of a failed tool's output to show.
ERROR_LINES = 3
EXIT_OK, EXIT_FAILED, EXIT_INTERRUPTED = 0, 1, 130
# Errors a headless signing gives, most specific first, and what they mean.
KNOWN_ERRORS = (
    (
        "unable to build chain to self-signed root",
        "an intermediate certificate is missing, so codesign can't build the identity's chain",
    ),
    (
        "errSecInternalComponent",
        "codesign couldn't use the key, the headless keychain problem: the keychain is "
        "locked to it, the key's partition list isn't set, or its chain can't be built",
    ),
    (
        "User interaction is not allowed",
        "the keychain wanted a prompt no one can answer here: it is locked, or the key's "
        "access list doesn't let codesign in",
    ),
    (
        "no identity found",
        "codesign found no identity: the temporary keychain isn't in the search list",
    ),
    (
        "timed out",
        "a tool waited too long, perhaps on a keychain prompt no one can answer here",
    ),
)


class Status(enum.Enum):
    PASS = "PASS"
    WARN = "WARN"
    FAIL = "FAIL"
    # What to do if it is stopped: counts as neither.
    NOTE = "NOTE"


class Result(typing.NamedTuple):
    """One check's outcome: its status, its area (account, isolation,
    session, tools, certificates or signing) and what it found."""

    status: Status
    area: str
    text: str


class User(typing.NamedTuple):
    """A local account: its name, UID and home folder."""

    name: str
    uid: int
    home: str


class Access(enum.Enum):
    """What this account can do with a folder."""

    OPEN = "open"
    CLOSED = "closed"
    MISSING = "missing"


def access(path):
    """Whether this account can list or enter the folder at `path`.
    Listing a folder only needs read permission, so it asks for that,
    for search permission, and then tries."""
    if not os.path.lexists(path):
        return Access.MISSING
    if os.access(path, os.R_OK) or os.access(path, os.X_OK):
        return Access.OPEN
    try:
        os.listdir(path)
    except OSError:
        return Access.CLOSED
    return Access.OPEN


def account_results(user, home, account_home, memberships):
    """The account: its name, whether it is in a privileged group (from
    `memberships`, dsmemberutil's answer by group) and whether HOME is
    its own."""
    area = "account"
    results = []
    if user == RUNNER_USER:
        results.append(Result(Status.PASS, area, f"runs as {RUNNER_USER}"))
    else:
        text = f"runs as {user}, not {RUNNER_USER}, which the release jobs' Runner user step requires"
        results.append(Result(Status.FAIL, area, text))

    found = []
    for group in PRIVILEGED_GROUPS:
        answer = memberships.get(group, "").strip()
        if answer == NOT_A_MEMBER:
            continue
        if answer == MEMBER:
            name = "an administrator" if group == "admin" else f"in the {group} group"
            found.append(f"{name} ({answer})")
        else:
            shown = answer or "no answer"
            found.append(f"dsmemberutil can't tell ({shown}) whether it is in the {group} group")
    if found:
        results.append(Result(Status.FAIL, area, f"{'; '.join(found)}; it must be a standard user"))
    else:
        groups = ", ".join(PRIVILEGED_GROUPS)
        results.append(Result(Status.PASS, area, f"a standard user, in none of the groups {groups}"))

    expected = f"/Users/{user}"
    if home == account_home == expected:
        results.append(Result(Status.PASS, area, f"HOME is its own, {expected}"))
    else:
        text = (
            f"HOME is {home or 'unset'}, not this account's {expected}: run this through "
            f"/opt/sashwire-runner-scripts/runner_session.py, as RUNNER.md does"
        )
        results.append(Result(Status.FAIL, area, text))
    return results


def local_users():
    """Every account the directory lists, as Users."""
    return [User(entry.pw_name, entry.pw_uid, entry.pw_dir) for entry in pwd.getpwall()]


def is_person(user):
    """Whether `user` is a person's account: from UID 501 up, or with a
    home in /Users. Other folders in /Users, such as Shared, are no one's
    home."""
    return user.uid >= FIRST_PERSON_UID or user.home.startswith(USERS_FOLDER)


def isolation_results(users, own_name, own_home, owner_home, check=access):
    """Whether this account can list its own home, which no one else may
    open, and whether it can open any other person's home (it must
    not). `users` is every local account, as local_users() lists them;
    its own entry and the owner's home in it are the list's controls.
    `check` tells a folder's Access."""
    area = "isolation"
    owner_home = Path(owner_home)
    if os.path.realpath(owner_home) == os.path.realpath(own_home):
        text = f"{owner_home} is this account's own home, not the owner's home"
        return [Result(Status.FAIL, area, text)]

    results = []
    try:
        mode = os.stat(own_home).st_mode & 0o777
        os.listdir(own_home)
        listed = True
    except OSError:
        mode, listed = 0, False
    if not listed:
        text = f"can't list its own home, {own_home}, so the checks below would prove nothing"
        results.append(Result(Status.FAIL, area, text))
    elif mode & OTHERS_BITS:
        text = f"others may open its home, {own_home} (mode {mode:o}): chmod 700 {own_home} (RUNNER.md)"
        results.append(Result(Status.FAIL, area, text))
    else:
        text = f"can list its own home, {own_home}, which no one else can open"
        results.append(Result(Status.PASS, area, text))

    homes = {os.path.realpath(user.home) for user in users if is_person(user)}
    own_listed = any(user.name == own_name and _same(user.home, own_home) for user in users)
    if not own_listed or os.path.realpath(owner_home) not in homes:
        text = f"the list of users doesn't show {own_name} with its home and someone with {owner_home}"
        results.append(Result(Status.FAIL, area, text))

    seen = set()
    for user in users:
        if user.name == own_name or not is_person(user) or user.home in seen:
            continue
        seen.add(user.home)
        found = check(user.home)
        if found is Access.OPEN:
            text = (
                f"can open {user.home}, {user.name}'s home: chmod 700 it, or ask its owner to "
                f"(RUNNER.md)"
            )
            results.append(Result(Status.FAIL, area, text))
        elif found is Access.CLOSED:
            results.append(Result(Status.PASS, area, f"can't open {user.home}"))
        else:
            results.append(Result(Status.PASS, area, f"no folder at {user.home} yet"))
    return results


def session_results(run, uid):
    """Whether it runs in launchd's own session (0) or its own, not
    another user's login session, as sudo -u from a Terminal does. Only
    then: whether it reads a pasteboard or opens an app, which a session
    of its own can't. It never shows what it read."""
    area = "session"
    answer = run([LAUNCHCTL, "manageruid"])
    manager = answer.stdout.strip() if answer.returncode == 0 else ""
    if manager not in ("0", str(uid)):
        text = (
            f"runs in another user's login session (launchctl manageruid: {manager or 'no answer'}): "
            "run it through /opt/sashwire-runner-scripts/runner_session.py, as RUNNER.md does"
        )
        return [Result(Status.FAIL, area, text)]
    results = [Result(Status.PASS, area, f"runs in a session of its own (launchctl manageruid: {manager})")]

    pasted = run([PBPASTE])
    if pasted.returncode == 0 and pasted.stdout:
        text = (
            f"pbpaste read a pasteboard ({len(pasted.stdout)} characters, not shown): this session "
            "reaches a login session's"
        )
        results.append(Result(Status.FAIL, area, text))
    else:
        text = "pbpaste reads no pasteboard (copy some text before running this, so there is one to find)"
        results.append(Result(Status.PASS, area, text))

    opened = run([OPEN, "-g", "-j", "-a", PROBE_APP])
    if opened.returncode == 0:
        text = f"open started {PROBE_APP}: this session reaches a login session; quit {PROBE_APP}"
        results.append(Result(Status.FAIL, area, text))
    else:
        results.append(Result(Status.PASS, area, f"open can't start an app from here: {_tail(opened)}"))
    return results


def tool_results(run, homebrew=HOMEBREW_BIN):
    """Xcode through DEVELOPER_DIR, Homebrew's tools and macOS's Python."""
    area = "tools"
    results = []
    found = run(["xcrun", "--find", "swift"])
    swift = found.stdout.strip()
    if found.returncode == 0 and swift.startswith(DEVELOPER_DIR + "/"):
        results.append(Result(Status.PASS, area, f"xcrun finds swift in {DEVELOPER_DIR}"))
    else:
        text = f"xcrun can't find swift through DEVELOPER_DIR: {_tail(found)}"
        results.append(Result(Status.FAIL, area, text))

    version = run(["xcodebuild", "-version"])
    lines = version.stdout.splitlines()
    line = lines[0] if lines else ""
    if version.returncode == 0 and line == XCODE:
        results.append(Result(Status.PASS, area, f"xcodebuild says {XCODE}"))
    else:
        text = f"xcodebuild says '{line or _tail(version)}', not {XCODE}"
        results.append(Result(Status.FAIL, area, text))

    results.append(homebrew_result(homebrew))
    results.append(python_result(run))
    return results


def homebrew_result(folder):
    """Whether this account can run every tool in `folder` (hidden files,
    such as Homebrew's .keepme, and links that lead nowhere aside)."""
    area = "tools"
    try:
        names = sorted(name for name in os.listdir(folder) if not name.startswith("."))
    except OSError as error:
        return Result(Status.FAIL, area, f"can't list {folder} ({error.strerror})")

    present = [Path(folder) / name for name in names if (Path(folder) / name).exists()]
    blocked = [tool.name for tool in present if not os.access(tool, os.X_OK)]
    if blocked:
        shown = ", ".join(blocked[:10]) + (f" and {len(blocked) - 10} more" if len(blocked) > 10 else "")
        return Result(Status.FAIL, area, f"can't run these in {folder}: {shown}")
    return Result(Status.PASS, area, f"can run all {len(present)} tools in {folder}")


def python_result(run):
    """Whether macOS's Python runs, and is 3.9 or newer."""
    area = "tools"
    answer = run([PYTHON, "-I", "-c", "import sys; print('%d.%d' % sys.version_info[:2])"])
    shown = answer.stdout.strip()
    if answer.returncode != 0:
        return Result(Status.FAIL, area, f"{PYTHON} didn't run: {_tail(answer)}")
    try:
        version = tuple(int(part) for part in shown.split("."))
    except ValueError:
        version = ()
    if len(version) == 2 and version >= OLDEST_PYTHON:
        return Result(Status.PASS, area, f"{PYTHON} runs Python {shown}")
    return Result(Status.FAIL, area, f"{PYTHON} is Python {shown or '?'}, older than 3.9")


def intermediate_result(run):
    """Whether the System keychain, which every account searches, holds
    Apple's Developer ID G2 intermediate. Its own area: codesign may sign
    the throwaway identity, which needs none, all the same."""
    command = ["security", "find-certificate", "-a", "-Z", "-c", DEVELOPER_ID_CA]
    listed = run(command + [SYSTEM_KEYCHAIN, SYSTEM_ROOTS])
    prefix = "SHA-256 hash:"
    hashes = {
        line[len(prefix) :].strip().upper()
        for line in listed.stdout.splitlines()
        if line.startswith(prefix)
    }
    if DEVELOPER_ID_G2_SHA256 in hashes:
        text = (
            "the System keychain holds Apple's Developer ID G2 intermediate, which the release "
            "identity chains to"
        )
        return Result(Status.PASS, "certificates", text)
    text = (
        "the System keychain lacks Apple's Developer ID G2 intermediate, which the release "
        "identity chains to: unless the release's .p12 carries it, codesign can't build that "
        "chain (errSecInternalComponent); install it (RUNNER.md)"
    )
    return Result(Status.FAIL, "certificates", text)


def parse_search_list(output):
    """The paths `security list-keychains` (or default-keychain) prints,
    each quoted on its own line."""
    paths = []
    for line in output.splitlines():
        line = line.strip()
        if len(line) >= 2 and line[0] == line[-1] == '"':
            paths.append(line[1:-1])
    return paths


def certificate_sha1(pem):
    """The SHA-1 of the first certificate in `pem`, as codesign takes an
    identity: upper-case hex."""
    body = []
    for line in pem.splitlines():
        if line.startswith("-----END"):
            break
        if line and not line.startswith("-----"):
            body.append(line)
    return hashlib.sha1(base64.b64decode("".join(body))).hexdigest().upper()


def diagnose(text):
    """What a known signing error in `text` means, or ""."""
    for marker, meaning in KNOWN_ERRORS:
        if marker in text:
            return meaning
    return ""


def redact(text, hidden):
    """`text` with each of `hidden` replaced by ***."""
    for value in hidden:
        if value:
            text = text.replace(value, "***")
    return text


def _tail(answer, hidden=()):
    """The last few lines a failed tool printed, or its exit status."""
    lines = [line.strip() for line in (answer.stderr or answer.stdout or "").splitlines() if line.strip()]
    if not lines:
        return f"exit status {answer.returncode}"
    return redact(" / ".join(lines[-ERROR_LINES:]), hidden)


def _same(first, second):
    return os.path.realpath(first) == os.path.realpath(second)


def _new_password():
    return secrets.token_hex(16)


def signing_results(run, folder, report, new_password=_new_password):
    """Signs a copy of /usr/bin/true with a throwaway identity in a
    temporary keychain in `folder`, set up as release.yml's Keychain step
    does: created with a random password, never locking, the identity
    imported for codesign only, the partition list set, first in the
    search list (keeping the others), unlocked. Then verifies the
    signature. Whatever happens, even an interruption, it then puts the
    search list back as it was and deletes the keychain. Passes each
    Result to `report` as it comes, and returns them all."""
    results = []
    password, p12_password = new_password(), new_password()
    hidden = (password, p12_password)

    def note(status, text):
        result = Result(status, "signing", redact(text, hidden))
        results.append(result)
        report(result)

    def step(description, command, timeout=TOOL_TIMEOUT):
        answer = run(command, timeout)
        if answer.returncode == 0:
            return True
        cause = diagnose(answer.stdout + answer.stderr)
        text = f"{description} failed: {_tail(answer, hidden)}"
        note(Status.FAIL, text + (f" ({cause})" if cause else ""))
        return False

    config, key, certificate, p12 = (
        folder / name for name in ("identity.cnf", "identity.key", "identity.pem", "identity.p12")
    )
    config.write_text(IDENTITY_CONFIG.format(name=IDENTITY_NAME), encoding="utf-8")
    request = [OPENSSL, "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256", "-days", "1"]
    request += ["-config", str(config), "-keyout", str(key), "-out", str(certificate)]
    pack = [OPENSSL, "pkcs12", "-export", "-inkey", str(key), "-in", str(certificate)]
    pack += ["-out", str(p12), "-passout", f"pass:{p12_password}"]
    if not (step("making a throwaway identity", request) and step("packing it as a .p12", pack)):
        return results
    sha1 = certificate_sha1(certificate.read_text(encoding="ascii"))

    listed = run(["security", "list-keychains", "-d", "user"])
    if listed.returncode != 0:
        note(Status.FAIL, f"reading the keychain search list failed: {_tail(listed, hidden)}")
        return results
    before = parse_search_list(listed.stdout)
    default_before = parse_search_list(run(["security", "default-keychain", "-d", "user"]).stdout)
    keychain = str(folder / KEYCHAIN_NAME)
    restore = " ".join(shlex.quote(path) for path in before)
    text = (
        f"if this is stopped before it ends, put the search list back with: security list-keychains "
        f"-d user -s {restore}; then: security delete-keychain {shlex.quote(keychain)}"
    )
    note(Status.NOTE, text)
    try:
        _sign(run, step, note, keychain, password, p12_password, str(p12), sha1, before, folder)
    finally:
        with signals_held():
            _clean_up(run, note, keychain, before, default_before)
    return results


# What the cleanup holds off until it is done: Ctrl-C, launchctl bootout
# and a closed window.
HELD_SIGNALS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)


@contextlib.contextmanager
def signals_held():
    """Blocks HELD_SIGNALS, for this process and the tools it starts,
    until the block ends; one that came meanwhile arrives then."""
    old = signal.pthread_sigmask(signal.SIG_BLOCK, HELD_SIGNALS)
    try:
        yield
    finally:
        signal.pthread_sigmask(signal.SIG_SETMASK, old)


def _sign(run, step, note, keychain, password, p12_password, p12, sha1, before, folder):
    """The keychain, as release.yml's Keychain step sets it up, then the
    signature and its check; stops at the first failure."""
    ready = (
        step("creating the temporary keychain", ["security", "create-keychain", "-p", password, keychain])
        and step("setting it never to lock", ["security", "set-keychain-settings", keychain])
        and step(
            "importing the identity for codesign",
            ["security", "import", p12, "-k", keychain, "-f", "pkcs12", "-P", p12_password, "-T", CODESIGN],
        )
        and step(
            "setting the key's partition list",
            ["security", "set-key-partition-list", "-S", PARTITION_LIST, "-s", "-k", password, keychain],
        )
        and step(
            "putting the keychain first in the search list",
            ["security", "list-keychains", "-d", "user", "-s", keychain, *before],
        )
        and step("unlocking the keychain", ["security", "unlock-keychain", "-p", password, keychain])
    )
    if not ready:
        return

    listed = parse_search_list(run(["security", "list-keychains", "-d", "user"]).stdout)
    if not listed or not _same(listed[0], keychain):
        text = (
            "the keychain search list didn't take the temporary keychain, so codesign can't find "
            "its identity: this account's preferences may not be writable here"
        )
        note(Status.FAIL, text)
        return
    found = run(["security", "find-identity", "-p", "codesigning", keychain])
    if found.returncode != 0 or sha1 not in found.stdout.upper():
        note(Status.FAIL, f"the temporary keychain doesn't list the identity: {_tail(found)}")
        return
    text = "a temporary keychain, set up as the release's Keychain step does, holds a throwaway identity"
    note(Status.PASS, text)

    probe = folder / PROBE_NAME
    shutil.copyfile(PROBE_SOURCE, probe)
    probe.chmod(0o755)
    signing = ["codesign", "--force", "--options", "runtime", "--timestamp=none"]
    signing += ["--keychain", keychain, "--sign", sha1, str(probe)]
    if not step("codesign signing a test binary", signing, SIGN_TIMEOUT):
        return
    note(Status.PASS, "codesign signed a test binary with it, with no prompt")
    if step("codesign --verify", ["codesign", "--verify", "--strict", "--verbose=2", str(probe)]):
        note(Status.PASS, "codesign --verify accepts the signature")


def _clean_up(run, note, keychain, before, default_before):
    """Puts the search list back as `before` and deletes `keychain`; then
    reports whether the search list and the default keychain are as they
    were, and how to put them back if not."""
    current = parse_search_list(run(["security", "list-keychains", "-d", "user"]).stdout)
    if any(_same(path, keychain) for path in current):
        run(["security", "list-keychains", "-d", "user", "-s", *before])
    if os.path.exists(keychain):
        deleted = run(["security", "delete-keychain", keychain])
        if deleted.returncode != 0:
            text = (
                f"deleting the temporary keychain failed: {_tail(deleted)}; delete it with: "
                f"security delete-keychain {shlex.quote(keychain)}"
            )
            note(Status.FAIL, text)

    after = parse_search_list(run(["security", "list-keychains", "-d", "user"]).stdout)
    if after == before:
        note(Status.PASS, "the keychain search list is as it was; the temporary keychain is gone")
    else:
        restore = " ".join(shlex.quote(path) for path in before)
        text = (
            f"the keychain search list is {after}, not {before} as it was; put it back with: "
            f"security list-keychains -d user -s {restore}"
        )
        note(Status.FAIL, text)

    default_after = parse_search_list(run(["security", "default-keychain", "-d", "user"]).stdout)
    if default_after == default_before:
        return
    if not default_before:
        text = f"this account had no default keychain; now it names {default_after}, which may be gone"
        note(Status.WARN, text)
        return
    run(["security", "default-keychain", "-d", "user", "-s", default_before[0]])
    again = parse_search_list(run(["security", "default-keychain", "-d", "user"]).stdout)
    if again == default_before:
        text = f"making a keychain changed this account's default keychain; it is {default_before[0]} again"
        note(Status.WARN, text)
    else:
        text = (
            "this account's default keychain changed; set it back with: "
            f"security default-keychain -d user -s {shlex.quote(default_before[0])}"
        )
        note(Status.FAIL, text)


def verdict(results):
    """The closing line and the exit status: a failure in any area fails."""
    failed = []
    for result in results:
        if result.status is Status.FAIL and result.area not in failed:
            failed.append(result.area)
    if failed:
        text = f"Verdict: FAIL ({', '.join(failed)}). Fix what failed (docs/RUNNER.md) and run this again."
        if "signing" in failed:
            text += " codesign can't sign as this account here, so a release would fail the same way."
        return text, EXIT_FAILED
    warnings = sum(result.status is Status.WARN for result in results)
    text = (
        "Verdict: PASS. Every check above passed. Signing used a throwaway identity, not the "
        "release's Developer ID one, which the release's own Keychain step sets up."
    )
    if warnings:
        text += f" Read the {warnings} warning(s) above."
    return text, EXIT_OK


def tool_env(environ):
    """The environment every tool gets: the runner's PATH and Xcode, and
    from `environ` only HOME and TMPDIR."""
    env = {"PATH": RUNNER_PATH, "LANG": "en_US.UTF-8", "DEVELOPER_DIR": DEVELOPER_DIR}
    for name in ("HOME", "TMPDIR"):
        if environ.get(name):
            env[name] = environ[name]
    return env


def run_tool(command, timeout=TOOL_TIMEOUT, env=None):
    """Runs `command` with no input and returns what it printed; a missing
    tool or a timeout is a failed CompletedProcess, not an exception."""
    command = [str(word) for word in command]
    try:
        return subprocess.run(
            command,
            env=env,
            stdin=subprocess.DEVNULL,
            capture_output=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout,
        )
    except FileNotFoundError:
        return subprocess.CompletedProcess(command, 127, "", f"{command[0]}: not found")
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(command, 124, "", f"timed out after {timeout} seconds")


def _line(result):
    return f"{result.status.value:<4}  {result.area}: {result.text}"


def main(argv=None, run=None, out=None, account=None, environ=None, users=None):
    """Checks this account against the owner's home, prints each result
    and the verdict, and returns the exit status. `run`, `account` (name,
    home and UID), `environ` and `users` stand in for the real ones in
    tests. Output it can't write, as when its window closed, doesn't stop
    it: the cleanup still runs."""
    out = sys.stdout if out is None else out
    environ = os.environ if environ is None else environ
    parser = argparse.ArgumentParser(
        prog="check_runner_user.py",
        description="Checks the Mac account the release runner runs as (docs/RUNNER.md).",
    )
    parser.add_argument("owner_home", help="the owner's home folder, such as /Users/owner")
    args = parser.parse_args(argv)
    owner_home = Path(args.owner_home)
    if not owner_home.is_absolute() or not owner_home.is_dir():
        parser.error(f"{args.owner_home} isn't the absolute path of a folder")

    if account is None:
        entry = pwd.getpwuid(os.getuid())
        account = (entry.pw_name, entry.pw_dir, entry.pw_uid)
    user, account_home, uid = account
    users = local_users() if users is None else users
    if run is None:
        env = tool_env(environ)

        def run(command, timeout=TOOL_TIMEOUT):
            return run_tool(command, timeout, env)

    results = []

    def show(text):
        try:
            print(text, file=out, flush=True)
        except OSError:
            pass

    def report(result):
        results.append(result)
        show(_line(result))

    show("Checking this account for the release runner (docs/RUNNER.md)")
    memberships = {
        group: run([DSMEMBERUTIL, "checkmembership", "-U", user, "-G", group]).stdout
        for group in PRIVILEGED_GROUPS
    }
    for result in account_results(user, environ.get("HOME", ""), account_home, memberships):
        report(result)
    for result in isolation_results(users, user, account_home, owner_home):
        report(result)
    for result in session_results(run, uid):
        report(result)
    for result in tool_results(run):
        report(result)
    report(intermediate_result(run))
    with tempfile.TemporaryDirectory(prefix="sashwire-runner-check.") as temp:
        signing_results(run, Path(temp).resolve(), report)

    text, code = verdict(results)
    show(text)
    return code


def _interrupted(signum, frame):
    raise KeyboardInterrupt


if __name__ == "__main__":
    # A closed window or a TERM still puts the search list back.
    signal.signal(signal.SIGTERM, _interrupted)
    signal.signal(signal.SIGHUP, _interrupted)
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        print("check_runner_user: interrupted; see above for what was put back", file=sys.stderr)
        sys.exit(EXIT_INTERRUPTED)
