#!/usr/bin/env python3
"""Runs the release runner, or check_runner_user, as sashwire-runner in a
session of its own (docs/RUNNER.md): a LaunchDaemon that launchd starts,
not a shell opened with sudo, which keeps the caller's login session.

    /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py serve [--jobs N]
    sudo /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py check "$HOME"
    sudo /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py clear

Root runs only the copies of this script and check_runner_user.py
installed in /opt/sashwire-runner-scripts, which only root can change,
and each command refuses to run from anywhere else: whatever runs as the
owner can change the checkout. Root runs the Command Line Tools' Python
(PYTHON) by its full path, with -I and -S (no site processing, so no
.pth file runs): not Xcode's, in /Applications, which every admin can
change. Each command also refuses to go on if that Python runs or
imports from a place someone else could change; it has started by then,
so that check finds a setup for the owner to fix before the next run,
and guards no run under way. The children run that same Python,
resolved, with -I and -S, never /usr/bin/python3, an xcrun shim that
picks the Python to run from the runner user's own cache.

serve, as the owner, asks GitHub (gh) for one just-in-time runner per
job: each takes exactly one job, and its credentials end with it, so a
job that copies them can't take another job, or its secrets. First it
refuses while GitHub has an open run, but the release's own (a push of
a v* tag, from release.yml, by the owner, in this repository), that a
release runner could serve: a fork's pull request can ask for one
(CAS-108). It never prints the configs, and hands them on standard
input to `jobs`, which it runs as root through sudo, then a blank line,
and keeps that input open. While root runs them, serve checks the run
of each job a runner takes, every WATCH_POLL seconds, and closes the
input if it isn't the release's own, or if serve can't tell: root then
stops the job under way within a second (follow) and starts no other.
That job has had those seconds. Once `jobs` ends, serve removes the
runners. What a job leaves in the runner user's account is another
matter: see step 2, and docs/SECURITY-MODEL.md, Known limit 16. For
each job, `jobs`:

1. boots out sashwire-runner's launchd domain and stops there if a
   service is left that comes from a file someone but root could change,
   or from none, whatever its label; stops every process the user runs,
   waits out launchd's restart delay, and stops there if one comes back
   or the user has a crontab or an at job;
2. stops there if a volume is mounted in that user's home or folders,
   or one that user mounted is anywhere, and unmounts nothing; as that
   user, empties its home, but for release.py's work folders, and its
   temporary and cache folders, through no link and onto no other
   volume, closes its home (mode 700), and stops there if anything is
   left; then does step 1 again, for whatever the emptying left;
3. unpacks the pinned actions/runner, checked by SHA-256, into a new
   folder root owns: the runner's user can add files there (the folder
   is sticky) but change none of root's, such as run.sh, bin/, .env and
   .path. It sits in root's folder, mode 700, which an ACL lets only
   that user pass through: the runner's credentials and the checkout
   are no one else's to read;
4. writes the runner's config to a file only that user can read, which
   the daemon reads and deletes as it starts;
5. writes the LaunchDaemon and starts it in launchd's system domain: it
   runs Runner.Listener as that user with SessionCreate, only HOME, USER,
   LOGNAME, LANG and PATH, and TMPDIR from the user's own
   DARWIN_USER_TEMP_DIR; never at load, never again by itself;
6. shows the runner's output, as plain text, until it exits or serve
   closes its input; then, with interruptions held off, boots the
   daemon out, stops what is left and deletes the folder and the plist.

check runs check_runner_user.py in that same daemon, so what it finds
is what a job would. First, it loads a harmless agent into the runner
user's launchd domain, as a job could, and stops unless step 1 removes
it: that the bootout does is what keeps a job's agents from the next.

    sudo /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py work list
    sudo /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py work copy NAME "$HOME"
    sudo /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py work delete NAME...

work reaches release.py's work folders from CI, in the runner user's
home, which the owner can't open: it lists them, copies one's files to
the owner's own work folder (for finishing a release by hand), or
deletes them. Every file is read or written by a child process running
as the runner's user or the owner, never by root in a folder a job
could have changed; a copy takes at most MOST_WORK_FILE bytes a file and
MOST_WORK_TOTAL in all.

clear is what the owner runs when a job can't start because of what a
job left: it boots out each service the user's launchd domain still
holds from a file someone but root could change, or none, by its label
as an argument, never through a shell, saying where each came from;
then does step 1, makes the user's temporary or cache folder a real one
again if a job made it a link (removing only the link), and does step
2. Every path or label it or `jobs` names, it quotes for a shell
(shell_word), on one line. It unmounts nothing, and leaves a crontab or
at job to the owner.

Python 3.9 and the standard library only.
"""

import argparse
import contextlib
import fcntl
import hashlib
import json
import os
import plistlib
import pwd
import re
import select
import shlex
import shutil
import signal
import site
import stat
import subprocess
import sys
import time
import typing
from pathlib import Path

# The runner's own user and home; release.yml's Runner user step
# requires them.
RUNNER_USER = "sashwire-runner"
RUNNER_HOME = f"/Users/{RUNNER_USER}"
# A person's account starts at this UID; the runner's must be one too.
FIRST_PERSON_UID = 501
REPO = "vinnyt/sashwire"
# What release.yml's runs-on asks for; sashwire-release is this runner's
# alone. Not the default labels (an OS and an architecture): this runner
# takes no job that asks for them.
LABELS = ("self-hosted", "sashwire-release")
# A repository's default runner group.
RUNNER_GROUP_ID = 1
# The release's own run (not_release): a push of a v* tag, from this
# workflow, by the repository's owner, in the repository itself.
RELEASE_WORKFLOW = ".github/workflows/release.yml"
OWNER = REPO.split("/", 1)[0]
# GitHub's statuses for a run not yet done, from the first to the last:
# a run that moves on while serve asks is listed again under the next.
OPEN_STATUSES = ("requested", "pending", "waiting", "queued", "in_progress")
# A release tag's name, as GitHub gives it (head_branch, without
# refs/tags/): v*, in characters serve may put in an API path as they are.
RELEASE_TAG = re.compile(r"v[0-9A-Za-z._-]*")
COMMIT_SHA = re.compile(r"[0-9a-f]{40}")
# One page of a GitHub listing; serve refuses a listing with more.
MOST_LISTED = 100
# Seconds between serve's looks at its runners while root runs them,
# from before the first runner's listener starts: serve sees a runner
# take a job within this, then finds and checks its run, a few GETs of
# about a second or less each.
WATCH_POLL = 2
# Seconds serve waits for GitHub to name the job a busy runner took.
FIND_JOB = 10
# Seconds serve gives each gh call before it fails: a stalled GET would
# otherwise hold the watch while root runs the jobs.
GH_TIMEOUT = 30
WORK_FOLDER = "_work"
# actions/runner, pinned: the SHA-256 is the release notes' (docs/RUNNER.md).
RUNNER_VERSION = "2.338.2"
RUNNER_ARCHIVE = f"actions-runner-osx-arm64-{RUNNER_VERSION}.tar.gz"
RUNNER_SHA256 = "25a065af409ffa317ab4d5a3b614dd15fc9c40f2172bc1b35a1b1258e919a388"
# Root's: the archive, and a new runner folder for each job.
SUPPORT = Path("/opt/sashwire-runner")
LABEL = "digital.homelab.sashwire.runner"
PLIST = Path("/Library/LaunchDaemons") / f"{LABEL}.plist"
CONFIG_NAME = ".jitconfig"
# In root's folder: jobs, check and clear each hold it (Session.exclusive).
LOCK_NAME = "session.lock"
LOG_NAME = "session.log"
CHECK_NAME = "check_runner_user.py"
# The harmless agent the check loads into the runner user's launchd
# domain, from a plist in root's folder.
PROBE_LABEL = "digital.homelab.sashwire.probe"
PROBE_NAME = "probe.plist"
# Root's copies of the scripts, the only ones root runs: never the
# checkout, which whatever runs as the owner can change
# (docs/RUNNER.md, Setting it up, step 4). Every user can read them.
INSTALLED = Path("/opt/sashwire-runner-scripts")
INSTALLED_SCRIPT = INSTALLED / "runner_session.py"
CHECK_SCRIPT = INSTALLED / CHECK_NAME
# at's queue (/usr/lib/cron is /private/var/at): atrun runs each job as
# the user owning its file.
AT_JOBS = Path("/usr/lib/cron/jobs")
# The user's temporary and cache folders, as getconf names them.
USER_FOLDER = re.compile(r"(/(?:private/)?var/folders/[A-Za-z0-9_+-]+/[A-Za-z0-9_+-]+/)([TC])/")
# release.yml's Work folder: release.py's TMPDIR, in the runner user's
# home, kept after the job. A release from the Mac uses the owner's.
RELEASE_WORK_NAME = ".sashwire-release-work"
RUNNER_WORK = Path(RUNNER_HOME) / RELEASE_WORK_NAME
# What release.py's work folders are called (tempfile.mkdtemp).
WORK_NAME = re.compile(r"sashwire-release-[A-Za-z0-9_]+")
# The most `work copy` takes, a file and in all: a work folder's files
# are the zip (4 MB for 0.4.0) and the feeds; the app folders stay.
MOST_WORK_FILE = 64 << 20
MOST_WORK_TOTAL = 128 << 20
# What jobs get (the runner's .env and .path).
RUNNER_PATH = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
LANG = "en_US.UTF-8"
# Tools, by absolute path.
LAUNCHCTL = "/bin/launchctl"
PGREP = "/usr/bin/pgrep"
PKILL = "/usr/bin/pkill"
PS = "/bin/ps"
TAR = "/usr/bin/tar"
CHMOD = "/bin/chmod"
CRONTAB = "/usr/bin/crontab"
MOUNT = "/sbin/mount"
UMOUNT = "/sbin/umount"
SUDO = "/usr/bin/sudo"
# Root's Python: the Command Line Tools', every folder of which only root
# can change. Xcode's is in /Applications, which every admin can change.
PYTHON = "/Library/Developer/CommandLineTools/usr/bin/python3"
# The Python this run uses, resolved, for the children it starts as the
# runner's user: /usr/bin/python3 is an xcrun shim, which picks the
# Python to run from that user's own cache, which a job can write.
INTERPRETER = os.path.realpath(sys.executable)
# Seconds: launchd restarts a job no sooner than 10 seconds after it
# ended, so a process that comes back shows within this.
SETTLE = 11
POLL = 1
KILL_ROUNDS = 5
# Seconds launchctl may take; bootout waits for a job to exit.
LAUNCHCTL_TIMEOUT = 120
# How long a child running as the runner's user may take, in seconds.
CHILD_TIMEOUT = 600
# Longest config accepted: GitHub's are a few KiB.
MAX_CONFIG = 65536
CONFIG_FORMAT = re.compile(r"[A-Za-z0-9+/=]+")
DEFAULT_JOBS = 2
MOST_JOBS = 10
# Bytes of the log shown as they are; anything else shows as "?".
PLAIN = set(range(0x20, 0x7F)) | {ord("\n"), ord("\t")}

# launchctl print user/UID: each line of its services block reads PID,
# status and label. A label is printable ASCII without space or "/".
SERVICE_LINE = re.compile(r"\s*\d+\s+\S+\s+(\S+)\s*")
SERVICE_LABEL = re.compile(r"[\x21-\x2e\x30-\x7e]+")
# A line of mount's list: DEVICE on PATH (OPTIONS).
MOUNT_LINE = re.compile(r"(.+?) on (/.*) \(([^()]*)\)")
# Where the kernel may name a folder on the data volume.
DATA_VOLUME = "/System/Volumes/Data"
# What the cleanup holds off until it is done.
HELD_SIGNALS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)
EXIT_OK, EXIT_FAILED, EXIT_INTERRUPTED = 0, 1, 130

# The daemon's program, run by /bin/sh as the runner's user: $1 is the
# runner folder, $2 the mode (job or check), $3 the Python for the check
# and $4 the owner's home. Its output goes to a log runner_session shows.
WRAPPER = """\
cd "$1" || exit 1
exec >> session.log 2>&1
TMPDIR=$(/usr/bin/getconf DARWIN_USER_TEMP_DIR) || exit 1
export TMPDIR
case $2 in
    job)
        IFS= read -r ACTIONS_RUNNER_INPUT_JITCONFIG < .jitconfig || exit 1
        /bin/rm -f .jitconfig
        export ACTIONS_RUNNER_INPUT_JITCONFIG
        exec ./bin/Runner.Listener run
        ;;
    check)
        exec "$3" -I -S ./check_runner_user.py "$4"
        ;;
esac
exit 1
"""


class SessionError(Exception):
    """Something the owner must fix first; the message says what."""


class ApiError(Exception):
    """GitHub's answer, through gh, couldn't be had or isn't what serve
    reads: serve goes no further."""


class Account(typing.NamedTuple):
    uid: int
    gid: int
    home: str


class Paths(typing.NamedTuple):
    """Where the session keeps things: root's folder, the archive in it,
    the runner folder each job gets, and the LaunchDaemon's plist."""

    support: Path
    archive: Path
    runner: Path
    plist: Path


DEFAULT_PATHS = Paths(SUPPORT, SUPPORT / RUNNER_ARCHIVE, SUPPORT / "runner", PLIST)


def runner_account(lookup=pwd.getpwnam):
    """sashwire-runner's UID, group and home; refuses another home or a
    system account's UID."""
    try:
        entry = lookup(RUNNER_USER)
    except KeyError:
        raise SessionError(f"there is no user {RUNNER_USER}: create it first (docs/RUNNER.md)") from None
    if entry.pw_dir != RUNNER_HOME or entry.pw_uid < FIRST_PERSON_UID:
        raise SessionError(
            f"{RUNNER_USER} must have the home {RUNNER_HOME} and a UID from {FIRST_PERSON_UID} up"
        )
    return Account(entry.pw_uid, entry.pw_gid, entry.pw_dir)


def daemon(paths, mode, owner_home=None, interpreter=INTERPRETER):
    """The LaunchDaemon, as a plist's dict. The job and the check differ
    only in the mode (and the owner's home) given to WRAPPER, which runs
    the check with `interpreter`."""
    arguments = ["/bin/sh", "-c", WRAPPER, "runner-session", str(paths.runner), mode, interpreter]
    if owner_home is not None:
        arguments.append(str(owner_home))
    return {
        "Label": LABEL,
        "UserName": RUNNER_USER,
        "SessionCreate": True,
        "ProgramArguments": arguments,
        "WorkingDirectory": str(paths.runner),
        "EnvironmentVariables": {
            "HOME": RUNNER_HOME,
            "USER": RUNNER_USER,
            "LOGNAME": RUNNER_USER,
            "LANG": LANG,
            "PATH": RUNNER_PATH,
        },
        "StandardInPath": "/dev/null",
        "RunAtLoad": False,
        "KeepAlive": False,
        # When it ends, launchd stops what is left of its process group.
        "AbandonProcessGroup": False,
    }


def write_plist(paths, plist, path=None):
    """Writes `plist` to the LaunchDaemon's path (or `path`), mode 644,
    in one step."""
    path = paths.plist if path is None else path
    temporary = path.with_name(path.name + ".new")
    with contextlib.suppress(FileNotFoundError):
        temporary.unlink()
    descriptor = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644)
    with os.fdopen(descriptor, "wb") as file:
        plistlib.dump(plist, file)
    os.chmod(temporary, 0o644)
    os.replace(temporary, path)


def probe_agent():
    """The check's probe: a harmless agent, as a job could load one."""
    return {"Label": PROBE_LABEL, "ProgramArguments": ["/bin/sleep", "600"], "RunAtLoad": True}


def read_configs(stream):
    """One just-in-time runner config per line, up to a blank line (or
    the end); refuses anything but base64 of a sane length. serve keeps
    the input open after the blank line while it watches
    (serve_stopped)."""
    # A terminal never ends its input: serve couldn't stop the jobs.
    try:
        piped = stat.S_ISFIFO(os.fstat(stream.fileno()).st_mode)
    except (OSError, ValueError):
        piped = False
    if not piped:
        raise SessionError("jobs takes the runner configs on a pipe from serve, which closes it to stop the jobs: "
                           "run serve (docs/RUNNER.md)")
    configs = []
    for line in iter(stream.readline, ""):
        if not line.strip():
            break
        configs.append(line.strip())
    if not configs:
        raise SessionError("no runner config came in")
    for config in configs:
        if len(config) > MAX_CONFIG or not CONFIG_FORMAT.fullmatch(config):
            raise SessionError("a runner config isn't what GitHub gives")
    return configs


def serve_stopped(stream):
    """Whether serve has closed `jobs`'s input, after the configs, or
    written more to it: either way, it no longer vouches for the job a
    runner takes (CAS-108). It closes the input when it ends, too."""
    return bool(select.select([stream], [], [], 0)[0])


def plain(data):
    """`data` as text with every byte but printable ASCII, newline and
    tab shown as "?": a job writes the log, and the owner's Terminal must
    not run its escape sequences."""
    return "".join(chr(byte) if byte in PLAIN else "?" for byte in data)


def shell_word(text):
    """`text`, a path or label a job may have chosen, as one word that a
    shell (zsh, bash, sh) reads back as itself, in printable ASCII on one
    line: what the owner may paste. EMPTY_HOME has a copy."""
    if all(" " <= character <= "~" for character in text):
        return shlex.quote(text)
    # $'...' with every other byte as \xHH: a newline, say, or UTF-8.
    escaped = "".join(
        chr(byte) if 0x20 <= byte < 0x7F and byte not in b"\\'" else "\\x%02x" % byte
        for byte in os.fsencode(text)
    )
    return "$'" + escaped + "'"


@contextlib.contextmanager
def signals_held():
    """Blocks HELD_SIGNALS, for this process and the tools it starts,
    until the block ends; one that came meanwhile arrives then."""
    old = signal.pthread_sigmask(signal.SIG_BLOCK, HELD_SIGNALS)
    try:
        yield
    finally:
        signal.pthread_sigmask(signal.SIG_SETMASK, old)


class Session:
    """The root side: one daemon at a time, for a job or the check.
    `run`, `account`, `sleep`, `chown`, `root_uid`, `spawn` (children as
    the runner's user), `user_folders`, `at_jobs` and `lstat` (for the
    files launchd services come from) stand in for the real ones in
    tests."""

    def __init__(self, run, paths=DEFAULT_PATHS, account=None, out=None, sleep=time.sleep, chown=None,
                 root_uid=0, check_script=CHECK_SCRIPT, spawn=None, user_folders=None, at_jobs=AT_JOBS,
                 lstat=os.lstat, halted=None):
        self.run = run
        self.paths = paths
        self.account = runner_account() if account is None else account
        self.out = sys.stdout if out is None else out
        self.sleep = sleep
        self.chown = chown or (lambda path, uid, gid: os.chown(path, uid, gid, follow_symlinks=False))
        self.root_uid = root_uid
        self.check_script = check_script
        self.spawn = spawn or spawn_as
        self.user_folders = user_folders or self._ask_user_folders
        self.at_jobs = at_jobs
        self.lstat = lstat
        # For `jobs`: whether serve has stopped watching (serve_stopped).
        self.halted = halted or (lambda: False)

    def say(self, text):
        with contextlib.suppress(OSError):
            print(text, file=self.out, flush=True)

    def left(self):
        """Whether the runner's user still runs a process."""
        found = self.run([PGREP, "-U", str(self.account.uid)])
        if found.returncode not in (0, 1):
            raise SessionError(f"pgrep failed: {found.stderr.strip() or found.returncode}")
        return found.returncode == 0

    def stop_processes(self, settle=True):
        """Stops every process of the runner's user, first booting out its
        launchd domain, where a job may have loaded an agent of its own.
        With `settle`, then waits out launchd's restart delay and looks
        again: something that comes back could read the next job's
        config."""
        # Fails when the domain doesn't exist, which is fine: what counts
        # is what is left.
        self._launchctl("bootout", f"user/{self.account.uid}", required=False)
        self._require_no_services()
        for _ in range(KILL_ROUNDS):
            if not self.left():
                if not settle:
                    return
                self.sleep(SETTLE)
                if not self.left():
                    return
            self.run([PKILL, "-KILL", "-U", str(self.account.uid)])
            self.sleep(POLL)
        raise SessionError(
            f"a process of {RUNNER_USER} keeps coming back (pgrep -l -U {RUNNER_USER} names it); "
            "find what starts it, such as a LaunchAgent it loaded, before running a job (docs/RUNNER.md)"
        )

    def _require_no_services(self):
        """After the bootout, the user's domain must be gone or hold only
        services from files only root can change, whatever their labels:
        an agent a job loaded, with a timer or a path it watches, could
        start during the next job."""
        domain = f"user/{self.account.uid}"
        listing = self._launchctl("print", domain, required=False)
        if listing.returncode != 0:
            return
        labels = user_services(listing.stdout)
        if labels is None:
            raise SessionError(
                f"couldn't read launchctl print {domain}: its services aren't listed as this script "
                f"expects; read it (sudo launchctl print {domain}) before running a job (docs/RUNNER.md)"
            )
        left = [label for label in labels if not self._roots_service(label)]
        if left:
            raise SessionError(
                f"{RUNNER_USER}'s launchd domain still holds {', '.join(shell_word(label) for label in left)} "
                f"after its bootout, from a file someone but root could change, or none: a job may have "
                f"loaded it. sudo {PYTHON} -I -S {INSTALLED_SCRIPT} clear shows where each comes from and "
                "boots it out (docs/RUNNER.md, When a job can't start)"
            )

    def _services_left(self):
        """The labels in the runner user's launchd domain, if it is there
        and lists them as user_services expects."""
        listing = self._launchctl("print", f"user/{self.account.uid}", required=False)
        return (user_services(listing.stdout) or []) if listing.returncode == 0 else []

    def _service_file(self, label):
        """The file `label`'s service in the runner user's domain came
        from, as launchctl names it; None if it names none."""
        detail = self._launchctl("print", f"user/{self.account.uid}/{label}", required=False)
        return service_path(detail.stdout) if detail.returncode == 0 else None

    def _roots_service(self, label):
        """Whether `label`'s service in the runner user's domain comes from
        a file that is there and only root can change: a job can't have
        made it."""
        if not SERVICE_LABEL.fullmatch(label):
            return False
        path = self._service_file(label)
        if path is None or not os.path.isabs(path) or os.path.normpath(path) != path:
            return False
        try:
            self.lstat(path)
        except OSError:
            return False
        return root_alone(Path(path), self.lstat, self.root_uid) is None

    def refuse_scheduled_work(self):
        """Stops if the runner's user has a crontab or an at job, either
        of which could start a process between jobs."""
        if self.run([CRONTAB, "-l", "-u", RUNNER_USER]).returncode == 0:
            raise SessionError(
                f"{RUNNER_USER} has a crontab, which a job may have left: read it, then remove it with "
                f"sudo crontab -r -u {RUNNER_USER} (docs/RUNNER.md)"
            )
        try:
            entries = list(os.scandir(self.at_jobs))
        except FileNotFoundError:
            entries = []
        for entry in entries:
            with contextlib.suppress(FileNotFoundError):
                if entry.stat(follow_symlinks=False).st_uid == self.account.uid:
                    raise SessionError(
                        f"{RUNNER_USER} has an at job, which a job may have left: list it with sudo atq, "
                        "then remove it with sudo atrm and its number (docs/RUNNER.md)"
                    )

    def _as_runner(self, code, arguments):
        """Runs `code` as the runner's user; its status and output. Stops
        it after CHILD_TIMEOUT seconds."""
        child = self.spawn(self.account, code, [str(word) for word in arguments], stdout=subprocess.PIPE)
        try:
            output, errors = child.communicate(timeout=CHILD_TIMEOUT)
        except subprocess.TimeoutExpired:
            child.kill()
            child.communicate()
            raise SessionError(
                f"a child running as {RUNNER_USER} took over {CHILD_TIMEOUT} seconds; it was stopped"
            ) from None
        return child.returncode, plain(output or b""), plain(errors or b"")

    def _ask_user_folders(self):
        """The runner user's temporary and cache folders, from getconf as
        that user: refuses any other folder."""
        code, output, errors = self._as_runner(USER_FOLDERS, [])
        folders = output.split()
        found = [USER_FOLDER.fullmatch(folder) for folder in folders]
        if (
            code != 0
            or len(found) != 2
            or not all(found)
            or [match.group(2) for match in found] != ["T", "C"]
            or found[0].group(1) != found[1].group(1)
        ):
            raise SessionError(
                f"couldn't find {RUNNER_USER}'s temporary and cache folders: "
                f"{errors.strip() or output.strip()}"
            )
        return folders

    def empty_home(self):
        """As the runner's user, empties its home, but for release.py's
        work folders, and its temporary and cache folders, and closes its
        home: what one job leaves there (a ~/.gitconfig, keychain
        preferences, SwiftPM's and Xcode's caches, a LaunchAgent) never
        meets the next. Stops first at a mount (_refuse_mounts)."""
        folders = self.user_folders()
        self._refuse_mounts([self.account.home, *folders])
        code, _, errors = self._as_runner(EMPTY_HOME, [self.account.home, *folders])
        if code != 0:
            raise SessionError(
                f"couldn't empty {RUNNER_USER}'s home and folders: {errors.strip() or code} "
                "(docs/RUNNER.md, When a job can't start)"
            )

    def _refuse_mounts(self, folders):
        """Stops if a volume is mounted in the runner user's home or its
        `folders`, or if that user mounted one anywhere: the emptying must
        cross into no volume, and a volume one job mounted could meet the
        next. Unmounts nothing: the owner looks first."""
        listed = self.run([MOUNT])
        found = mounts(listed.stdout) if listed.returncode == 0 else None
        if found is None:
            said = listed.stderr.strip() or "a line that doesn't read DEVICE on PATH (OPTIONS)"
            raise SessionError(f"couldn't read {MOUNT}'s list of mounts: {plain(said.encode())}")
        names = set().union(*(system_names(folder) for folder in folders))
        mounted = [
            point
            for point, options in found
            if f"mounted by {RUNNER_USER}" in options
            or any(point == name or point.startswith(name + "/") for name in names)
        ]
        if mounted:
            unmount = "".join(f"\n    sudo {UMOUNT} {shell_word(point)}" for point in mounted)
            raise SessionError(
                f"a volume is mounted in {RUNNER_USER}'s home or folders, or {RUNNER_USER} mounted it, "
                "as a job may have; nothing was unmounted. See what it is, then unmount it "
                f"(docs/RUNNER.md, When a job can't start):{unmount}"
            )

    def _close_support(self):
        """Root's folder, mode 700, with one ACL entry: the runner's user
        may pass through it to the runner folder, and no one else may.
        The runner folder is open to all (sticky), and the runner writes
        its credentials and the checkout there."""
        self._require_roots(self.paths.support)
        os.chmod(self.paths.support, 0o700)
        support = str(self.paths.support)
        for command in ([CHMOD, "-N", support], [CHMOD, "+a", f"user:{RUNNER_USER} allow search", support]):
            answer = self.run(command)
            if answer.returncode != 0:
                raise SessionError(f"chmod {command[1]} {support} failed: {answer.stderr.strip()}")

    def _require_roots(self, *paths):
        for path in paths:
            try:
                info = os.lstat(path)
            except FileNotFoundError:
                raise SessionError(f"there is no {path}: set it up as docs/RUNNER.md says") from None
            if info.st_uid != self.root_uid or info.st_mode & 0o022 or stat.S_ISLNK(info.st_mode):
                raise SessionError(f"{path} must be root's, and writable only by root (docs/RUNNER.md)")

    def _check_archive(self):
        self._require_roots(self.paths.archive)
        digest = hashlib.sha256()
        with open(self.paths.archive, "rb") as archive:
            for block in iter(lambda: archive.read(1 << 20), b""):
                digest.update(block)
        if digest.hexdigest() != RUNNER_SHA256:
            raise SessionError(
                f"{self.paths.archive} isn't actions/runner {RUNNER_VERSION}: its SHA-256 differs"
            )

    def _write(self, name, text, mode):
        flags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW
        descriptor = os.open(self.paths.runner / name, flags, mode)
        with os.fdopen(descriptor, "w", encoding="ascii") as file:
            file.write(text)
        os.chmod(self.paths.runner / name, mode)

    def _remove_runner_folder(self):
        runner = self.paths.runner
        if os.path.islink(runner):
            os.unlink(runner)
        elif runner.exists():
            shutil.rmtree(runner)

    def prepare(self, mode, config=None):
        """A new runner folder: for a job, the unpacked runner with its
        .env, .path and config; for the check, the check script."""
        self._close_support()
        if mode == "job":
            self._check_archive()
        self._remove_runner_folder()
        runner = self.paths.runner
        runner.mkdir(mode=0o755)
        if mode == "job":
            unpacked = self.run([TAR, "-xzf", str(self.paths.archive), "-C", str(runner), "--no-same-owner"])
            if unpacked.returncode != 0:
                raise SessionError(f"unpacking the runner failed: {unpacked.stderr.strip()}")
            for folder, folders, files in os.walk(runner):
                for name in folders + files:
                    path = os.path.join(folder, name)
                    if not os.path.islink(path):
                        os.chmod(path, stat.S_IMODE(os.lstat(path).st_mode) & ~0o022)
            self._write(".env", f"LANG={LANG}\n", 0o644)
            self._write(".path", RUNNER_PATH + "\n", 0o644)
            self._write(CONFIG_NAME, config + "\n", 0o400)
            self.chown(runner / CONFIG_NAME, self.account.uid, self.account.gid)
        else:
            self._write(CHECK_NAME, self.check_script.read_text(encoding="utf-8"), 0o644)
        # Sticky: the runner's user may add files, never change root's.
        os.chmod(runner, 0o1777)

    def _launchctl(self, *words, required=True):
        answer = self.run([LAUNCHCTL, *words], timeout=LAUNCHCTL_TIMEOUT)
        if required and answer.returncode != 0:
            raise SessionError(f"launchctl {words[0]} failed: {answer.stderr.strip() or answer.returncode}")
        return answer

    def start(self, plist):
        """Writes the daemon, bootstraps it and starts it; its PID."""
        self._launchctl("bootout", f"system/{LABEL}", required=False)
        write_plist(self.paths, plist)
        self._launchctl("bootstrap", "system", str(self.paths.plist))
        started = self._launchctl("kickstart", "-p", f"system/{LABEL}")
        try:
            return int(started.stdout.strip().split()[-1])
        except (IndexError, ValueError):
            raise SessionError("launchctl kickstart gave no PID") from None

    def follow(self, pid):
        """Shows the daemon's log as plain text until its process ends;
        returns everything shown."""
        log = None
        shown = []
        try:
            while True:
                alive = self.run([PS, "-p", str(pid), "-o", "pid="]).returncode == 0
                log = log if log is not None else self._open_log()
                if log is not None:
                    text = plain(os.read(log, 1 << 16))
                    while text:
                        shown.append(text)
                        self.say(text.rstrip("\n"))
                        text = plain(os.read(log, 1 << 16))
                if not alive:
                    return "".join(shown)
                # Each second, from just after the daemon starts: serve
                # may have found its runner took a job that isn't the
                # release's own.
                self._require_watched()
                self.sleep(POLL)
        finally:
            if log is not None:
                os.close(log)

    def _open_log(self):
        """The log, if it is a plain file with one name: never through a
        link a job made, symbolic or hard."""
        try:
            descriptor = os.open(self.paths.runner / LOG_NAME, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        except OSError:
            return None
        info = os.fstat(descriptor)
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            os.close(descriptor)
            return None
        return descriptor

    def stop(self):
        """Boots the daemon out, stops what is left of the runner's user,
        and deletes the plist and the runner folder."""
        problems = []
        self._launchctl("bootout", f"system/{LABEL}", required=False)
        try:
            self.stop_processes(settle=False)
        except SessionError as error:
            problems.append(str(error))
        with contextlib.suppress(FileNotFoundError):
            self.paths.plist.unlink()
        self._remove_runner_folder()
        if problems:
            raise SessionError("; ".join(problems))

    def settle(self):
        """Stops every service and process of the runner's user, and
        refuses its scheduled work."""
        self.stop_processes()
        self.refuse_scheduled_work()

    @contextlib.contextmanager
    def exclusive(self, command):
        """Holds root's lock while `command` (jobs, check or clear) runs:
        one at a time, so clear can't empty the runner user's home between
        two of serve's jobs, or during the check. The lock file is in
        root's folder, root's, mode 600, opened through no link; the lock
        ends with the process."""
        self._require_roots(self.paths.support)
        path = self.paths.support / LOCK_NAME
        try:
            descriptor = os.open(path, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        except OSError as error:
            raise SessionError(f"couldn't open {path}: {error.strerror}; it must be a file of root's") from None
        try:
            info = os.fstat(descriptor)
            # Its link count isn't checked: only root adds names in root's
            # folder, but a job may give the file one elsewhere on the
            # volume (ln), and flock locks the file, whatever its names.
            if not stat.S_ISREG(info.st_mode) or info.st_uid != self.root_uid:
                raise SessionError(f"{path} must be a file of root's")
            os.fchmod(descriptor, 0o600)
            try:
                fcntl.flock(descriptor, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                holder = plain(os.read(descriptor, 200)).strip() or "another of them"
                raise SessionError(
                    f"{holder} is running: jobs, check and clear run one at a time; run this once it has ended, "
                    "or stop it (Ctrl-C where it runs): its lock ends with it, and there is nothing to delete"
                ) from None
            # Names the holder for a command it refuses.
            os.ftruncate(descriptor, 0)
            os.write(descriptor, f"{command} (PID {os.getpid()})\n".encode())
            yield
        finally:
            os.close(descriptor)

    def clear(self):
        """`clear`, holding root's lock (exclusive)."""
        with self.exclusive("clear"):
            self._clear()

    def _clear(self):
        """What the owner runs when a job can't start, in place of commands
        on names a job chose: boots out each service a job left in the
        runner user's launchd domain, its label an argument, never through
        a shell, saying where each came from; then, as before a job, stops
        that user's processes and, as that user, makes its temporary or
        cache folder a real one again if a job made it a link, and empties
        its home and folders, through no link. Unmounts nothing, and
        leaves a crontab or at job for the owner to read first. Refuses
        while the runner's daemon is loaded: a job or the check runs."""
        if self._launchctl("print", f"system/{LABEL}", required=False).returncode == 0:
            raise SessionError(
                f"a job or the check is running in system/{LABEL}: clear only between them"
            )
        domain = f"user/{self.account.uid}"
        self._launchctl("bootout", domain, required=False)
        for label in self._services_left():
            if self._roots_service(label):
                continue
            path = self._service_file(label)
            self.say(f"runner_session: booting out {shell_word(label)}, from "
                     f"{shell_word(path) if path is not None else 'no file'}")
            self._launchctl("bootout", f"{domain}/{label}", required=False)
        self.settle()
        code, output, errors = self._as_runner(REMAKE_FOLDERS, self.user_folders())
        for line in output.splitlines():
            self.say(f"runner_session: {line}")
        if code != 0:
            raise SessionError(f"couldn't make {RUNNER_USER}'s temporary and cache folders again: "
                               f"{errors.strip() or code}")
        self.empty_home()
        self.settle()
        self.say(f"runner_session: cleared {RUNNER_USER}'s services, processes, home and folders")

    def probe_bootout(self):
        """For the check: loads a harmless agent into the runner user's
        launchd domain, as a job could, and requires stop_processes to
        remove it. Booting out the domain is what keeps a job's agents
        from the next job; only a real Mac shows that it does."""
        self._require_roots(self.paths.support)
        plist = self.paths.support / PROBE_NAME
        domain = f"user/{self.account.uid}"
        probe = f"{domain}/{PROBE_LABEL}"
        write_plist(self.paths, probe_agent(), plist)
        try:
            self._launchctl("bootstrap", domain, str(plist))
            if self._launchctl("print", probe, required=False).returncode != 0:
                raise SessionError(f"a probe agent didn't load into {RUNNER_USER}'s launchd domain")
            try:
                self.stop_processes()
            except SessionError as error:
                raise SessionError(
                    f"booting out {RUNNER_USER}'s launchd domain didn't remove a probe agent: {error}"
                ) from None
            if self._launchctl("print", probe, required=False).returncode == 0:
                raise SessionError(
                    f"booting out {RUNNER_USER}'s launchd domain left a probe agent, {PROBE_LABEL}: an "
                    "agent a job loads could outlive the job. Run no job here until that is understood "
                    "(docs/RUNNER.md)"
                )
            self.say(f"runner_session: booting out {RUNNER_USER}'s launchd domain removed a probe agent")
        finally:
            with signals_held():
                self._launchctl("bootout", probe, required=False)
                with contextlib.suppress(FileNotFoundError):
                    plist.unlink()

    def _require_watched(self):
        """Stops if serve has stopped watching: it closed this command's
        input, having found a runner took a job that isn't the release's
        own, or having ended. Raised during a job, it stops that job by
        the same cleanup as Ctrl-C (run_one)."""
        if self.halted():
            raise SessionError(
                "serve stopped watching the runners (it closed this command's input): the job under way, "
                "if any, is stopped, and no other starts; serve says why"
            )

    def run_jobs(self, configs):
        """`jobs`: each config's job in turn, while serve watches,
        holding root's lock (exclusive) from the first to the last."""
        with self.exclusive("jobs"):
            for number, config in enumerate(configs, 1):
                self._require_watched()
                self.say(f"runner_session: job {number} of {len(configs)}: waiting for GitHub to send one")
                self.run_one("job", config)

    def check(self, owner_home):
        """`check` against `owner_home`, holding root's lock (exclusive);
        0 only if it passed."""
        with self.exclusive("check"):
            return self.run_one("check", owner_home=owner_home)

    def run_one(self, mode, config=None, owner_home=None):
        """One daemon, start to end: a job with `config`, or the check
        against `owner_home`. For the check, 0 only if it passed."""
        self.settle()
        if mode == "check":
            self.probe_bootout()
        self.empty_home()
        # The emptying ran as the runner's user: what it may have left
        # running or loaded goes before the runner's config is written.
        self.settle()
        try:
            self.prepare(mode, config)
            self._require_watched()
            pid = self.start(daemon(self.paths, mode, owner_home))
            shown = self.follow(pid)
        finally:
            with signals_held():
                self.stop()
        if mode == "check":
            return EXIT_OK if "\nVerdict: PASS" in "\n" + shown else EXIT_FAILED
        return EXIT_OK


def user_services(listing):
    """The labels in the services block of `launchctl print user/UID`,
    whose lines read PID, status and label; None unless the block is
    there, closed, and every line in it reads so."""
    lines = listing.splitlines()
    starts = [number for number, line in enumerate(lines) if line.strip() == "services = {"]
    if not starts:
        return None
    labels = []
    for line in lines[starts[0] + 1:]:
        if line.strip() == "}":
            return labels
        found = SERVICE_LINE.fullmatch(line)
        if not found:
            return None
        labels.append(found.group(1))
    return None


def mounts(listing):
    """Each mount point in mount's list, with its options; None unless
    there is one and every line reads DEVICE on PATH (OPTIONS). A path
    with a newline in it fails that: so it is refused, never missed."""
    found = []
    for line in listing.splitlines():
        match = MOUNT_LINE.fullmatch(line)
        if not match:
            return None
        found.append((match.group(2), match.group(3).split(", ")))
    return found or None


def system_names(folder):
    """The names the kernel may give `folder` in mount's list: /var is
    /private/var, and each is on the data volume too."""
    folder = os.path.normpath(folder)
    names = {folder}
    if folder.startswith("/var/"):
        names.add("/private" + folder)
    if folder.startswith("/private/var/"):
        names.add(folder[len("/private"):])
    return names | {DATA_VOLUME + name for name in names}


def service_path(detail):
    """The file a service came from, from `launchctl print
    user/UID/LABEL`; None if it names none."""
    for line in detail.splitlines():
        if line.startswith("\tpath = "):
            return line[len("\tpath = "):]
    return None


# The children that run as the runner's user or the owner. Each takes its
# paths as arguments.

# Prints the user's temporary and cache folders.
USER_FOLDERS = r"""
import subprocess
for name in ("DARWIN_USER_TEMP_DIR", "DARWIN_USER_CACHE_DIR"):
    found = subprocess.run(["/usr/bin/getconf", name], capture_output=True, text=True, check=True)
    print(found.stdout.strip())
"""

# For clear. argv: the temporary and cache folders, which getconf named.
# Makes each that is no folder, a link say, a real one again, mode 700:
# removes what is there, never what a link names.
REMAKE_FOLDERS = r"""
import os, stat, sys
for folder in (os.path.normpath(folder) for folder in sys.argv[1:]):
    try:
        info = os.lstat(folder)
    except FileNotFoundError:
        info = None
    if info is not None and stat.S_ISDIR(info.st_mode):
        continue
    if info is not None:
        os.unlink(folder)
    os.mkdir(folder, 0o700)
    print("made %s a folder again" % folder)
"""

# argv[1]: the home; then the temporary and cache folders. Each must be a
# real folder of this user's. Empties each, keeping in the home only
# .sashwire-release-work's work folders, real folders all, then closes
# the home. rm follows no link, crosses onto no other volume and goes to
# any depth; whatever a job set to stop a removal (user flags, an ACL, a
# mode) open_up clears the same way, then rm tries again. A volume
# mounted on what it would remove or empty, it leaves, and names. Each
# path it names, it quotes as shell_word does.
EMPTY_HOME = r'''
import os, re, shlex, stat, subprocess, sys
home, folders = os.path.normpath(sys.argv[1]), [os.path.normpath(folder) for folder in sys.argv[2:]]
keep = ".sashwire-release-work"
work_name = re.compile(r"sashwire-release-[A-Za-z0-9_]+\Z")
user_flags = stat.UF_IMMUTABLE | stat.UF_APPEND
failed = []

def shell_word(text):
    """`text`, a path or label a job may have chosen, as one word that a
    shell (zsh, bash, sh) reads back as itself, in printable ASCII on one
    line: what the owner may paste. EMPTY_HOME has a copy."""
    if all(" " <= character <= "~" for character in text):
        return shlex.quote(text)
    # $'...' with every other byte as \xHH: a newline, say, or UTF-8.
    escaped = "".join(
        chr(byte) if 0x20 <= byte < 0x7F and byte not in b"\\'" else "\\x%02x" % byte
        for byte in os.fsencode(text)
    )
    return "$'" + escaped + "'"

for top in (home, *folders):
    try:
        info = os.lstat(top)
    except OSError as error:
        sys.exit("%s: %s" % (shell_word(top), error.strerror))
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid():
        sys.exit("%s isn't a real folder of this user's: a link, say" % shell_word(top))

def real_folder(path):
    try:
        return stat.S_ISDIR(os.lstat(path).st_mode)
    except FileNotFoundError:
        return False

def opened(names, device):
    # Of `names`, in this folder, those that are no link and on `device`,
    # with their user flags cleared, then their ACLs, which can't change
    # while such a flag is on, then their modes opened; the folders among
    # them. chmod -N follows a link, so it gets none; it takes every word
    # after -N for a name, "--" too, and each starts "./" all the same.
    real = []
    for name in names:
        try:
            info = os.lstat(name)
        except OSError:
            continue
        if stat.S_ISLNK(info.st_mode) or info.st_dev != device:
            continue
        real.append((name, info))
        if info.st_flags & user_flags:
            try:
                os.chflags(name, info.st_flags & ~user_flags, follow_symlinks=False)
            except OSError:
                pass
    for start in range(0, len(real), 256):
        subprocess.run(["/bin/chmod", "-N", *["./" + name for name, _ in real[start:start + 256]]],
                       capture_output=True)
    found = []
    for name, info in real:
        folder = stat.S_ISDIR(info.st_mode)
        try:
            os.chmod(name, stat.S_IMODE(info.st_mode) | (0o700 if folder else 0o600), follow_symlinks=False)
        except OSError:
            pass
        if folder:
            found.append(name)
    return found

def open_up(path, device, inside):
    # Opens up `path` and, if `inside`, all in it, at any depth: from
    # inside each folder, by name, entered with O_NOFOLLOW.
    os.chdir(os.path.dirname(path))
    pending = [opened([os.path.basename(path)], device)]
    while inside and pending:
        if not pending[-1]:
            pending.pop()
            if pending:
                os.chdir("..")
            continue
        try:
            entered = os.open(pending[-1].pop(), os.O_RDONLY | os.O_NOFOLLOW | os.O_DIRECTORY)
        except OSError:
            continue
        os.fchdir(entered)
        os.close(entered)
        try:
            names = sorted(os.listdir("."))
        except OSError:
            names = []
        pending.append(opened(names, device))
    os.chdir("/")

def remove(path, device):
    # rm -x stays on the volume of each path it is given, whatever that
    # is: one mounted on `path` itself would be emptied.
    try:
        if os.lstat(path).st_dev != device:
            failed.append("%s (another volume is mounted there)" % shell_word(path))
            return
    except FileNotFoundError:
        return
    for attempt in (1, 2):
        removed = subprocess.run(["/bin/rm", "-rfx", "--", path], capture_output=True)
        if not os.path.lexists(path):
            return
        if attempt == 1:
            open_up(path, device, True)
    # rm's last complaint, without the path in it: "rm: PATH: why".
    said = removed.stderr.decode("ascii", "replace").strip().splitlines()
    failed.append("%s (%s)" % (shell_word(path), said[-1].rsplit(": ", 1)[-1] if said else "still there"))

def empty(folder, kept):
    device = os.lstat(folder).st_dev
    open_up(folder, device, False)
    for entry in sorted(os.listdir(folder)):
        path = os.path.join(folder, entry)
        if not kept(entry, path):
            remove(path, device)

empty(home, lambda entry, path: entry == keep and real_folder(path))
work = os.path.join(home, keep)
if real_folder(work):
    # empty takes the device of the folder it empties: so a volume
    # mounted there is checked here.
    if os.lstat(work).st_dev != os.lstat(home).st_dev:
        failed.append("%s (another volume is mounted there)" % shell_word(work))
    else:
        empty(work, lambda entry, path: bool(work_name.match(entry)) and real_folder(path))
for folder in folders:
    empty(folder, lambda entry, path: False)
os.chmod(home, 0o700)
if failed:
    sys.exit("couldn't remove " + ", ".join(failed))
'''


# argv[1]: the runner's work root. Prints each work folder and its time.
LIST_WORK = r"""
import os, re, sys, time
name = re.compile(r"sashwire-release-[A-Za-z0-9_]+\Z")
try:
    entries = sorted(os.listdir(sys.argv[1]))
except FileNotFoundError:
    entries = []
for entry in entries:
    if name.match(entry):
        when = os.lstat(os.path.join(sys.argv[1], entry)).st_mtime
        print(entry + "  " + time.strftime("%Y-%m-%d %H:%M", time.localtime(when)))
"""

# argv[1]: the work root; then the folders to delete. A link goes, not
# what it names.
DELETE_WORK = r"""
import os, re, shutil, sys
name = re.compile(r"sashwire-release-[A-Za-z0-9_]+\Z")
for entry in sys.argv[2:]:
    if not name.match(entry):
        sys.exit("not a work folder: " + entry)
    path = os.path.join(sys.argv[1], entry)
    if os.path.islink(path) or os.path.isfile(path):
        os.unlink(path)
    else:
        shutil.rmtree(path)
    print("deleted " + entry)
"""

# argv[1]: a work folder; argv[2] and [3]: the most bytes a file and in
# all. Each regular file at its top level, with one file open at a time:
# first checks that it can read it and its size, refusing more before
# writing anything; then writes it, read through no link, a chunk at a
# time, as a line "NAME<tab>SIZE" and then its bytes, and ends with an
# empty line. A file it can't read fails the copy, never skipped.
READ_WORK = r"""
import os, re, stat, sys
file_name = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*\Z")
folder, most_file, most_total = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
out = sys.stdout.buffer

def opened(entry):
    try:
        return os.open(os.path.join(folder, entry), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except OSError as error:
        sys.exit("couldn't read %s: %s" % (entry, error.strerror))

try:
    entries = sorted(os.listdir(folder))
except OSError as error:
    sys.exit("couldn't read the work folder: %s" % error.strerror)
files, total = [], 0
for entry in entries:
    if not file_name.match(entry):
        continue
    try:
        info = os.lstat(os.path.join(folder, entry))
    except OSError as error:
        sys.exit("couldn't read %s: %s" % (entry, error.strerror))
    # Links and folders (the app) aren't copied.
    if not stat.S_ISREG(info.st_mode):
        continue
    os.close(opened(entry))
    if info.st_size > most_file:
        sys.exit("%s is %d bytes; a work folder's files are at most %d" % (entry, info.st_size, most_file))
    total += info.st_size
    files.append((entry, info))
if total > most_total:
    sys.exit("its files are %d bytes in all; a work folder's are at most %d" % (total, most_total))
for entry, info in files:
    fd = opened(entry)
    found = os.fstat(fd)
    if (found.st_dev, found.st_ino, found.st_size) != (info.st_dev, info.st_ino, info.st_size):
        sys.exit("changed while read: " + entry)
    out.write(("%s\t%d\n" % (entry, info.st_size)).encode())
    left = info.st_size
    while left:
        data = os.read(fd, min(1 << 20, left))
        if not data:
            sys.exit("changed while read: " + entry)
        out.write(data)
        left -= len(data)
    os.close(fd)
out.write(b"\n")
out.flush()
"""

# argv[1]: the new folder, in the owner's work root, which it makes (and
# that root if needed) only once the first file comes; argv[2] and [3]:
# the most bytes a file and in all. Reads what READ_WORK writes, a chunk
# at a time; prints each file it wrote. Unless it reads to the end, it
# removes the folder it made.
WRITE_WORK = r"""
import os, re, shutil, sys
file_name = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*\Z")
folder, most_file, most_total = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
source = sys.stdin.buffer
made = []
total = 0

def make():
    os.makedirs(os.path.dirname(folder), mode=0o700, exist_ok=True)
    os.mkdir(folder, 0o700)
    made.append(folder)

try:
    while True:
        header = source.readline()
        if header == b"\n":
            break
        if not header:
            sys.exit("the copy was cut short")
        entry, size = header.decode("ascii").rstrip("\n").split("\t")
        size = int(size)
        total += size
        if not file_name.match(entry) or size > most_file or total > most_total:
            sys.exit("not a work folder's file: " + entry)
        if not made:
            make()
        fd = os.open(os.path.join(folder, entry), os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "wb") as file:
            left = size
            while left:
                data = source.read(min(1 << 20, left))
                if not data:
                    sys.exit("the copy was cut short: " + entry)
                file.write(data)
                left -= len(data)
        print(entry)
    if not made:
        make()
except BaseException:
    for path in made:
        shutil.rmtree(path, ignore_errors=True)
    raise
"""


def spawn_as(account, code, arguments, stdin=None, stdout=None, popen=subprocess.Popen):
    """Runs `code` with this run's Python, resolved (INTERPRETER), as
    `account`, in no other group, with an environment of its own; returns
    the child."""
    return popen(
        [INTERPRETER, "-I", "-S", "-c", code, *arguments],
        user=account.uid,
        group=account.gid,
        extra_groups=[],
        env={"HOME": account.home, "PATH": "/usr/bin:/bin", "LANG": LANG},
        cwd="/",
        stdin=stdin,
        stdout=stdout,
        stderr=subprocess.PIPE,
    )


def root_alone(path, lstat=os.lstat, root_uid=0):
    """The first of `path` and the folders above it that isn't root's,
    writable by root alone, and no link; None if there is none. Those not
    there are passed over: only someone who can write the folder above
    can make them."""
    for part in (path, *path.parents):
        try:
            info = lstat(part)
        except FileNotFoundError:
            continue
        if stat.S_ISLNK(info.st_mode) or info.st_uid != root_uid or info.st_mode & 0o022:
            return part
    return None


def interpreter_paths():
    """Where this Python runs and imports from, resolved: the
    interpreter, its prefix, each folder on sys.path, and each
    site-packages folder it reads .pth files from, there or not yet."""
    found = [sys.executable, sys.prefix, *sys.path, *site.getsitepackages()]
    return list(dict.fromkeys(os.path.realpath(path) for path in found if path))


def require_installed(script, lstat=os.lstat, root_uid=0, python=None):
    """Refuses unless `script` is one of root's installed copies, and it
    and every folder above it are root's, writable by root alone, and no
    link; and so is everything `python` names (interpreter_paths). That
    Python has started by then, and read what it reads at startup: the
    check finds a setup a later run mustn't use, and guards no run under
    way. What keeps root's own run root's is PYTHON's full path, with -I
    and -S."""
    script = Path(os.path.abspath(script))
    if script not in (INSTALLED_SCRIPT, CHECK_SCRIPT):
        raise SessionError(
            f"run root's copy in {INSTALLED}, not {script}: install it as docs/RUNNER.md says "
            "(Setting it up, step 4)"
        )
    found = root_alone(script, lstat, root_uid)
    if found is not None:
        raise SessionError(
            f"{found} must be root's, writable by root alone, and no link: install the scripts in "
            f"{INSTALLED} as docs/RUNNER.md says (Setting it up, step 4)"
        )
    for path in interpreter_paths() if python is None else python:
        found = root_alone(Path(path), lstat, root_uid)
        if found is not None:
            raise SessionError(
                f"{found} must be root's, writable by root alone, and no link: root's Python runs or "
                f"imports from {path}. Run root's commands with {PYTHON}, the Command Line Tools' "
                "(docs/RUNNER.md, What the jobs need)"
            )


def home_owner(home, stat=os.stat, lookup=pwd.getpwuid, runner_uid=None):
    """The account that owns `home`: a person's, not a system account's
    or the runner's."""
    uid = stat(home).st_uid
    if uid < FIRST_PERSON_UID or uid == runner_uid:
        raise SessionError(f"{home} isn't a person's home folder")
    entry = lookup(uid)
    return Account(entry.pw_uid, entry.pw_gid, entry.pw_dir)


def work(action, arguments, runner, spawn, out, root=RUNNER_WORK, owner=None,
         most=(MOST_WORK_FILE, MOST_WORK_TOTAL)):
    """`work list`, `work delete NAME...` or `work copy NAME OWNER_HOME`,
    each done by children running as `runner` or the home's owner; a copy
    takes at most `most` bytes a file and in all. Returns the exit
    status."""
    owner = owner or (lambda home: home_owner(home, runner_uid=runner.uid))
    names = arguments if action == "delete" else arguments[:1]
    for name in names:
        if not WORK_NAME.fullmatch(name):
            raise SessionError(f"{name!r} isn't a work folder's name (sashwire-release-...)")

    def finish(child, text_in=None):
        output, errors = child.communicate(text_in)
        for line in plain(output or b"").splitlines() + plain(errors or b"").splitlines():
            with contextlib.suppress(OSError):
                print(line, file=out)
        return child.returncode

    if action in ("list", "delete"):
        code, arguments = (LIST_WORK, [str(root)]) if action == "list" else (DELETE_WORK, [str(root), *names])
        return EXIT_OK if finish(spawn(runner, code, arguments, stdout=subprocess.PIPE)) == 0 else EXIT_FAILED

    name, home = arguments
    account = owner(home)
    destination = Path(home) / RELEASE_WORK_NAME / name
    limits = [str(most[0]), str(most[1])]
    reader = spawn(runner, READ_WORK, [str(root / name), *limits], stdout=subprocess.PIPE)
    writer = spawn(
        account, WRITE_WORK, [str(destination), *limits], stdin=reader.stdout, stdout=subprocess.PIPE
    )
    reader.stdout.close()
    written = finish(writer)
    read = finish(reader)
    if written != 0 or read != 0:
        with contextlib.suppress(OSError):
            print(f"runner_session: copying {name} failed", file=out)
        return EXIT_FAILED
    with contextlib.suppress(OSError):
        print(f"runner_session: copied to {destination}", file=out)
    return EXIT_OK


def run_tool(command, input=None, timeout=None):
    """Runs `command`; a missing tool, or one that takes longer than
    `timeout` seconds, is a failed CompletedProcess."""
    try:
        return subprocess.run(command, input=input, capture_output=True, text=True, timeout=timeout)
    except FileNotFoundError:
        return subprocess.CompletedProcess(command, 127, "", f"{command[0]}: not found")
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(command, 124, "", f"{command[0]}: took over {timeout} seconds")


def _runner_url(runner_id=None):
    url = f"repos/{REPO}/actions/runners"
    return f"{url}/{runner_id}" if runner_id is not None else url


# What serve reads from GitHub to serve the release's own run alone
# (CAS-108). Only GETs; anything it can't have or read raises ApiError.

def _get(gh, path, missing=False):
    """GitHub's answer to GET `path`, as the owner, through gh; with
    `missing`, None for Not Found."""
    answer = gh(["gh", "api", "-X", "GET", path], None)
    if answer.returncode != 0:
        if missing and "HTTP 404" in answer.stderr:
            return None
        said = answer.stderr.strip() or f"gh exited {answer.returncode}"
        raise ApiError(f"GET {path} failed: {plain(said.encode())}")
    try:
        return json.loads(answer.stdout)
    except ValueError:
        raise ApiError(f"GET {path} gave no JSON") from None


def _is_id(value):
    return isinstance(value, int) and not isinstance(value, bool)


def _listed(gh, path, key):
    """The items, each with a numeric id, that GitHub lists under `key`
    at `path`: all of them, or ApiError for more than a page."""
    answer = _get(gh, path)
    items = answer.get(key) if isinstance(answer, dict) else None
    if not isinstance(items, list) or not _is_id(answer.get("total_count")):
        raise ApiError(f"GET {path} isn't a listing of {key}")
    if answer["total_count"] > len(items):
        raise ApiError(f"GitHub lists more {key} than one page ({MOST_LISTED}): serve can't check them all")
    if not all(isinstance(item, dict) and _is_id(item.get("id")) for item in items):
        raise ApiError(f"GET {path} lists one of {key} without its id")
    return items


def _runs(gh, status):
    return _listed(gh, f"repos/{REPO}/actions/runs?status={status}&per_page={MOST_LISTED}", "workflow_runs")


def _jobs(gh, run_id):
    """`run_id`'s jobs, the latest attempt's, each with its name,
    status, labels (its runs-on) and the runner it got, if any."""
    path = f"repos/{REPO}/actions/runs/{run_id}/jobs?filter=latest&per_page={MOST_LISTED}"
    jobs = _listed(gh, path, "jobs")
    for job in jobs:
        labels = job.get("labels")
        if (
            not isinstance(job.get("name"), str)
            or not isinstance(job.get("status"), str)
            or not isinstance(labels, list)
            or not all(isinstance(label, str) for label in labels)
            or not (job.get("runner_id") is None or _is_id(job.get("runner_id")))
            or not (job.get("runner_name") is None or isinstance(job.get("runner_name"), str))
        ):
            raise ApiError(f"GET {path} lists a job serve can't read")
    return jobs


def takes(labels):
    """Whether serve's runners could take a job whose runs-on asks for
    `labels`: a runner takes a job only if it has every label asked for,
    in any case. No label at all counts too."""
    return {label.lower() for label in labels} <= {label.lower() for label in LABELS}


def _word(value):
    """What GitHub gave, a run's branch say, quoted (shell_word)."""
    return shell_word(value) if isinstance(value, str) else "?"


def describe(run):
    """`run` as serve names it: its ID, event, branch or tag, and
    workflow, each quoted."""
    return (f"run {run['id']} ({_word(run.get('event'))}, branch or tag {_word(run.get('head_branch'))}, "
            f"workflow {_word(run.get('path'))})")


def _login(person):
    return person.get("login") if isinstance(person, dict) else None


def _not_owners(run):
    """Why `run` isn't the owner's own, or None: its code is this
    repository's (its head repository is the same), and the repository's
    owner started it, and any re-run."""
    places = [run.get(key) if isinstance(run.get(key), dict) else {} for key in ("repository", "head_repository")]
    names = [place.get("full_name") for place in places]
    ids = [place.get("id") for place in places]
    same = all(isinstance(name, str) and name.lower() == REPO.lower() for name in names)
    if not same:
        return f"its code comes from {_word(names[1])}, not {REPO}"
    # A repository renamed, or deleted and made again, can take the name.
    if not _is_id(ids[0]) or ids[0] != ids[1]:
        return f"its code comes from another repository named {REPO}, not this one"
    for key in ("actor", "triggering_actor"):
        login = _login(run.get(key))
        if not isinstance(login, str) or login.lower() != OWNER.lower():
            return f"{_word(login)} started it, not {OWNER}"
    return None


def _git_object(answer, path):
    """The type and SHA of what a ref or tag at `path` names."""
    found = answer.get("object") if isinstance(answer, dict) else None
    kind, sha = (found.get("type"), found.get("sha")) if isinstance(found, dict) else (None, None)
    if not isinstance(kind, str) or not isinstance(sha, str) or not COMMIT_SHA.fullmatch(sha):
        raise ApiError(f"GET {path} names no object serve can read")
    return kind, sha


def _tagged(gh, tag):
    """The commit tag `tag` names, through an annotated tag too; None if
    there is no such tag."""
    path = f"repos/{REPO}/git/ref/tags/{tag}"
    ref = _get(gh, path, missing=True)
    if ref is None:
        return None
    kind, sha = _git_object(ref, path)
    if ref.get("ref") != f"refs/tags/{tag}":
        raise ApiError(f"GET {path} gave another ref")
    if kind == "tag":
        path = f"repos/{REPO}/git/tags/{sha}"
        kind, sha = _git_object(_get(gh, path), path)
    return sha if kind == "commit" else None


def not_release(gh, run):
    """Why `run` isn't the release's own, or None if it is: a push of a
    v* tag (refs/tags/v*), from release.yml, and the owner's own
    (_not_owners). GitHub names a tag in head_branch without refs/tags/,
    as it names a branch: so the tag must be there, at the run's commit,
    and no branch may have its name. Only the admin may push v* tags."""
    if run.get("event") != "push":
        return f"it was started by {_word(run.get('event'))}, not by pushing a tag"
    if run.get("path") != RELEASE_WORKFLOW:
        return f"its workflow is {_word(run.get('path'))}, not {RELEASE_WORKFLOW}"
    why = _not_owners(run)
    if why is not None:
        return why
    tag, commit = run.get("head_branch"), run.get("head_sha")
    if not isinstance(tag, str) or not RELEASE_TAG.fullmatch(tag):
        return f"it ran for {_word(tag)}, not a release tag (v...)"
    if not isinstance(commit, str) or not COMMIT_SHA.fullmatch(commit):
        raise ApiError(f"GitHub names run {run['id']}'s commit as serve can't read")
    if _get(gh, f"repos/{REPO}/git/ref/heads/{tag}", missing=True) is not None:
        return f"a branch is named {tag} too, so it may have been a push to that branch"
    if _tagged(gh, tag) != commit:
        return f"tag {tag} isn't at the run's commit, so it may have been a push to a branch"
    return None


def refuse_open_runs(gh):
    """Before serve registers a runner: why it mustn't, or None. Of the
    runs GitHub hasn't finished, only the release's own (not_release)
    may have a job serve's runners would take (`takes`); and each other
    must be the owner's own (_not_owners), since a run from elsewhere,
    such as a fork's pull request, may start such a job once another
    ends, which no listing shows yet."""
    seen = set()
    for status in OPEN_STATUSES:
        for run in _runs(gh, status):
            if run["id"] in seen:
                continue
            seen.add(run["id"])
            takers = [job for job in _jobs(gh, run["id"]) if job["status"] != "completed" and takes(job["labels"])]
            elsewhere = _not_owners(run)
            if not takers and elsewhere is None:
                continue
            why = not_release(gh, run)
            if why is None:
                continue
            if takers:
                problem = (f"{describe(run)} has a job a release runner would take, "
                           f"{shell_word(takers[0]['name'])}, and isn't the release's own: {why}")
            else:
                problem = (f"{describe(run)} isn't the owner's own ({elsewhere}): a job it starts later "
                           "could ask for a release runner")
            return f"{problem}. Serve again once it has ended, or cancel it: gh run cancel {run['id']}"
    return None


class Mismatch(Exception):
    """A runner of serve's took a job that isn't the release's own, or
    one serve can't check; `runner_id` names it."""

    def __init__(self, message, runner_id):
        super().__init__(message)
        self.runner_id = runner_id


def _runner_job(gh, runner_id, name):
    """The job GitHub says runner `runner_id` (`name`) took, with its
    run; None if no open run's job names it, or not yet. A run whose job
    is under way is in progress: that is looked at first."""
    for status in reversed(OPEN_STATUSES):
        for run in _runs(gh, status):
            for job in _jobs(gh, run["id"]):
                if job["runner_id"] == runner_id or job["runner_name"] == name:
                    return job, run
    return None


class Watch:
    """What serve checks while root's `jobs` runs its runners (CAS-108):
    the job each takes must be the release's own (not_release). Each
    look lists the repository's runners, one GET; for a runner that has
    turned busy, it finds the job GitHub gave it and checks that job's
    run, a few GETs more. Once a runner's job checks out, it looks at
    that runner no more."""

    def __init__(self, gh, runners, say, clock=time.monotonic):
        self.gh = gh
        self.unchecked = dict(runners)
        self.say = say
        self.clock = clock
        self.busy_since = {}

    def look(self):
        """Raises Mismatch if a runner took a job that isn't the release's
        own, or one serve can't check; ApiError if GitHub's answer can't
        be had or read."""
        if not self.unchecked:
            return
        path = f"{_runner_url()}?per_page={MOST_LISTED}"
        listed = {runner["id"]: runner for runner in _listed(self.gh, path, "runners")}
        for runner_id, name in list(self.unchecked.items()):
            runner = listed.get(runner_id)
            # A just-in-time runner is gone once its job has ended.
            if runner is None:
                raise Mismatch(f"runner {runner_id} is gone from GitHub, and serve never saw which job it took",
                               runner_id)
            if not isinstance(runner.get("busy"), bool):
                raise ApiError(f"GET {path} doesn't say whether runner {runner_id} is busy")
            if runner["busy"]:
                self._check(runner_id, name)

    def _check(self, runner_id, name):
        found = _runner_job(self.gh, runner_id, name)
        if found is None:
            since = self.busy_since.setdefault(runner_id, self.clock())
            if self.clock() - since >= FIND_JOB:
                raise Mismatch(f"runner {runner_id} took a job, and GitHub named none in {FIND_JOB} seconds",
                               runner_id)
            return
        job, run = found
        taken = f"runner {runner_id} took job {shell_word(job['name'])} of"
        why = not_release(self.gh, run)
        if why is not None:
            raise Mismatch(f"{taken} {describe(run)}, which isn't the release's own: {why}", runner_id)
        del self.unchecked[runner_id]
        self.say(f"runner_session: {taken} the release's run {run['id']} ({shell_word(run['head_branch'])})")


def _watch(child, watch, sleep):
    """Looks (Watch.look) as soon as root's `jobs` starts, then every
    WATCH_POLL seconds while it runs, and once more after it ends.
    Returns why serve must stop the jobs, the runner concerned (or None)
    and whether they had ended already; or None. Ctrl-C reaches root
    too: then this returns None, and serve waits for root."""
    ended = False
    try:
        while not ended:
            ended = child.poll() is not None
            watch.look()
            if not ended:
                sleep(WATCH_POLL)
    except Mismatch as error:
        return str(error), error.runner_id, ended
    except ApiError as error:
        return f"couldn't check which jobs serve's runners took: {error}", None, ended
    except KeyboardInterrupt:
        pass
    return None


def serve(jobs, gh, spawn, out, paths=DEFAULT_PATHS, sleep=time.sleep, clock=time.monotonic):
    """As the owner: one just-in-time runner per job from GitHub through
    `gh`, once no open run but the release's own could take one
    (refuse_open_runs), handed to `jobs` as root through `spawn`, which
    runs root's installed copy, never the checkout (JobsChild). While
    root runs them, checks that each takes a job of the release's own
    run, and stops them if not (Watch). Then removes the runners.
    Returns the exit status."""

    def say(text):
        with contextlib.suppress(OSError):
            print(text, file=out, flush=True)

    # Root's folder is closed to the owner: root checks the archive in it.
    if not paths.support.is_dir():
        say(f"runner_session: there is no {paths.support}: set it up as docs/RUNNER.md says")
        return EXIT_FAILED

    # Before any runner exists: a run that isn't the release's own could
    # take it (CAS-108).
    try:
        refusal = refuse_open_runs(gh)
    except ApiError as error:
        refusal = f"couldn't check GitHub's open runs: {error}"
    if refusal is not None:
        say(f"runner_session: registered no runner: {refusal} (docs/RUNNER.md, Running it for a release)")
        return EXIT_FAILED

    stamp = time.strftime("%Y%m%d-%H%M%S")
    runners, configs = {}, []
    # The runner whose job serve found isn't the release's own.
    culprit = None
    try:
        for number in range(1, jobs + 1):
            body = {
                "name": f"sashwire-release-{stamp}-{number}",
                "runner_group_id": RUNNER_GROUP_ID,
                "labels": list(LABELS),
                "work_folder": WORK_FOLDER,
            }
            command = ["gh", "api", "-X", "POST", _runner_url() + "/generate-jitconfig", "--input", "-"]
            answer = gh(command, json.dumps(body))
            if answer.returncode != 0:
                say(f"runner_session: GitHub gave no runner: {answer.stderr.strip()}")
                return EXIT_FAILED
            found = json.loads(answer.stdout)
            runner_id = int(found["runner"]["id"])
            runners[runner_id] = body["name"]
            # GitHub's docs don't say whether it adds the default labels;
            # with them, the runner could take another job.
            given = sorted(label["name"] for label in found["runner"]["labels"])
            if {name.lower() for name in given} != {name.lower() for name in LABELS}:
                say(f"runner_session: GitHub gave runner {runner_id} the labels {', '.join(given)}, "
                    f"not just {', '.join(LABELS)}: another job could take it; nothing started")
                return EXIT_FAILED
            configs.append(found["encoded_jit_config"])
        say(f"runner_session: {jobs} runner(s) ready; starting them one at a time as {RUNNER_USER} (sudo)")
        jobs_command = [SUDO, PYTHON, "-I", "-S", str(INSTALLED_SCRIPT), "jobs"]
        # A blank line ends the configs; root's input stays open while
        # serve watches, and closing it stops the jobs (JobsChild).
        child = spawn(jobs_command, "".join(config + "\n" for config in configs) + "\n")
        try:
            stop = _watch(child, Watch(gh, runners, say, clock), sleep)
            if stop is not None:
                problem, culprit, ended = stop
                if ended:
                    say(f"runner_session: {problem}. The jobs had ended by then, so nothing was left to stop: "
                        "see what it did in the repository's Actions runs (docs/SECURITY-MODEL.md, "
                        "Known limit 16)")
                else:
                    say(f"runner_session: {problem}; stopping the jobs: root boots the runner's daemon out "
                        f"within a second or so, deletes its folder and starts no other job. The job ran for "
                        f"those seconds as {RUNNER_USER} (docs/SECURITY-MODEL.md, Known limit 16)")
        finally:
            child.stop()
            code = child.wait()
        if stop is not None:
            return EXIT_FAILED
        return EXIT_OK if code == 0 else EXIT_FAILED
    finally:
        removed = 0
        for runner_id in runners:
            answer = gh(["gh", "api", "-X", "DELETE", _runner_url(runner_id)], None)
            if answer.returncode == 0 and runner_id == culprit:
                say(f"runner_session: removed runner {runner_id}, which took that job")
            elif answer.returncode == 0:
                removed += 1
            elif "HTTP 404" not in answer.stderr:
                say(f"runner_session: couldn't remove runner {runner_id}; remove it in the repository's "
                    "Settings, Actions, Runners")
        if removed:
            say(f"runner_session: removed {removed} runner no job took" if removed == 1
                else f"runner_session: removed {removed} runners no job took")


class JobsChild:
    """Root's `jobs`, through sudo, as serve starts it, with its output
    on serve's. It gets the configs on its input, then a blank line; the
    input stays open while serve watches. Closing it (stop) stops the
    job under way, within root's next look (follow, each second), and
    starts no other. Not a signal: sudo runs as root, and the owner's
    process may not signal it."""

    def __init__(self, command, text, popen=subprocess.Popen):
        self.child = popen(command, stdin=subprocess.PIPE, text=True)
        try:
            self.child.stdin.write(text)
            self.child.stdin.flush()
        except BrokenPipeError:
            pass

    def poll(self):
        return self.child.poll()

    def stop(self):
        with contextlib.suppress(OSError):
            self.child.stdin.close()

    def wait(self):
        """Its exit status, once it ends. Ctrl-C reaches it too: this
        waits for it to clean up."""
        while True:
            try:
                return self.child.wait()
            except KeyboardInterrupt:
                continue


def _gh(command, text):
    """`command`, a gh call, which fails (124) after GH_TIMEOUT seconds:
    the checks before any runner exists and while root runs the jobs,
    the POST for each runner and the DELETEs."""
    return run_tool(command, input=text, timeout=GH_TIMEOUT)


def _interrupted(signum, frame):
    raise KeyboardInterrupt


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="runner_session.py",
        description="Runs the release runner, or its check, as sashwire-runner in a session of its own.",
    )
    commands = parser.add_subparsers(dest="command", required=True)
    served = commands.add_parser("serve", help="as the owner: serve the next jobs, one runner each")
    served.add_argument(
        "--jobs", type=int, default=DEFAULT_JOBS, help="how many jobs (default 2: build, release)"
    )
    commands.add_parser("jobs", help="as root, from serve: run the runners whose configs come on stdin")
    checked = commands.add_parser("check", help="as root: run check_runner_user.py in the runner's session")
    checked.add_argument("owner_home", help="the owner's home folder, such as /Users/owner")
    worked = commands.add_parser("work", help="as root: list, copy or delete CI's release work folders")
    actions = worked.add_subparsers(dest="action", required=True)
    actions.add_parser("list", help="list them")
    copied = actions.add_parser("copy", help="copy one's files to OWNER_HOME/.sashwire-release-work/NAME")
    copied.add_argument("name")
    copied.add_argument("owner_home", help="the owner's home folder, such as /Users/owner")
    deleted = actions.add_parser("delete", help="delete them")
    deleted.add_argument("names", nargs="+")
    commands.add_parser(
        "clear", help="as root: remove what keeps a job from starting: services, processes, files"
    )
    args = parser.parse_args(argv)

    # Every command, serve too, which hands sudo a script: a copy CI's
    # jobs could change would get root.
    try:
        require_installed(__file__)
        if args.command == "check":
            require_installed(CHECK_SCRIPT)
    except (SessionError, OSError) as error:
        print(f"runner_session: {error}", file=sys.stderr)
        return EXIT_FAILED

    if args.command == "serve":
        if os.geteuid() == 0:
            parser.error("run serve as yourself, not with sudo: it asks GitHub as you")
        if not 1 <= args.jobs <= MOST_JOBS:
            parser.error(f"--jobs takes 1 to {MOST_JOBS}")
        return serve(args.jobs, _gh, JobsChild, sys.stdout)

    if os.geteuid() != 0:
        parser.error(f"{args.command} runs as root: sudo {PYTHON} -I -S {sys.argv[0]} {args.command} ...")
    signal.signal(signal.SIGTERM, _interrupted)
    signal.signal(signal.SIGHUP, _interrupted)
    try:
        # jobs runs while serve watches with its input open.
        halted = (lambda: serve_stopped(sys.stdin)) if args.command == "jobs" else None
        session = Session(run_tool, halted=halted)
        if args.command == "check":
            if not os.path.isabs(args.owner_home) or not os.path.isdir(args.owner_home):
                parser.error(f"{args.owner_home} isn't the absolute path of a folder")
            return session.check(args.owner_home)
        if args.command == "work":
            if args.action == "copy":
                if not os.path.isabs(args.owner_home) or not os.path.isdir(args.owner_home):
                    parser.error(f"{args.owner_home} isn't the absolute path of a folder")
                arguments = [args.name, args.owner_home]
            else:
                arguments = getattr(args, "names", [])
            return work(args.action, arguments, session.account, spawn_as, sys.stdout)
        if args.command == "clear":
            session.clear()
            return EXIT_OK
        session.run_jobs(read_configs(sys.stdin))
        return EXIT_OK
    except SessionError as error:
        print(f"runner_session: {error}", file=sys.stderr)
        return EXIT_FAILED
    except KeyboardInterrupt:
        if args.command in ("work", "clear"):
            print("runner_session: interrupted", file=sys.stderr)
        else:
            text = "runner_session: interrupted; the daemon is booted out and its folder deleted"
            print(text, file=sys.stderr)
        return EXIT_INTERRUPTED


if __name__ == "__main__":
    sys.exit(main())
