"""Tests for scripts/runner_session.py. Run:
python3 -I -m unittest discover -s scripts -p 'test_runner_session.py'

Every privileged tool is a stand-in here: nothing runs sudo, launchctl,
pkill or gh, and no process is signalled. Folders, the runner archive
and the LaunchDaemon's plist are made in a temporary folder.
"""

import contextlib
import hashlib
import inspect
import io
import json
import os
import plistlib
import re
import resource
import signal
import site
import stat
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import unittest
from pathlib import Path

import check_runner_user
import runner_session as session
import test_release_workflow as workflow
import test_runner_python

DOCS = Path(__file__).resolve().parent.parent / "docs"
# The made-up runner account.
ACCOUNT = session.Account(uid=503, gid=20, home=session.RUNNER_HOME)
PID = "4242"
CONFIG = "eyJzYXNod2lyZSI6ICJhIG1hZGUtdXAgaml0IGNvbmZpZyJ9"
HELD = {signal.SIGINT, signal.SIGTERM, signal.SIGHUP}


# The runner user's temporary and cache folders, as getconf names them.
TEMP_FOLDER = "/var/folders/ab/cd0123/T/"
CACHE_FOLDER = "/var/folders/ab/cd0123/C/"
# The Python running these tests, resolved, for the children they start.
PYTHON_HERE = os.path.realpath(sys.executable)
# Where services in a user's launchd domain come from, on a Mac.
SYSTEM_AGENT = "/System/Library/LaunchAgents/com.apple.cfprefsd.xpc.agent.plist"
FRAMEWORK_SERVICE = (
    "/System/Library/Frameworks/MediaAccessibility.framework/Versions/A/XPCServices/"
    "com.apple.accessibility.mediaaccessibilityd.xpc"
)
# What mount lists on a Mac with nothing of the runner user's mounted.
SYSTEM_MOUNTS = (
    "/dev/disk3s1s1 on / (apfs, sealed, local, read-only, journaled)\n"
    "/dev/disk3s5 on /System/Volumes/Data (apfs, local, journaled, nobrowse, protect)\n"
    "map auto_home on /System/Volumes/Data/home (autofs, automounted, nobrowse)\n"
)
# Names a job could choose, which mean something to a shell.
HOSTILE_NAMES = ("a ~", "x;sudo${IFS}id", "a\nb", "it's", "$(id)", "caf\u00e9", "back\\slash", "*", "-rf")
XCODE_SERVICE = (
    "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/XPCServices/"
    "SimulatorTrampoline.xpc"
)


def done(stdout="", returncode=0, stderr=""):
    return subprocess.CompletedProcess([], returncode, stdout, stderr)


class FakeChild:
    """A finished child process, as subprocess.Popen gives one."""

    def __init__(self, returncode=0, stdout=b"", stderr=b""):
        self.returncode = returncode
        self.output = (stdout, stderr)

    def communicate(self, input=None, timeout=None):
        return self.output

    def kill(self):
        pass


class HungChild(FakeChild):
    """A child that never ends by itself, until killed."""

    def __init__(self):
        super().__init__()
        self.waited = []
        self.killed = False

    def communicate(self, input=None, timeout=None):
        if self.killed:
            return self.output
        self.waited.append(timeout)
        raise subprocess.TimeoutExpired("child", timeout)

    def kill(self):
        self.killed = True


def child_name(code):
    names = {session.USER_FOLDERS: "user folders", session.EMPTY_HOME: "empty home"}
    return names.get(code, "other")


class FakeRoot:
    """Stands in for the tools runner_session runs as root, on a Mac where
    each works: records each command and the signals blocked as it ran.
    The runner's daemon "runs" for `alive` checks, writing `output` to
    its log first; pgrep finds `left` processes, each pkill ending one,
    or never ending if `stuck`."""

    def __init__(self, paths, alive=2, output=b"Listening for Jobs\n", left=0):
        self.paths = paths
        self.commands = []
        self.masks = []
        self.alive = alive
        self.output = output
        self.left = left
        self.stuck = False
        self.crontab = False
        self.answers = {}
        # The runner user's launchd domain: each service's label and the
        # file it came from (None: none). Booting the domain out empties
        # it, unless `bootout_keeps`; `loaded` holds each plist
        # bootstrapped into it.
        self.domain = {}
        self.bootout_keeps = False
        self.loaded = []
        # Whether the runner's LaunchDaemon is loaded: a job or the check
        # is under way.
        self.daemon = False
        # What each child prints, by name (child_name), and how it exits.
        self.children = {
            "user folders": FakeChild(stdout=f"{TEMP_FOLDER}\n{CACHE_FOLDER}\n".encode()),
        }

    @staticmethod
    def key(command):
        program = Path(command[0]).name
        if program == "child":
            return f"child {command[1]}"
        return f"{program} {command[1]}" if program == "launchctl" else program

    def child(self, account, code, arguments, stdin=None, stdout=None):
        """Stands in for session.spawn_as: records the child as
        ["child", its name, the UID it runs as, its arguments...]."""
        name = child_name(code)
        self.commands.append(["child", name, str(account.uid), *[str(word) for word in arguments]])
        self.masks.append(signal.pthread_sigmask(signal.SIG_BLOCK, []))
        return self.children.get(name, FakeChild())

    def __call__(self, command, input=None, timeout=None):
        command = [str(word) for word in command]
        self.commands.append(command)
        self.masks.append(signal.pthread_sigmask(signal.SIG_BLOCK, []))
        key = self.key(command)
        if key in self.answers:
            answer = self.answers[key]
            if isinstance(answer, BaseException):
                raise answer
            return answer
        launchd = ("launchctl bootout", "launchctl bootstrap", "launchctl print")
        if key in launchd and command[2].startswith("user/"):
            return self.launchd(command[1], command[2], command[3:])
        if key == "launchctl print" and command[2] == f"system/{session.LABEL}":
            missing = f'Could not find service "{session.LABEL}" in domain for system'
            return done() if self.daemon else done(returncode=113, stderr=missing)
        if key == "pgrep":
            return done(f"{PID}\n" * self.left, 0 if self.left else 1)
        if key == "pkill":
            if self.left and not self.stuck:
                self.left -= 1
            return done()
        if key == "crontab":
            return done("* * * * * true\n" if self.crontab else "", 0 if self.crontab else 1)
        if key == "launchctl kickstart":
            log = self.paths.runner / session.LOG_NAME
            log.write_bytes(self.output)
            return done(f"{PID}\n")
        if key == "ps":
            if self.alive:
                self.alive -= 1
                return done(f"{PID}\n")
            return done(returncode=1)
        if key == "tar":
            return subprocess.run(command, capture_output=True, text=True, timeout=60)
        if key == "mount":
            return done(SYSTEM_MOUNTS)
        return done()

    def launchd(self, verb, target, rest):
        """launchctl's answers for the runner user's domain (user/503) or
        a service in it (user/503/LABEL)."""
        label = target.split("/", 2)[2] if target.count("/") >= 2 else None
        if verb == "bootout":
            if label is not None:
                self.domain.pop(label, None)
            elif not self.bootout_keeps:
                self.domain.clear()
            return done()
        if verb == "bootstrap":
            with open(rest[0], "rb") as file:
                agent = plistlib.load(file)
            self.loaded.append(agent)
            self.domain[agent["Label"]] = rest[0]
            return done()
        if label is not None:
            if label not in self.domain:
                missing = f'Could not find service "{label}" in domain for user: 503'
                return done(returncode=113, stderr=missing)
            path = self.domain[label]
            lines = [f"{target} = {{", "\tactive count = 0", *([f"\tpath = {path}"] if path else []),
                     "\ttype = LaunchAgent", "}"]
            return done("\n".join(lines) + "\n")
        if not self.domain:
            return done(returncode=113, stderr="Could not find domain for user: 503")
        services = [f"\t\t       0      - \t{name}" for name in self.domain]
        lines = [f"{target} = {{", "\ttype = user", "\tservices = {", *services, "\t}", "}"]
        return done("\n".join(lines) + "\n")

    def ran(self, key):
        return [command for command in self.commands if self.key(command) == key]

    def keys(self):
        return [self.key(command) for command in self.commands]


class Folder(unittest.TestCase):
    """A made-up /opt/sashwire-runner, with a runner archive whose
    SHA-256 the module expects for the length of the test."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        support = self.root / "opt-sashwire-runner"
        support.mkdir(mode=0o755)
        self.paths = session.Paths(
            support=support,
            archive=support / session.RUNNER_ARCHIVE,
            runner=support / "runner",
            plist=self.root / f"{session.LABEL}.plist",
        )
        self.make_archive()
        self.chowned = []
        self.out = io.StringIO()
        self.slept = []
        # A made-up /usr/lib/cron/jobs.
        self.at_jobs = self.root / "at-jobs"
        self.at_jobs.mkdir()

    def make_archive(self, files=None):
        if files is None:
            files = {"bin/Runner.Listener": 0o755, "run.sh": 0o775, "config.sh": 0o755}
        staging = self.root / "staging"
        staging.mkdir(exist_ok=True)
        for name, mode in files.items():
            path = staging / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("#!/bin/sh\n", encoding="utf-8")
            path.chmod(mode)
        with tarfile.open(self.paths.archive, "w:gz") as archive:
            for name in files:
                archive.add(staging / name, arcname=f"./{name}")
        self.paths.archive.chmod(0o644)
        digest = hashlib.sha256(self.paths.archive.read_bytes()).hexdigest()
        original = session.RUNNER_SHA256
        session.RUNNER_SHA256 = digest
        self.addCleanup(setattr, session, "RUNNER_SHA256", original)

    def session(self, tools, account=ACCOUNT, spawn=None, halted=None):
        return session.Session(
            tools,
            paths=self.paths,
            account=account,
            out=self.out,
            sleep=self.slept.append,
            chown=lambda path, uid, gid: self.chowned.append((Path(path).name, uid, gid)),
            root_uid=os.getuid(),
            check_script=Path(check_runner_user.__file__),
            spawn=spawn or tools.child,
            at_jobs=self.at_jobs,
            lstat=made_up_lstat,
            halted=halted,
        )


def made_up_lstat(path):
    """A made-up lstat, for the files launchd services come from: what
    is in the runner's home is the runner's; /private/tmp is open to
    all; a path naming "missing" isn't there; the rest is root's (this
    user, as Folder's sessions take root's UID), a .plist a file mode
    644 and anything else a folder mode 755."""
    path = str(path)
    if "missing" in path:
        raise FileNotFoundError(path)
    if path == "/private/tmp":
        return type("Info", (), {"st_uid": os.getuid(), "st_mode": stat.S_IFDIR | 0o1777})
    runners = path == session.RUNNER_HOME or path.startswith(session.RUNNER_HOME + "/")
    uid = ACCOUNT.uid if runners else os.getuid()
    mode = stat.S_IFREG | 0o644 if path.endswith(".plist") else stat.S_IFDIR | 0o755
    return type("Info", (), {"st_uid": uid, "st_mode": mode})


class AccountTests(unittest.TestCase):
    def test_takes_the_runner_user_with_its_home(self):
        entry = type("Entry", (), {"pw_uid": 503, "pw_gid": 20, "pw_dir": session.RUNNER_HOME})

        found = session.runner_account(lambda name: entry)

        self.assertEqual(found, ACCOUNT)

    def test_refuses_a_missing_user_another_home_or_a_system_uid(self):
        cases = {
            "missing": KeyError("sashwire-runner"),
            "another home": type("Entry", (), {"pw_uid": 503, "pw_gid": 20, "pw_dir": "/var/empty"}),
            "system uid": type("Entry", (), {"pw_uid": 0, "pw_gid": 0, "pw_dir": session.RUNNER_HOME}),
        }
        for case, entry in cases.items():
            with self.subTest(case=case):

                def lookup(name, entry=entry):
                    if isinstance(entry, BaseException):
                        raise entry
                    return entry

                with self.assertRaises(session.SessionError):
                    session.runner_account(lookup)


class DaemonTests(Folder):
    def test_runs_as_the_runner_user_in_a_session_of_its_own_and_never_by_itself(self):
        daemon = session.daemon(self.paths, "job")

        self.assertEqual(daemon["Label"], session.LABEL)
        self.assertEqual(daemon["UserName"], session.RUNNER_USER)
        self.assertIs(daemon["SessionCreate"], True)
        self.assertIs(daemon["RunAtLoad"], False)
        self.assertIs(daemon["KeepAlive"], False)
        self.assertIs(daemon["AbandonProcessGroup"], False)
        self.assertEqual(daemon["WorkingDirectory"], str(self.paths.runner))
        expected = {
            "HOME": session.RUNNER_HOME,
            "USER": session.RUNNER_USER,
            "LOGNAME": session.RUNNER_USER,
            "LANG": session.LANG,
            "PATH": session.RUNNER_PATH,
        }
        self.assertEqual(daemon["EnvironmentVariables"], expected)
        self.assertEqual(daemon["ProgramArguments"][:3], ["/bin/sh", "-c", session.WRAPPER])

    def test_the_check_runs_in_the_same_daemon_as_the_runner(self):
        # So its signing result is the one a job would get.
        job = session.daemon(self.paths, "job")
        check = session.daemon(self.paths, "check", "/Users/owner")

        runner, python = str(self.paths.runner), session.INTERPRETER
        self.assertEqual(job["ProgramArguments"][3:], ["runner-session", runner, "job", python])
        self.assertEqual(
            check["ProgramArguments"][3:], ["runner-session", runner, "check", python, "/Users/owner"]
        )
        job.pop("ProgramArguments")
        check.pop("ProgramArguments")
        self.assertEqual(job, check)

    def test_holds_no_secret(self):
        session.write_plist(self.paths, session.daemon(self.paths, "job"))

        data = self.paths.plist.read_bytes()
        self.assertNotIn(CONFIG.encode(), data)
        self.assertEqual(stat.S_IMODE(self.paths.plist.stat().st_mode), 0o644)
        self.assertEqual(plistlib.loads(data)["Label"], session.LABEL)


@unittest.skipUnless(Path("/usr/bin/getconf").exists(), "needs macOS's getconf")
class WrapperTests(Folder):
    """Runs the daemon's script as launchd would, with a stand-in
    Runner.Listener and check script that report what they were given."""

    def test_a_job_reads_and_deletes_its_config_then_runs_the_listener(self):
        listener = self.paths.runner / "bin" / "Runner.Listener"
        listener.parent.mkdir(parents=True)
        listener.write_text(
            "#!/bin/sh\n"
            'printf "args=%s\\n" "$*"\n'
            'printf "config=%s\\n" "$ACTIONS_RUNNER_INPUT_JITCONFIG"\n'
            'printf "tmpdir=%s\\n" "$TMPDIR"\n'
            '[ -e .jitconfig ] && echo "config file left" || echo "config file gone"\n',
            encoding="utf-8",
        )
        listener.chmod(0o755)
        (self.paths.runner / session.CONFIG_NAME).write_text(CONFIG + "\n", encoding="ascii")

        result = self.run_wrapper_in_place("job")

        log = (self.paths.runner / session.LOG_NAME).read_text(encoding="utf-8")
        self.assertEqual(result.returncode, 0, result.stderr + log)
        self.assertIn("args=run\n", log)
        self.assertIn(f"config={CONFIG}\n", log)
        self.assertIn("config file gone", log)
        own = subprocess.run(["/usr/bin/getconf", "DARWIN_USER_TEMP_DIR"], capture_output=True, text=True)
        self.assertIn(f"tmpdir={own.stdout.strip()}\n", log)

    def run_wrapper_in_place(self, mode, *extra, **options):
        daemon = session.daemon(self.paths, mode, *extra, **options)
        env = {**daemon["EnvironmentVariables"], "HOME": str(self.root)}
        return subprocess.run(
            daemon["ProgramArguments"],
            env=env,
            capture_output=True,
            text=True,
            timeout=60,
        )

    def test_the_check_runs_isolated_with_the_owners_home(self):
        self.paths.runner.mkdir()
        (self.paths.runner / session.CHECK_NAME).write_text(
            "import sys\nprint('check', sys.argv[1:], sys.flags.isolated)\n", encoding="utf-8"
        )

        result = self.run_wrapper_in_place("check", "/Users/owner")

        log = (self.paths.runner / session.LOG_NAME).read_text(encoding="utf-8")
        self.assertEqual(result.returncode, 0, result.stderr + log)
        self.assertIn("check ['/Users/owner'] 1", log)

    def test_the_check_runs_the_python_root_runs_never_usr_bin_python3(self):
        # /usr/bin/python3 is an xcrun shim: it picks the Python to run
        # from the runner user's own cache, which a job can write.
        self.paths.runner.mkdir()
        stand_in = self.root / "python"
        stand_in.write_text("#!/bin/sh\nprintf 'stand-in %s\\n' \"$*\"\n", encoding="utf-8")
        stand_in.chmod(0o755)

        result = self.run_wrapper_in_place("check", "/Users/owner", interpreter=str(stand_in))

        log = (self.paths.runner / session.LOG_NAME).read_text(encoding="utf-8")
        self.assertEqual(result.returncode, 0, result.stderr + log)
        self.assertEqual(log, f"stand-in -I -S ./{session.CHECK_NAME} /Users/owner\n")
        self.assertNotIn("/usr/bin/python3", session.WRAPPER)

    def test_a_job_without_its_config_starts_nothing(self):
        self.paths.runner.mkdir()

        result = self.run_wrapper_in_place("job")

        self.assertNotEqual(result.returncode, 0)


class StopProcessesTests(Folder):
    def test_first_boots_out_the_runner_users_launchd_domain(self):
        # A job may load a LaunchAgent there whose timer fires later than
        # SETTLE; the domain goes, and the agent with it.
        tools = FakeRoot(self.paths)

        self.session(tools).stop_processes()

        self.assertEqual(tools.commands[0], ["/bin/launchctl", "bootout", "user/503"])

    def test_finds_none_then_waits_out_launchds_restart_delay(self):
        tools = FakeRoot(self.paths)

        self.session(tools).stop_processes()

        self.assertEqual(tools.ran("pgrep"), [["/usr/bin/pgrep", "-U", "503"]] * 2)
        self.assertEqual(tools.ran("pkill"), [])
        self.assertIn(session.SETTLE, self.slept)

    def test_kills_every_process_of_the_runner_user(self):
        tools = FakeRoot(self.paths, left=2)

        self.session(tools).stop_processes()

        self.assertEqual(tools.ran("pkill"), [["/usr/bin/pkill", "-KILL", "-U", "503"]] * 2)

    def test_refuses_to_go_on_while_one_keeps_coming_back(self):
        tools = FakeRoot(self.paths, left=1)
        tools.stuck = True

        with self.assertRaises(session.SessionError) as raised:
            self.session(tools).stop_processes()

        self.assertIn("keeps", str(raised.exception))

    def test_refuses_a_service_from_a_file_a_job_could_change_whatever_its_label(self):
        # The bootout may fail, or leave an agent a job loaded, whose
        # timer could fire during release; a label proves nothing.
        cases = {
            "a person's label": (
                "org.example.left-behind", f"{session.RUNNER_HOME}/Library/LaunchAgents/a.plist"
            ),
            "Apple's label, the runner's file": (
                "com.apple.lookalike", f"{session.RUNNER_HOME}/Library/LaunchAgents/com.apple.lookalike.plist"
            ),
            "a file in /private/tmp": ("com.apple.tmp", "/private/tmp/agent.plist"),
            "no file": ("com.apple.submitted", None),
            "a file no longer there": ("com.apple.gone", "/Library/LaunchAgents/missing.plist"),
            "a path that climbs": (
                "com.apple.climbs", "/System/Library/LaunchAgents/../../../private/tmp/a.plist"
            ),
            "a relative path": ("com.apple.relative", "Library/LaunchAgents/a.plist"),
            "a label with a slash": ("com.apple.a/b", SYSTEM_AGENT),
        }
        for case, (label, path) in cases.items():
            with self.subTest(case=case):
                tools = FakeRoot(self.paths)
                tools.domain = {"com.apple.cfprefsd.xpc.agent": SYSTEM_AGENT, label: path}
                tools.bootout_keeps = True

                with self.assertRaises(session.SessionError) as raised:
                    self.session(tools).stop_processes()

                self.assertIn(label, str(raised.exception))
                self.assertNotIn("com.apple.cfprefsd", str(raised.exception))
                self.assertEqual(tools.ran("pkill"), [])

    def test_refuses_what_is_left_when_the_bootout_fails(self):
        tools = FakeRoot(self.paths)
        tools.domain = {"org.example.left-behind": f"{session.RUNNER_HOME}/Library/LaunchAgents/a.plist"}
        failed = done(returncode=5, stderr="Boot-out failed: 5: Input/output error")
        tools.answers["launchctl bootout"] = failed

        with self.assertRaises(session.SessionError) as raised:
            self.session(tools).stop_processes()

        self.assertIn("org.example.left-behind", str(raised.exception))
        self.assertEqual(tools.ran("pkill"), [])

    def test_goes_on_when_the_domain_is_gone_or_holds_only_services_root_alone_can_change(self):
        # Apple's own user services include XPC services in frameworks,
        # and Xcode's simulator trampoline, outside /System's agents.
        cases = {
            "gone": {},
            "root's alone": {
                "com.apple.cfprefsd.xpc.agent": SYSTEM_AGENT,
                "com.apple.accessibility.mediaaccessibilityd": FRAMEWORK_SERVICE,
                "com.apple.CoreSimulator.SimulatorTrampoline": XCODE_SERVICE,
            },
        }
        for case, domain in cases.items():
            with self.subTest(case=case):
                tools = FakeRoot(self.paths)
                tools.domain = dict(domain)
                tools.bootout_keeps = True

                self.session(tools).stop_processes()

                self.assertEqual(tools.keys()[:2], ["launchctl bootout", "launchctl print"])
                for label in domain:
                    self.assertIn(["/bin/launchctl", "print", f"user/503/{label}"], tools.commands)

    def test_refuses_a_listing_it_cant_read(self):
        listings = {
            "no services block": "user/503 = {\n\ttype = user\n}\n",
            "never closed": "user/503 = {\n\tservices = {\n\t\t       0      - \tcom.apple.x\n",
            "a line it doesn't know": "user/503 = {\n\tservices = {\n\t\tcom.apple.x\n\t}\n}\n",
            "not launchctl's": "something else\n",
        }
        for case, listing in listings.items():
            with self.subTest(case=case):
                tools = FakeRoot(self.paths)
                tools.answers["launchctl print"] = done(listing)

                with self.assertRaises(session.SessionError) as raised:
                    self.session(tools).stop_processes()

                self.assertIn("launchctl print user/503", str(raised.exception))
                self.assertEqual(tools.ran("pkill"), [])

    def test_refuses_a_runner_user_with_an_at_job(self):
        # Like a crontab, an at job could start a process between jobs;
        # atrun runs each as the user owning its file.
        account = session.Account(uid=os.getuid(), gid=os.getgid(), home=session.RUNNER_HOME)
        tools = FakeRoot(self.paths)
        self.session(tools, account).refuse_scheduled_work()
        (self.at_jobs / "a0001201a2b3c4").write_text("#!/bin/sh\ntrue\n", encoding="utf-8")

        with self.assertRaises(session.SessionError) as raised:
            self.session(tools, account).refuse_scheduled_work()

        self.assertIn("at job", str(raised.exception))
        other = session.Account(uid=os.getuid() + 1, gid=os.getgid(), home=session.RUNNER_HOME)
        self.session(tools, other).refuse_scheduled_work()

    def test_refuses_a_runner_user_with_a_crontab(self):
        tools = FakeRoot(self.paths)
        tools.crontab = True

        with self.assertRaises(session.SessionError) as raised:
            self.session(tools).refuse_scheduled_work()

        self.assertIn("crontab -r -u sashwire-runner", str(raised.exception))
        self.assertEqual(tools.ran("crontab"), [["/usr/bin/crontab", "-l", "-u", session.RUNNER_USER]])


class PrepareTests(Folder):
    def test_closes_roots_folder_to_all_but_the_runner_user_who_may_only_pass(self):
        # The runner folder is open to all (sticky), and the runner writes
        # its credentials and checkout there: no one else may reach it.
        for mode in ("job", "check"):
            with self.subTest(mode=mode):
                self.paths.support.chmod(0o755)
                tools = FakeRoot(self.paths)

                self.session(tools).prepare(mode, CONFIG)

                self.assertEqual(stat.S_IMODE(self.paths.support.stat().st_mode), 0o700)
                support = str(self.paths.support)
                expected = [
                    ["/bin/chmod", "-N", support],
                    ["/bin/chmod", "+a", f"user:{session.RUNNER_USER} allow search", support],
                ]
                self.assertEqual(tools.ran("chmod"), expected)

    def test_unpacks_a_fresh_runner_only_its_files_writable_by_the_runner_user(self):
        stale = self.paths.runner / "_work" / "left-by-the-last-job"
        stale.parent.mkdir(parents=True)
        stale.write_text("x", encoding="utf-8")
        tools = FakeRoot(self.paths)

        self.session(tools).prepare("job", CONFIG)

        runner = self.paths.runner
        self.assertFalse(stale.exists())
        self.assertEqual(stat.S_IMODE(runner.stat().st_mode), 0o1777)
        for path in [runner / "run.sh", runner / "bin", runner / "bin" / "Runner.Listener"]:
            with self.subTest(path=path.name):
                self.assertFalse(stat.S_IMODE(path.stat().st_mode) & 0o022, oct(path.stat().st_mode))
        self.assertEqual((runner / ".env").read_text(encoding="utf-8"), f"LANG={session.LANG}\n")
        self.assertEqual((runner / ".path").read_text(encoding="utf-8"), session.RUNNER_PATH + "\n")
        config = runner / session.CONFIG_NAME
        self.assertEqual(config.read_text(encoding="ascii"), CONFIG + "\n")
        self.assertEqual(stat.S_IMODE(config.stat().st_mode), 0o400)
        self.assertEqual(self.chowned, [(session.CONFIG_NAME, ACCOUNT.uid, ACCOUNT.gid)])
        unpack = ["/usr/bin/tar", "-xzf", str(self.paths.archive), "-C", str(runner), "--no-same-owner"]
        self.assertEqual(tools.ran("tar"), [unpack])

    def test_refuses_an_archive_that_isnt_the_pinned_one(self):
        self.paths.archive.write_bytes(b"not the runner")
        tools = FakeRoot(self.paths)

        with self.assertRaises(session.SessionError) as raised:
            self.session(tools).prepare("job", CONFIG)

        self.assertIn("SHA-256", str(raised.exception))
        self.assertEqual(tools.ran("tar"), [])

    def test_refuses_an_archive_or_folder_others_may_change(self):
        for path in (self.paths.archive, self.paths.support):
            with self.subTest(path=path.name):
                mode = path.stat().st_mode
                path.chmod(stat.S_IMODE(mode) | 0o002)
                tools = FakeRoot(self.paths)

                with self.assertRaises(session.SessionError) as raised:
                    self.session(tools).prepare("job", CONFIG)

                self.assertIn("root", str(raised.exception))
                path.chmod(stat.S_IMODE(mode))

    def test_the_check_gets_its_script_and_no_runner(self):
        tools = FakeRoot(self.paths)

        self.session(tools).prepare("check")

        copied = self.paths.runner / session.CHECK_NAME
        self.assertEqual(copied.read_bytes(), Path(check_runner_user.__file__).read_bytes())
        self.assertEqual(stat.S_IMODE(copied.stat().st_mode), 0o644)
        self.assertEqual(tools.ran("tar"), [])
        self.assertFalse((self.paths.runner / session.CONFIG_NAME).exists())


class RunOneTests(Folder):
    def test_starts_the_daemon_follows_it_then_removes_everything(self):
        tools = FakeRoot(self.paths, output=b"Listening for Jobs\nRunning job: build\n")

        self.session(tools).run_one("job", CONFIG)

        label = f"system/{session.LABEL}"
        keys = tools.keys()
        self.assertEqual(tools.ran("launchctl bootstrap"), [["/bin/launchctl", "bootstrap", "system",
                                                             str(self.paths.plist)]])
        self.assertEqual(tools.ran("launchctl kickstart"), [["/bin/launchctl", "kickstart", "-p", label]])
        self.assertLess(keys.index("pgrep"), keys.index("tar"))
        self.assertLess(keys.index("launchctl bootstrap"), keys.index("launchctl kickstart"))
        last_bootout = len(keys) - 1 - tools.commands[::-1].index(["/bin/launchctl", "bootout", label])
        self.assertGreater(last_bootout, keys.index("ps"))
        self.assertEqual(tools.commands[last_bootout + 1], ["/bin/launchctl", "bootout", "user/503"])
        self.assertIn("pgrep", keys[last_bootout:])
        self.assertEqual(tools.ran("ps")[0], ["/bin/ps", "-p", PID, "-o", "pid="])
        self.assertIn("Running job: build", self.out.getvalue())
        self.assertFalse(self.paths.plist.exists())
        self.assertFalse(self.paths.runner.exists())

    def test_empties_the_runner_users_home_as_that_user_before_each_job(self):
        tools = FakeRoot(self.paths)

        self.session(tools).run_one("job", CONFIG)

        keys = tools.keys()
        folders, emptied = tools.ran("child user folders"), tools.ran("child empty home")
        self.assertEqual(folders, [["child", "user folders", "503"]])
        expected = ["child", "empty home", "503", session.RUNNER_HOME, TEMP_FOLDER, CACHE_FOLDER]
        self.assertEqual(emptied, [expected])
        self.assertLess(keys.index("crontab"), keys.index("child empty home"))
        self.assertLess(keys.index("child empty home"), keys.index("tar"))
        # Then, before the job's runner: whatever the child left goes.
        after = tools.commands[keys.index("child empty home"):keys.index("tar")]
        for command in (["/bin/launchctl", "bootout", "user/503"], ["/usr/bin/pgrep", "-U", "503"],
                        ["/usr/bin/crontab", "-l", "-u", session.RUNNER_USER]):
            self.assertIn(command, after)

    def test_stops_what_emptying_the_home_left_before_the_job_starts(self):
        # The child runs as the runner's user: if it were made to run
        # something else, that could fork a process to wait for release.
        tools = FakeRoot(self.paths)

        def leaves_one(account, code, arguments, stdin=None, stdout=None):
            child = tools.child(account, code, arguments, stdin, stdout)
            if child_name(code) == "empty home":
                tools.left, tools.stuck = 1, True
            return child

        with self.assertRaises(session.SessionError) as raised:
            self.session(tools, spawn=leaves_one).run_one("job", CONFIG)

        self.assertIn("keeps coming back", str(raised.exception))
        self.assertEqual(tools.ran("tar"), [])
        self.assertEqual(tools.ran("launchctl bootstrap"), [])
        self.assertFalse((self.paths.runner / session.CONFIG_NAME).exists())

    def test_a_child_that_never_ends_is_stopped_and_stops_the_job(self):
        tools = FakeRoot(self.paths)
        hung = HungChild()
        tools.children["empty home"] = hung

        with self.assertRaises(session.SessionError) as raised:
            self.session(tools).run_one("job", CONFIG)

        self.assertIn(f"{session.CHILD_TIMEOUT} seconds", str(raised.exception))
        self.assertEqual(hung.waited, [session.CHILD_TIMEOUT])
        self.assertTrue(hung.killed)
        self.assertEqual(tools.ran("tar"), [])

    def test_refuses_a_mount_in_the_runner_users_folders_and_shows_how_to_unmount_it(self):
        # Emptying them must cross into nothing mounted there, and unmount
        # nothing: the owner decides.
        # And one the runner's user mounted anywhere: it could meet the
        # next job.
        cases = {
            "in the home, oddly named": ("/Users/sashwire-runner/a ~;x", "apfs, local"),
            "through the data volume": ("/System/Volumes/Data/Users/sashwire-runner/m", "apfs, local"),
            "in the temporary folder": ("/private/var/folders/ab/cd0123/T/x", "apfs, local"),
            "on the cache folder": ("/private/var/folders/ab/cd0123/C", "apfs, local"),
            "mounted by the runner's user": ("/Volumes/x", "apfs, local, nodev, nosuid, mounted by sashwire-runner"),
        }
        for case, (point, options) in cases.items():
            with self.subTest(case=case):
                tools = FakeRoot(self.paths)
                tools.answers["mount"] = done(SYSTEM_MOUNTS + f"/dev/disk9s1 on {point} ({options})\n")

                with self.assertRaises(session.SessionError) as raised:
                    self.session(tools).run_one("job", CONFIG)

                self.assertIn(f"sudo /sbin/umount {session.shell_word(point)}", str(raised.exception))
                self.assertEqual(tools.ran("mount"), [["/sbin/mount"]])
                self.assertEqual(tools.ran("child empty home"), [])
                self.assertEqual(tools.ran("tar"), [])

    def test_goes_on_with_mounts_elsewhere_and_refuses_a_list_it_cant_read(self):
        elsewhere = SYSTEM_MOUNTS + "/dev/disk9s1 on /Users/sashwire-runner-other/x (apfs, local)\n"
        tools = FakeRoot(self.paths)
        tools.answers["mount"] = done(elsewhere)

        self.session(tools).run_one("job", CONFIG)

        self.assertEqual(len(tools.ran("child empty home")), 1)
        # One line it can't read spoils the whole list: never missed.
        self.assertIsNone(session.mounts(SYSTEM_MOUNTS + "garbage\n"))
        for listed in (done("something else\n"), done(SYSTEM_MOUNTS + "garbage\n"),
                       done(returncode=1, stderr="mount: no")):
            with self.subTest(listed=listed.stdout or listed.stderr):
                tools = FakeRoot(self.paths)
                tools.answers["mount"] = listed

                with self.assertRaises(session.SessionError) as raised:
                    self.session(tools).run_one("job", CONFIG)

                self.assertIn("mount", str(raised.exception))
                self.assertEqual(tools.ran("child empty home"), [])

    def test_a_home_it_cant_empty_stops_the_job(self):
        tools = FakeRoot(self.paths)
        refused = b"couldn't remove Library/x: Operation not permitted\n"
        tools.children["empty home"] = FakeChild(1, stderr=refused)

        with self.assertRaises(session.SessionError) as raised:
            self.session(tools).run_one("job", CONFIG)

        self.assertIn("Library/x", str(raised.exception))
        self.assertEqual(tools.ran("tar"), [])
        self.assertEqual(tools.ran("launchctl bootstrap"), [])

    def test_refuses_temporary_or_cache_folders_that_arent_the_users(self):
        cases = (
            b"/\n/var/folders/ab/cd0123/C/\n",
            b"/var/folders/ab/cd0123/T/\n",
            b"/Users/owner/T/\n/x/C/\n",
            b"/var/folders/ab/cd0123/T/\n/var/folders/zz/other/C/\n",
        )
        for printed in cases:
            with self.subTest(printed=printed):
                tools = FakeRoot(self.paths)
                tools.children["user folders"] = FakeChild(stdout=printed)

                with self.assertRaises(session.SessionError):
                    self.session(tools).run_one("job", CONFIG)

                self.assertEqual(tools.ran("child empty home"), [])

    def test_an_interruption_still_boots_out_and_removes_everything_with_signals_held(self):
        tools = FakeRoot(self.paths)
        tools.answers["ps"] = KeyboardInterrupt()

        with self.assertRaises(KeyboardInterrupt):
            self.session(tools).run_one("job", CONFIG)

        keys = tools.keys()
        label = ["/bin/launchctl", "bootout", f"system/{session.LABEL}"]
        cleanup = len(keys) - 1 - tools.commands[::-1].index(label)
        self.assertTrue(HELD <= set(tools.masks[cleanup]), tools.masks[cleanup])
        self.assertFalse(self.paths.plist.exists())
        self.assertFalse(self.paths.runner.exists())
        self.assertFalse(HELD & set(signal.pthread_sigmask(signal.SIG_BLOCK, [])))

    def test_shows_only_plain_text_from_the_log(self):
        # A job writes this log; the owner's Terminal must not run its
        # escape sequences.
        tools = FakeRoot(self.paths, output=b"ok \x1b]0;title\x07\x1b[2J line\r\n")

        self.session(tools).run_one("job", CONFIG)

        shown = self.out.getvalue()
        self.assertIn("ok ?]0;title??[2J line?\n", shown)
        self.assertNotIn("\x1b", shown)

    def test_never_shows_a_log_made_a_link(self):
        # A job could point its log at a file only root may read.
        secret = self.root / "root-only"
        secret.write_text("root's secret\n", encoding="utf-8")
        for kind in ("symbolic", "hard"):
            with self.subTest(kind=kind):
                tools = FakeRoot(self.paths)
                real_tools = tools.__call__

                def kickstart_then_link(command, input=None, timeout=None, kind=kind):
                    answer = real_tools(command, input, timeout)
                    if FakeRoot.key([str(word) for word in command]) == "launchctl kickstart":
                        log = self.paths.runner / session.LOG_NAME
                        log.unlink()
                        if kind == "symbolic":
                            log.symlink_to(secret)
                        else:
                            os.link(secret, log)
                    return answer

                self.session(kickstart_then_link, spawn=tools.child).run_one("job", CONFIG)

                self.assertNotIn("root's secret", self.out.getvalue())

    def test_the_check_first_shows_the_bootout_removes_an_agent_the_runner_user_loaded(self):
        # Booting out the user's domain is what keeps a job's agents from
        # the next job; only a real Mac can show that it does.
        tools = FakeRoot(self.paths, output=b"Verdict: PASS\n")

        found = self.session(tools).run_one("check", owner_home="/Users/owner")

        self.assertEqual(found, 0)
        probe = str(self.paths.support / session.PROBE_NAME)
        load = ["/bin/launchctl", "bootstrap", "user/503", probe]
        loads = [command for command in tools.ran("launchctl bootstrap") if "user/503" in command]
        self.assertEqual(loads, [load])
        self.assertEqual(len(tools.loaded), 1)
        agent = tools.loaded[0]
        self.assertEqual(agent["Label"], session.PROBE_LABEL)
        self.assertEqual(agent["ProgramArguments"][0], "/bin/sleep")
        self.assertIs(agent["RunAtLoad"], True)
        self.assertNotIn("UserName", agent)
        start = tools.commands.index(load)
        after = tools.commands[start:]
        loaded = ["/bin/launchctl", "print", f"user/503/{session.PROBE_LABEL}"]
        self.assertIn(loaded, after)
        self.assertLess(after.index(loaded), after.index(["/bin/launchctl", "bootout", "user/503"]))
        self.assertLess(start, tools.keys().index("child empty home"))
        self.assertEqual(tools.domain, {})
        self.assertFalse(Path(probe).exists())
        self.assertIn("probe", self.out.getvalue())

    def test_the_probe_is_removed_with_signals_held(self):
        for keeps in (False, True):
            with self.subTest(bootout_keeps=keeps):
                tools = FakeRoot(self.paths, output=b"Verdict: PASS\n")
                tools.bootout_keeps = keeps

                with contextlib.suppress(session.SessionError):
                    self.session(tools).run_one("check", owner_home="/Users/owner")

                cleanup = tools.commands.index(["/bin/launchctl", "bootout", f"user/503/{session.PROBE_LABEL}"])
                self.assertTrue(HELD <= set(tools.masks[cleanup]), tools.masks[cleanup])
                self.assertFalse(HELD & set(signal.pthread_sigmask(signal.SIG_BLOCK, [])))

    def test_the_check_stops_when_the_bootout_leaves_the_probe(self):
        tools = FakeRoot(self.paths, output=b"Verdict: PASS\n")
        tools.bootout_keeps = True

        with self.assertRaises(session.SessionError) as raised:
            self.session(tools).run_one("check", owner_home="/Users/owner")

        self.assertIn("probe", str(raised.exception))
        self.assertIn(["/bin/launchctl", "bootout", f"user/503/{session.PROBE_LABEL}"], tools.commands)
        self.assertEqual(tools.domain, {})
        self.assertFalse((self.paths.support / session.PROBE_NAME).exists())
        self.assertEqual(tools.ran("child empty home"), [])
        self.assertEqual(tools.ran("tar"), [])

    def test_a_job_loads_no_probe(self):
        tools = FakeRoot(self.paths)

        self.session(tools).run_one("job", CONFIG)

        self.assertEqual(tools.loaded, [])

    def test_the_check_passes_only_on_its_verdict(self):
        cases = ((b"PASS  account: x\nVerdict: PASS. Every check\n", 0), (b"Verdict: FAIL (x)\n", 1))
        for output, code in cases:
            with self.subTest(code=code):
                tools = FakeRoot(self.paths, output=output)

                found = self.session(tools).run_one("check", owner_home="/Users/owner")

                self.assertEqual(found, code)


class ServeStopsTests(Folder):
    """Root's `jobs` runs while serve watches, as the owner, with its
    input open: once serve closes it, the job under way stops, by the
    same cleanup as Ctrl-C, and no other starts (CAS-108)."""

    def test_reads_the_configs_up_to_a_blank_line_then_watches_the_input(self):
        read, write = os.pipe()
        stream = os.fdopen(read, encoding="ascii")
        self.addCleanup(stream.close)
        os.write(write, f"{CONFIG}\n{CONFIG}1\n\n".encode())
        found = []
        reader = threading.Thread(target=lambda: found.append(session.read_configs(stream)))

        reader.start()
        reader.join(10)

        if reader.is_alive():
            os.close(write)
            reader.join()
            self.fail("read_configs waited for serve to close the input")
        self.assertEqual(found, [[CONFIG, CONFIG + "1"]])
        self.assertFalse(session.serve_stopped(stream))
        os.close(write)
        self.assertTrue(session.serve_stopped(stream))

    def test_a_job_stops_as_soon_as_serve_closes_the_input(self):
        tools = FakeRoot(self.paths, alive=10)

        def closed():
            return bool(tools.ran("launchctl kickstart"))

        with self.assertRaises(session.SessionError) as raised:
            self.session(tools, halted=closed).run_jobs([CONFIG, CONFIG])

        self.assertIn("serve", str(raised.exception))
        self.assertEqual(len(tools.ran("launchctl kickstart")), 1)
        self.assertEqual(len(tools.ran("ps")), 1)
        bootout = ["/bin/launchctl", "bootout", f"system/{session.LABEL}"]
        self.assertIn(bootout, tools.commands[tools.keys().index("ps"):])
        self.assertFalse(self.paths.plist.exists())
        self.assertFalse(self.paths.runner.exists())

    def test_no_job_starts_once_serve_has_closed_the_input(self):
        cases = {
            "before the first": lambda tools: True,
            "while one is made ready": lambda tools: bool(tools.ran("tar")),
        }
        for case, closed in cases.items():
            with self.subTest(case=case):
                tools = FakeRoot(self.paths)

                with self.assertRaises(session.SessionError) as raised:
                    self.session(tools, halted=lambda closed=closed, tools=tools: closed(tools)).run_jobs([CONFIG])

                self.assertIn("serve", str(raised.exception))
                self.assertEqual(tools.ran("launchctl kickstart"), [])
                self.assertFalse(self.paths.runner.exists())

    def test_serve_hands_root_the_configs_and_closes_the_input_only_to_stop(self):
        written = []

        class Input:
            closed = False

            def write(self, text):
                written.append(text)

            def flush(self):
                pass

            def close(self):
                self.closed = True

        class Child:
            stdin = Input()
            interrupted = False

            def poll(self):
                return None

            def wait(self):
                # Ctrl-C reaches root too: serve waits for it to clean up.
                if not self.interrupted:
                    self.interrupted = True
                    raise KeyboardInterrupt
                return 130

        started = []

        def popen(command, **options):
            started.append((command, options))
            return Child()

        jobs = session.JobsChild(["sudo", "jobs"], f"{CONFIG}\n\n", popen=popen)

        self.assertEqual(started, [(["sudo", "jobs"], {"stdin": subprocess.PIPE, "text": True})])
        self.assertEqual(written, [f"{CONFIG}\n\n"])
        self.assertFalse(Child.stdin.closed)
        jobs.stop()
        self.assertTrue(Child.stdin.closed)
        self.assertEqual(jobs.wait(), 130)


class LockTests(Folder):
    """jobs, check and clear run one at a time, under a lock in root's
    folder: clear could otherwise empty the runner user's home between
    two of serve's jobs, or during the check."""

    def other(self):
        """Another root command's session, with tools of its own."""
        tools = FakeRoot(self.paths)
        return self.session(tools), tools

    def test_a_second_command_refuses_while_one_runs(self):
        commands = {
            "clear": lambda found: found.clear(),
            "jobs": lambda found: found.run_jobs([CONFIG]),
            "check": lambda found: found.check("/Users/owner"),
        }
        with self.session(FakeRoot(self.paths)).exclusive("jobs"):
            for name, command in commands.items():
                with self.subTest(command=name):
                    found, tools = self.other()

                    with self.assertRaises(session.SessionError) as raised:
                        command(found)

                    self.assertIn(f"jobs (PID {os.getpid()}) is running", str(raised.exception))
                    self.assertIn("one at a time", str(raised.exception))
                    self.assertEqual(tools.commands, [])

        found, tools = self.other()
        found.clear()
        self.assertIn("cleared", self.out.getvalue())

    def test_clear_refuses_between_two_of_serves_jobs(self):
        tools = FakeRoot(self.paths)
        refused = []
        real = tools.__call__

        def then_clear(command, input=None, timeout=None):
            # settle asks crontab before and after each job's emptying.
            if FakeRoot.key([str(word) for word in command]) == "crontab":
                found, _ = self.other()
                try:
                    found.clear()
                except session.SessionError as error:
                    refused.append(str(error))
            return real(command, input, timeout)

        self.session(then_clear, spawn=tools.child).run_jobs([CONFIG, CONFIG])

        self.assertEqual(len(tools.ran("launchctl kickstart")), 2)
        self.assertEqual(len(refused), 4)
        self.assertTrue(all("jobs (PID" in said for said in refused), refused)

    def test_the_lock_file_is_roots_mode_600_and_never_a_link(self):
        lock = self.paths.support / session.LOCK_NAME
        with self.session(FakeRoot(self.paths)).exclusive("clear"):
            self.assertEqual(stat.S_IMODE(lock.lstat().st_mode), 0o600)
            self.assertEqual(lock.lstat().st_uid, os.getuid())
        lock.chmod(0o644)
        with self.session(FakeRoot(self.paths)).exclusive("clear"):
            self.assertEqual(stat.S_IMODE(lock.lstat().st_mode), 0o600)

        target = self.root / "elsewhere"
        target.write_text("", encoding="utf-8")
        lock.unlink()
        lock.symlink_to(target)

        with self.assertRaises(session.SessionError) as raised:
            with self.session(FakeRoot(self.paths)).exclusive("clear"):
                pass

        self.assertIn(str(lock), str(raised.exception))
        self.assertEqual(target.read_text(encoding="utf-8"), "")

    def test_a_second_name_elsewhere_stops_no_command_and_no_lock(self):
        # A job can add no name in root's folder, but on macOS it can give
        # root's lock file one elsewhere on the volume (ln): flock locks the
        # file, whatever its names.
        lock = self.paths.support / session.LOCK_NAME
        with self.session(FakeRoot(self.paths)).exclusive("clear"):
            pass
        os.link(lock, self.root / "second-name")

        with self.session(FakeRoot(self.paths)).exclusive("jobs"):
            found, _ = self.other()
            with self.assertRaises(session.SessionError) as raised:
                found.clear()

        self.assertIn(f"jobs (PID {os.getpid()}) is running", str(raised.exception))
        found, _ = self.other()
        found.clear()
        self.assertIn("cleared", self.out.getvalue())


class ClearTests(Folder):
    """runner_session.py clear: what the owner runs when a job can't
    start, in place of commands on names a job chose."""

    def test_boots_out_each_service_a_job_left_by_its_label_as_an_argument(self):
        hostile = "x;sudo${IFS}id"
        tools = FakeRoot(self.paths)
        tools.domain = {
            "com.apple.cfprefsd.xpc.agent": SYSTEM_AGENT,
            hostile: f"{session.RUNNER_HOME}/Library/LaunchAgents/a.plist",
        }
        tools.bootout_keeps = True

        self.session(tools).clear()

        self.assertIn(["/bin/launchctl", "bootout", f"user/503/{hostile}"], tools.commands)
        self.assertNotIn(["/bin/launchctl", "bootout", "user/503/com.apple.cfprefsd.xpc.agent"], tools.commands)
        self.assertEqual(list(tools.domain), ["com.apple.cfprefsd.xpc.agent"])
        self.assertFalse([command for command in tools.commands if Path(command[0]).name in ("sh", "bash", "zsh")])
        self.assertIn("cleared", self.out.getvalue())

    def test_empties_only_the_runner_users_home_and_folders_as_that_user(self):
        tools = FakeRoot(self.paths)

        self.session(tools).clear()

        expected = ["child", "empty home", "503", session.RUNNER_HOME, TEMP_FOLDER, CACHE_FOLDER]
        self.assertEqual(tools.ran("child empty home"), [expected])
        keys = tools.keys()
        self.assertIn("pgrep", keys[keys.index("child empty home"):])

    def test_refuses_a_mount_point_and_unmounts_nothing(self):
        tools = FakeRoot(self.paths)
        tools.answers["mount"] = done(SYSTEM_MOUNTS + "/dev/disk9s1 on /Users/sashwire-runner/a ~ (apfs, local)\n")

        with self.assertRaises(session.SessionError) as raised:
            self.session(tools).clear()

        self.assertIn("sudo /sbin/umount '/Users/sashwire-runner/a ~'", str(raised.exception))
        self.assertEqual(tools.ran("umount"), [])
        self.assertEqual(tools.ran("child empty home"), [])

    def test_refuses_while_a_job_runs(self):
        # It would stop the job's processes and empty its home.
        tools = FakeRoot(self.paths)
        tools.daemon = True
        tools.domain = {"left": f"{session.RUNNER_HOME}/Library/LaunchAgents/a.plist"}

        with self.assertRaises(session.SessionError) as raised:
            self.session(tools).clear()

        self.assertIn("running", str(raised.exception))
        self.assertEqual(tools.ran("launchctl bootout"), [])
        self.assertEqual(tools.ran("pkill"), [])
        self.assertEqual(tools.ran("child empty home"), [])

    def test_takes_no_path(self):
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as raised:
            session.main(["clear", "/etc"])

        self.assertEqual(raised.exception.code, 2)


class ShellWordTests(unittest.TestCase):
    """A path or label a job chose, shown to the owner as one word that a
    shell reads back as itself, on one line."""

    def test_each_reads_back_as_itself_in_a_shell(self):
        for name in HOSTILE_NAMES:
            with self.subTest(name=name):
                word = session.shell_word(name)

                self.assertTrue(all(0x20 <= ord(character) < 0x7F for character in word), word)
                said = subprocess.run(["/bin/zsh", "-f", "-c", f"printf %s {word}"], capture_output=True, timeout=30)
                self.assertEqual(said.stdout, os.fsencode(name))

    def test_the_children_quote_with_the_same_code(self):
        self.assertIn(inspect.getsource(session.shell_word), session.EMPTY_HOME)

    def test_a_service_left_behind_is_named_quoted(self):
        hostile = "x;sudo${IFS}id"
        tools = FakeRoot(session.DEFAULT_PATHS)
        tools.domain = {hostile: f"{session.RUNNER_HOME}/Library/LaunchAgents/a.plist"}
        tools.bootout_keeps = True
        found = session.Session(tools, account=ACCOUNT, out=io.StringIO(), lstat=made_up_lstat,
                                root_uid=os.getuid(), sleep=lambda seconds: None)

        with self.assertRaises(session.SessionError) as raised:
            found.stop_processes()

        self.assertIn(session.shell_word(hostile), str(raised.exception))
        self.assertIn(f"{session.PYTHON} -I -S {session.INSTALLED_SCRIPT} clear", str(raised.exception))


class ConfigTests(unittest.TestCase):
    def piped(self, text):
        """`text` on a pipe, as serve hands root the configs."""
        read, write = os.pipe()

        def send():
            with os.fdopen(write, "w", encoding="ascii") as stream:
                stream.write(text)

        threading.Thread(target=send, daemon=True).start()
        stream = os.fdopen(read, encoding="ascii")
        self.addCleanup(stream.close)
        return stream

    def test_reads_one_config_per_line(self):
        self.assertEqual(session.read_configs(self.piped(f"{CONFIG}\n{CONFIG}\n")), [CONFIG, CONFIG])

    def test_refuses_anything_but_base64(self):
        for text in ("", "\n", "not base64!\n", "a" * (session.MAX_CONFIG + 1) + "\n", f"{CONFIG} x\n"):
            with self.subTest(text=text[:20]):
                with self.assertRaises(session.SessionError):
                    session.read_configs(self.piped(text))

    def test_reads_only_from_a_pipe(self):
        # A terminal never ends its input, so serve could never stop the
        # jobs by closing it; serve hands the configs over on a pipe.
        stored = tempfile.TemporaryFile("w+", encoding="ascii")
        self.addCleanup(stored.close)
        stored.write(f"{CONFIG}\n\n")
        stored.seek(0)
        terminal, typed = os.openpty()
        self.addCleanup(os.close, terminal)
        os.write(terminal, b"\n")
        typed_stream = os.fdopen(typed, encoding="ascii")
        self.addCleanup(typed_stream.close)
        for case, stream in (("a file", stored), ("a terminal", typed_stream)):
            with self.subTest(case=case):
                with self.assertRaises(session.SessionError) as raised:
                    session.read_configs(stream)

                self.assertIn("a pipe", str(raised.exception))


# The release's own run, as GitHub lists it: a push of TAG, an annotated
# tag (TAG_OBJECT) at COMMIT, from release.yml, by the repository's
# owner, in the repository itself.
RELEASE_RUN = 900
TAG = "v1.2.3"
TAG_OBJECT = "7" * 40
COMMIT = "c" * 40
REPOSITORY = {"id": 7, "full_name": session.REPO}
FORK = {"id": 8, "full_name": "someone/sashwire"}
NOT_FOUND = done('{"message": "Not Found"}', 1, "gh: Not Found (HTTP 404)\n")


def run_of(run_id=RELEASE_RUN, status="queued", **changes):
    """A workflow run as GitHub lists it: the release's own, but for
    `changes`."""
    run = {
        "id": run_id,
        "status": status,
        "event": "push",
        "head_branch": TAG,
        "head_sha": COMMIT,
        "path": session.RELEASE_WORKFLOW,
        "name": "Release",
        "repository": dict(REPOSITORY),
        "head_repository": dict(REPOSITORY),
        "actor": {"login": session.OWNER},
        "triggering_actor": {"login": session.OWNER},
    }
    run.update(changes)
    return run


def fork_run(run_id=555, status="queued", **changes):
    """A fork's pull request, whose workflow it may have edited."""
    fork = {
        "event": "pull_request",
        "head_branch": "patch-1",
        "path": ".github/workflows/ci.yml",
        "name": "CI",
        "head_repository": dict(FORK),
        "actor": {"login": "someone"},
        "triggering_actor": {"login": "someone"},
    }
    return run_of(run_id, status, **{**fork, **changes})


def job_of(name, labels=session.LABELS, status="queued", runner=None):
    """A job as GitHub lists it: by default one a release runner takes."""
    return {"id": 1, "name": name, "status": status, "labels": list(labels), "runner_id": runner,
            "runner_name": None}


class FakeGitHub:
    """Stands in for gh, as the owner. GETs read GitHub's open runs
    (`runs`: the release's own, queued, by default), their jobs (`jobs`),
    its tags and branches. generate-jitconfig answers a made-up runner,
    DELETE answers 404 for a runner that took its job, else
    `delete_answer`. `answers` replaces the answer to any path starting
    with its key."""

    def __init__(self, used=(), runs=None):
        self.calls = []
        self.used = set(used)
        self.delete_answer = done()
        self.next_id = 100
        # Labels GitHub adds to those asked for.
        self.added_labels = []
        self.runs = [run_of()] if runs is None else list(runs)
        self.jobs = {RELEASE_RUN: [job_of("build"), job_of("release")]}
        # Each tag's tag object, and the commit each of those names.
        self.tags = {TAG: TAG_OBJECT}
        self.tag_objects = {TAG_OBJECT: COMMIT}
        self.branches = set()
        self.answers = {}
        # The runners registered, by id; those GitHub has since removed;
        # and the job each runner took, as (run id, job name): by default
        # the `used` ones took the release's build and release.
        self.registered = {}
        self.gone = set()
        self.took = {}

    def taken(self):
        defaults = {runner: (RELEASE_RUN, job) for runner, job in zip(sorted(self.used), ("build", "release"))}
        return {**defaults, **self.took}

    def __call__(self, command, input=None):
        self.calls.append((command, input))
        method, path = command[3], command[4]
        for start, answer in self.answers.items():
            if path.startswith(start):
                return answer
        if method == "POST" and path.endswith("/generate-jitconfig"):
            self.next_id += 1
            asked = json.loads(input)
            names = asked["labels"] + self.added_labels
            given = [{"id": number, "name": name, "type": "custom"} for number, name in enumerate(names, 1)]
            runner = {"id": self.next_id, "name": asked["name"], "labels": given}
            self.registered[self.next_id] = asked["name"]
            body = {"runner": runner, "encoded_jit_config": f"{CONFIG}{self.next_id}"}
            return done(json.dumps(body))
        if method == "DELETE":
            runner_id = int(path.rsplit("/", 1)[1])
            if runner_id in self.used:
                return NOT_FOUND
            return self.delete_answer
        if method == "GET":
            return self.get(path[len(f"repos/{session.REPO}/"):])
        raise AssertionError(f"gh {method} {path}")

    def get(self, path):
        found = re.fullmatch(r"actions/runs\?status=([a-z_]+)&per_page=100", path)
        if found:
            runs = [run for run in self.runs if run["status"] == found.group(1)]
            return done(json.dumps({"total_count": len(runs), "workflow_runs": runs}))
        found = re.fullmatch(r"actions/runs/([0-9]+)/jobs\?filter=latest&per_page=100", path)
        if found:
            run_id = int(found.group(1))
            jobs = [dict(job) for job in self.jobs.get(run_id, [])]
            for runner, (taken_run, name) in self.taken().items():
                for job in jobs:
                    if taken_run == run_id and job["name"] == name and runner in self.registered:
                        job.update(runner_id=runner, status="in_progress")
            return done(json.dumps({"total_count": len(jobs), "jobs": jobs}))
        if path == "actions/runners?per_page=100":
            taken = self.taken()
            runners = [
                {"id": runner, "name": name, "os": "macOS", "status": "online", "busy": runner in taken,
                 "labels": [{"id": 1, "name": label, "type": "custom"} for label in session.LABELS]}
                for runner, name in self.registered.items() if runner not in self.gone
            ]
            return done(json.dumps({"total_count": len(runners), "runners": runners}))
        found = re.fullmatch(r"git/ref/(heads|tags)/(.+)", path)
        if found:
            kind, name = found.groups()
            if kind == "heads":
                there = name in self.branches
                body = {"ref": f"refs/heads/{name}", "object": {"type": "commit", "sha": COMMIT}}
            else:
                there = name in self.tags
                body = {"ref": f"refs/tags/{name}", "object": {"type": "tag", "sha": self.tags.get(name)}}
            return done(json.dumps(body)) if there else NOT_FOUND
        found = re.fullmatch(r"git/tags/([0-9a-f]{40})", path)
        if found and found.group(1) in self.tag_objects:
            body = {"object": {"type": "commit", "sha": self.tag_objects[found.group(1)]}}
            return done(json.dumps(body))
        raise AssertionError(f"gh GET {path}")

    def methods(self):
        return [command[3] for command, _ in self.calls]


class FakeJobs:
    """Root's `jobs` as serve runs it: runs for `looks` of serve's polls,
    then ends with `code`, calling `on_look` with each poll's number
    first, the one it ends on too. Closing its input (stop) before then
    ends it as root would, having stopped the job under way: failed."""

    def __init__(self, code=0, looks=1, on_look=None):
        self.code = code
        self.looks = looks
        self.on_look = on_look
        self.looked = 0
        self.ended = None
        self.cut_short = False
        self.closed = False
        self.waited = False

    def poll(self):
        if self.ended is None:
            if self.closed:
                self.ended = session.EXIT_FAILED
                return self.ended
            if self.on_look:
                self.on_look(self.looked)
            if self.looked >= self.looks:
                self.ended = self.code
            else:
                self.looked += 1
        return self.ended

    def stop(self):
        self.cut_short = self.cut_short or (self.ended is None and not self.closed)
        self.closed = True

    def wait(self):
        self.waited = True
        return self.poll()


class Serving(Folder):
    def setUp(self):
        super().setUp()
        self.now = 0.0
        self.child = None

    def pass_time(self, seconds):
        self.slept.append(seconds)
        self.now += seconds

    def serve(self, jobs, gh, spawned=0, looks=1, on_look=None):
        calls = []

        def spawn(command, text):
            calls.append((command, text))
            if isinstance(spawned, BaseException):
                raise spawned
            self.child = FakeJobs(spawned, looks, on_look)
            return self.child

        code = session.serve(jobs, gh, spawn, self.out, self.paths, sleep=self.pass_time, clock=lambda: self.now)
        return code, calls


class ServeTests(Serving):
    def test_asks_for_one_runner_per_job_and_hands_them_to_root_on_stdin(self):
        gh = FakeGitHub(used=(101, 102))

        code, calls = self.serve(2, gh)

        self.assertEqual(code, 0)
        asks = [
            (command, json.loads(text)) for command, text in gh.calls if "generate-jitconfig" in command[-3]
        ]
        self.assertEqual(len(asks), 2)
        for command, body in asks:
            url = f"repos/{session.REPO}/actions/runners/generate-jitconfig"
            self.assertEqual(command, ["gh", "api", "-X", "POST", url, "--input", "-"])
            self.assertEqual(body["labels"], list(session.LABELS))
            self.assertEqual(body["runner_group_id"], session.RUNNER_GROUP_ID)
            self.assertEqual(body["work_folder"], session.WORK_FOLDER)
            self.assertRegex(body["name"], r"^sashwire-release-[0-9]{8}-[0-9]{6}-[12]$")
        command, text = calls[0]
        # Root runs only the copy installed in root's folder, never the
        # checkout, which whatever runs as the owner can change.
        script = "/opt/sashwire-runner-scripts/runner_session.py"
        python = "/Library/Developer/CommandLineTools/usr/bin/python3"
        self.assertEqual(command, ["/usr/bin/sudo", python, "-I", "-S", script, "jobs"])
        # A blank line ends them; the input stays open while serve watches.
        self.assertEqual(text, f"{CONFIG}101\n{CONFIG}102\n\n")
        self.assertNotIn(CONFIG, self.out.getvalue())

    def test_refuses_a_runner_github_gave_other_labels(self):
        # Such as the default ones, with which it could take another job.
        gh = FakeGitHub()
        gh.added_labels = ["macOS", "ARM64"]

        code, calls = self.serve(2, gh)

        self.assertEqual(code, 1)
        self.assertEqual(calls, [])
        deletes = [command for command, _ in gh.calls if command[3] == "DELETE"]
        self.assertEqual(len(deletes), 1)
        self.assertIn("labels", self.out.getvalue())

    def test_removes_the_runners_no_job_took(self):
        gh = FakeGitHub(used=(101,))

        code, _ = self.serve(2, gh, spawned=1)

        deletes = [command for command, _ in gh.calls if command[3] == "DELETE"]
        runners = f"repos/{session.REPO}/actions/runners"
        self.assertEqual([command[-1] for command in deletes], [f"{runners}/101", f"{runners}/102"])
        self.assertEqual(code, 1)
        self.assertIn("removed 1 runner no job took", self.out.getvalue())

    def test_names_a_runner_it_couldnt_remove(self):
        gh = FakeGitHub()
        gh.delete_answer = done(returncode=1, stderr="gh: HTTP 502\n")

        self.serve(1, gh)

        self.assertIn("couldn't remove runner 101", self.out.getvalue())

    def test_an_interruption_still_removes_them(self):
        gh = FakeGitHub()

        with self.assertRaises(KeyboardInterrupt):
            self.serve(1, gh, spawned=KeyboardInterrupt())

        self.assertEqual(len([command for command, _ in gh.calls if command[3] == "DELETE"]), 1)

    def test_asks_github_for_nothing_without_roots_folder(self):
        self.paths.archive.unlink()
        self.paths.support.rmdir()
        gh = FakeGitHub()

        code, calls = self.serve(2, gh)

        self.assertEqual(code, 1)
        self.assertEqual(gh.calls, [])
        self.assertIn(str(self.paths.support), self.out.getvalue())

    @unittest.skipIf(os.geteuid() == 0, "root can look into any folder")
    def test_goes_on_when_it_cant_look_into_roots_folder(self):
        # As the owner, serve can't see the archive in root's closed
        # folder; root checks it before each job.
        self.paths.support.chmod(0o000)
        self.addCleanup(self.paths.support.chmod, 0o755)
        gh = FakeGitHub(used=(101, 102))

        code, calls = self.serve(2, gh)

        self.assertEqual(code, 0)
        self.assertEqual(len(calls), 1)


class OpenRunsTests(Serving):
    """Before serve registers a runner, GitHub's open runs: once the
    repository is public, a fork's pull request can ask for a release
    runner (CAS-108). Only the release's own run may have a job one would
    take, and every other run must be the owner's own."""

    def assert_refused(self, gh, *named):
        code, calls = self.serve(2, gh)

        shown = self.out.getvalue()
        self.assertEqual(code, 1, shown)
        self.assertEqual(calls, [])
        self.assertEqual(set(gh.methods()), {"GET"})
        self.assertIn("registered no runner", shown)
        for text in named:
            self.assertIn(text, shown)
        return shown

    def test_refuses_a_queued_fork_pull_request_before_registering_anything(self):
        gh = FakeGitHub(runs=[fork_run()])
        gh.jobs[555] = [job_of("test")]

        shown = self.assert_refused(gh, "run 555", "pull_request", "patch-1", ".github/workflows/ci.yml")

        self.assertIn("gh run cancel 555", shown)

    def test_refuses_a_forks_run_whatever_its_jobs_ask_for(self):
        # A job it starts later, once another ends, could ask for one.
        for jobs in ([job_of("test", labels=["ubuntu-24.04"])], []):
            with self.subTest(jobs=len(jobs)):
                self.out = io.StringIO()
                gh = FakeGitHub(runs=[run_of(), fork_run(status="in_progress")])
                gh.jobs[555] = jobs

                self.assert_refused(gh, "run 555", "someone/sashwire")

    def test_refuses_a_run_like_the_releases_but_for_one_thing(self):
        cases = {
            "a branch": ({"head_branch": "main"}, "main"),
            "workflow_dispatch": ({"event": "workflow_dispatch"}, "workflow_dispatch"),
            "another workflow": ({"path": ".github/workflows/ci.yml"}, ".github/workflows/ci.yml"),
            "another actor": ({"actor": {"login": "someone"}}, "someone"),
            "re-run by another": ({"triggering_actor": {"login": "someone"}}, "someone"),
            "another head repository": ({"head_repository": dict(FORK)}, "someone/sashwire"),
            # A repository renamed, or deleted and made again, takes a name.
            "another repository of the name": (
                {"head_repository": {**REPOSITORY, "id": REPOSITORY["id"] + 1}}, "another repository"),
            "no actor": ({"actor": None}, "?"),
        }
        for case, (changes, named) in cases.items():
            with self.subTest(case=case):
                self.out = io.StringIO()
                gh = FakeGitHub(runs=[run_of(901, **changes)])
                gh.jobs[901] = [job_of("build")]

                self.assert_refused(gh, "run 901", named)

    def test_refuses_a_v_branch_or_a_tag_not_at_the_runs_commit(self):
        # GitHub names a tag in head_branch as it names a branch.
        cases = {
            "a branch with the tag's name": lambda gh: gh.branches.add(TAG),
            "no such tag": lambda gh: gh.tags.clear(),
            "the tag moved": lambda gh: gh.tag_objects.update({TAG_OBJECT: "d" * 40}),
        }
        for case, change in cases.items():
            with self.subTest(case=case):
                self.out = io.StringIO()
                gh = FakeGitHub()
                change(gh)

                self.assert_refused(gh, f"run {RELEASE_RUN}", TAG)

    def test_any_job_a_release_runner_would_take_counts_whatever_the_case(self):
        for labels in (["self-hosted"], ["Self-Hosted", "SASHWIRE-RELEASE"], []):
            with self.subTest(labels=labels):
                self.out = io.StringIO()
                gh = FakeGitHub(runs=[run_of(901, event="workflow_dispatch", head_branch="main")])
                gh.jobs[901] = [job_of("x", labels=labels, status="in_progress")]

                self.assert_refused(gh, "run 901")

    def test_takes_the_releases_own_run(self):
        for status in session.OPEN_STATUSES:
            with self.subTest(status=status):
                gh = FakeGitHub(used=(101, 102), runs=[run_of(status=status)])

                code, calls = self.serve(2, gh)

                self.assertEqual(code, 0, self.out.getvalue())
                self.assertEqual(len(calls), 1)

    def test_takes_a_lightweight_tag(self):
        gh = FakeGitHub(used=(101, 102))
        gh.answers[f"repos/{session.REPO}/git/ref/tags/{TAG}"] = done(json.dumps(
            {"ref": f"refs/tags/{TAG}", "object": {"type": "commit", "sha": COMMIT}}))

        code, calls = self.serve(2, gh)

        self.assertEqual(code, 0, self.out.getvalue())
        self.assertEqual(len(calls), 1)

    def test_goes_on_past_the_owners_own_runs_no_release_runner_would_take(self):
        ci = run_of(902, status="in_progress", head_branch="main", path=".github/workflows/ci.yml", name="CI")
        done_job = job_of("old", status="completed")
        gh = FakeGitHub(used=(101, 102), runs=[ci, run_of(903, event="workflow_dispatch", head_branch="main")])
        gh.jobs[902] = [job_of("test", labels=["self-hosted", "macOS", "ARM64"], status="in_progress")]
        gh.jobs[903] = [done_job]

        code, calls = self.serve(2, gh)

        self.assertEqual(code, 0, self.out.getvalue())
        self.assertEqual(len(calls), 1)

    def test_asks_about_every_open_status_with_gets_only_before_registering(self):
        gh = FakeGitHub(used=(101, 102))

        self.serve(2, gh)

        first_post = gh.methods().index("POST")
        self.assertEqual(set(gh.methods()[:first_post]), {"GET"})
        asked = [command[4] for command, _ in gh.calls[:first_post]]
        for status in ("requested", "pending", "waiting", "queued", "in_progress"):
            self.assertIn(f"repos/{session.REPO}/actions/runs?status={status}&per_page=100", asked)

    def test_names_a_run_quoted_for_a_shell(self):
        hostile = "x;sudo${IFS}id\x1b]0;t\x07"
        gh = FakeGitHub(runs=[fork_run(head_branch=hostile)])

        shown = self.assert_refused(gh, session.shell_word(hostile))

        self.assertNotIn("\x1b", shown)

    def test_api_errors_and_answers_it_cant_read_fail_closed(self):
        runs = f"repos/{session.REPO}/actions/runs?status=queued"
        jobs = f"repos/{session.REPO}/actions/runs/{RELEASE_RUN}/jobs"
        tags = f"repos/{session.REPO}/git/ref/tags/{TAG}"
        one_run = {"total_count": 1, "workflow_runs": [run_of()]}
        cases = {
            "gh fails": (runs, done(returncode=1, stderr="gh: HTTP 502\n")),
            "not JSON": (runs, done("<html>")),
            "no list": (runs, done(json.dumps({"total_count": 0}))),
            "more than a page": (runs, done(json.dumps({**one_run, "total_count": 101}))),
            "a run with no id": (runs, done(json.dumps({"total_count": 1, "workflow_runs": [{"event": "push"}]}))),
            "a run that isn't one": (runs, done(json.dumps({"total_count": 1, "workflow_runs": ["x"]}))),
            "jobs fail": (jobs, done(returncode=1, stderr="gh: HTTP 500\n")),
            "a job without labels": (jobs, done(json.dumps({"total_count": 1, "jobs": [{"id": 1, "name": "b",
                                                                                     "status": "queued"}]}))),
            "the tag lookup fails": (tags, done(returncode=1, stderr="gh: HTTP 403\n")),
            "a tag it can't read": (tags, done(json.dumps({"ref": f"refs/tags/{TAG}", "object": {}}))),
            "another tag's ref": (tags, done(json.dumps(
                {"ref": "refs/tags/v9", "object": {"type": "commit", "sha": COMMIT}}))),
        }
        for case, (path, answer) in cases.items():
            with self.subTest(case=case):
                self.out = io.StringIO()
                gh = FakeGitHub(used=(101, 102))
                gh.answers[path] = answer

                self.assert_refused(gh)

    def test_a_commit_it_cant_read_fails_closed(self):
        gh = FakeGitHub(runs=[run_of(head_sha="../../x")])

        self.assert_refused(gh, f"run {RELEASE_RUN}")


class WatchTests(Serving):
    """While root runs the jobs, serve looks at its runners on GitHub:
    the job each takes must be the release's own, or serve stops it
    (CAS-108). Root's jobs stand in here (FakeJobs)."""

    def hijack(self, gh, runner=101, look=0):
        """At serve's `look`, a fork's run, its workflow edited, takes
        `runner`: as if someone approved it while serve ran."""

        def on_look(number):
            if number == look:
                gh.runs.append(fork_run(status="in_progress"))
                gh.jobs[555] = [job_of("evil")]
                gh.took[runner] = (555, "evil")

        return on_look

    def test_lets_the_releases_own_jobs_run_and_says_so(self):
        gh = FakeGitHub(used=(101, 102))

        code, _ = self.serve(2, gh, looks=3)

        shown = self.out.getvalue()
        self.assertEqual(code, 0, shown)
        self.assertFalse(self.child.cut_short)
        self.assertIn(f"runner 101 took job build of the release's run {RELEASE_RUN} ({TAG})", shown)
        self.assertIn(f"runner 102 took job release of the release's run {RELEASE_RUN} ({TAG})", shown)

    def test_stops_a_runner_that_takes_another_job_deletes_it_and_says_why(self):
        gh = FakeGitHub()

        code, _ = self.serve(2, gh, looks=5, on_look=self.hijack(gh))

        shown = self.out.getvalue()
        self.assertEqual(code, 1, shown)
        self.assertTrue(self.child.cut_short)
        self.assertEqual(self.child.looked, 1)
        self.assertTrue(self.child.waited)
        for text in ("runner 101", "job evil", "run 555 (pull_request, branch or tag patch-1, workflow "
                     ".github/workflows/ci.yml)", "isn't the release's own", "started by pull_request",
                     "Known limit 16", "removed runner 101"):
            self.assertIn(text, shown)
        deletes = [command[4] for command, _ in gh.calls if command[3] == "DELETE"]
        self.assertEqual(deletes[0], f"repos/{session.REPO}/actions/runners/101")
        # It stopped the jobs before removing the runner.
        self.assertLess(shown.index("stopping"), shown.index("removed runner 101"))

    def test_checks_the_second_runner_too(self):
        gh = FakeGitHub(used=(101,))

        code, _ = self.serve(2, gh, looks=5, on_look=self.hijack(gh, runner=102, look=2))

        self.assertEqual(code, 1)
        self.assertTrue(self.child.cut_short)
        self.assertIn("runner 102 took job evil", self.out.getvalue())

    def test_looks_while_the_runners_listener_waits_and_every_two_seconds(self):
        gh = FakeGitHub()

        self.serve(2, gh, looks=4)

        lists = [command for command, _ in gh.calls if command[4].endswith("/actions/runners?per_page=100")]
        # One look as soon as root starts, one each poll, one after it ends.
        self.assertEqual(len(lists), 5)
        self.assertEqual(set(self.slept), {session.WATCH_POLL})
        self.assertEqual(session.WATCH_POLL, 2)

    def test_checks_with_gets_only(self):
        gh = FakeGitHub()

        self.serve(2, gh, looks=5, on_look=self.hijack(gh, look=1))

        spawned = gh.methods().index("POST") + 2
        self.assertEqual(set(gh.methods()[spawned:]) - {"DELETE"}, {"GET"})

    def test_a_job_that_ended_before_serve_saw_it_stops_the_jobs(self):
        # A just-in-time runner is gone from GitHub once its job ends.
        gh = FakeGitHub()

        def runs_and_goes(number):
            if number == 1:
                gh.gone.add(101)

        code, _ = self.serve(2, gh, looks=5, on_look=runs_and_goes)

        self.assertEqual(code, 1)
        self.assertTrue(self.child.cut_short)
        self.assertIn("runner 101 is gone", self.out.getvalue())

    def test_a_job_github_names_for_no_runner_stops_the_jobs_after_a_while(self):
        gh = FakeGitHub()

        def busy_with_no_job(number):
            if number == 0:
                gh.took[101] = (777, "unlisted")

        code, _ = self.serve(2, gh, looks=50, on_look=busy_with_no_job)

        self.assertEqual(code, 1)
        self.assertTrue(self.child.cut_short)
        self.assertIn("runner 101 took a job", self.out.getvalue())
        self.assertLessEqual(self.now, session.FIND_JOB + session.WATCH_POLL)

    def test_api_errors_and_answers_it_cant_read_stop_the_jobs(self):
        runners = f"repos/{session.REPO}/actions/runners"
        cases = {
            "gh fails": done(returncode=1, stderr="gh: HTTP 502\n"),
            "gh stalls": done(returncode=124, stderr="gh: took over 30 seconds"),
            "not JSON": done("<html>"),
            "no list": done(json.dumps({"total_count": 0})),
            "busy unsaid": done(json.dumps({"total_count": 1, "runners": [{"id": 101}]})),
        }
        for case, answer in cases.items():
            with self.subTest(case=case):
                self.out = io.StringIO()
                gh = FakeGitHub()

                def fails(number, gh=gh, answer=answer):
                    if number == 1:
                        gh.answers[runners] = answer

                code, _ = self.serve(2, gh, looks=5, on_look=fails)

                self.assertEqual(code, 1)
                self.assertTrue(self.child.cut_short)
                self.assertIn("couldn't check", self.out.getvalue())

    def test_gives_up_on_a_stalled_gh(self):
        # A GET that never ends would hold the watch while root runs the
        # jobs; given up, it fails as any answer serve can't have. The check
        # before any runner exists, the POST and the DELETEs share it.
        kept = getattr(session, "GH_TIMEOUT", None)
        self.addCleanup(setattr, session, "GH_TIMEOUT", kept)
        session.GH_TIMEOUT = 1
        started = time.monotonic()

        answer = session._gh(["/bin/sleep", "5"], None)

        self.assertEqual(answer.returncode, 124)
        self.assertLess(time.monotonic() - started, 4)
        self.assertEqual(kept, 30)

    def test_looks_once_more_once_the_jobs_end_and_says_what_it_finds(self):
        # It can stop nothing then; it still says so, and fails.
        gh = FakeGitHub()

        code, _ = self.serve(2, gh, looks=0, on_look=self.hijack(gh))

        shown = self.out.getvalue()
        self.assertEqual(code, 1, shown)
        self.assertFalse(self.child.cut_short)
        self.assertIn("runner 101 took job evil", shown)
        self.assertIn("had ended", shown)

    def test_ctrl_c_waits_for_root_then_removes_the_runners(self):
        gh = FakeGitHub()

        def interrupted(number):
            if number == 1:
                raise KeyboardInterrupt

        code, _ = self.serve(2, gh, looks=5, on_look=interrupted)

        self.assertEqual(code, 1)
        self.assertTrue(self.child.waited)
        self.assertEqual(len([command for command, _ in gh.calls if command[3] == "DELETE"]), 2)


class WorkTests(unittest.TestCase):
    """runner_session.py work: release.py's work folders from CI, in the
    runner user's home, which the owner can't open. Every file is read or
    written by a child process: here as the user running the tests, in
    place of the runner's user or the owner."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.work = self.root / "runner-home" / session.RELEASE_WORK_NAME
        self.work.mkdir(parents=True, mode=0o700)
        self.owner_home = self.root / "owner-home"
        self.owner_home.mkdir(mode=0o700)
        self.owner = session.Account(uid=501, gid=20, home=str(self.owner_home))
        self.out = io.StringIO()
        self.spawned = []
        # The most files each child may have open at once, if set.
        self.most_open = None

    def spawn_as(self, account, code, arguments, stdin=None, stdout=None):
        self.spawned.append(account)
        most = self.most_open
        return subprocess.Popen(
            [PYTHON_HERE, "-I", "-S", "-c", code, *arguments],
            stdin=stdin,
            stdout=stdout,
            stderr=subprocess.PIPE,
            env={"PATH": "/usr/bin:/bin", "LANG": session.LANG},
            cwd="/",
            preexec_fn=(lambda: resource.setrlimit(resource.RLIMIT_NOFILE, (most, most))) if most else None,
        )

    def work_folder(self, name="sashwire-release-abc_123", files=None):
        folder = self.work / name
        folder.mkdir(mode=0o700)
        for file, data in (files or {"Sashwire-1.0.0.zip": b"zip", "appcast.xml": b"<rss/>"}).items():
            (folder / file).write_bytes(data)
        return folder

    def act(self, action, *arguments, **options):
        return session.work(action, list(arguments), ACCOUNT, self.spawn_as, self.out, root=self.work,
                            owner=lambda home: self.owner, **options)

    def test_lists_only_release_work_folders_as_the_runner_user(self):
        self.work_folder("sashwire-release-abc_123")
        self.work_folder("sashwire-release-def")
        (self.work / "something-else").mkdir()

        code = self.act("list")

        self.assertEqual(code, 0)
        listed = re.findall(r"^(sashwire-release-\w+)  \d{4}-\d\d-\d\d \d\d:\d\d$", self.out.getvalue(), re.M)
        self.assertEqual(listed, ["sashwire-release-abc_123", "sashwire-release-def"])
        self.assertNotIn("something-else", self.out.getvalue())
        self.assertEqual(self.spawned, [ACCOUNT])

    def test_deletes_named_folders_as_the_runner_user_never_through_a_link(self):
        old = self.work_folder("sashwire-release-old")
        kept = self.work_folder("sashwire-release-kept")
        target = self.root / "not-work"
        target.mkdir()
        (target / "precious").write_text("x", encoding="utf-8")
        (self.work / "sashwire-release-link").symlink_to(target)

        code = self.act("delete", "sashwire-release-old", "sashwire-release-link")

        self.assertEqual(code, 0)
        self.assertFalse(old.exists())
        self.assertTrue(kept.exists())
        self.assertFalse((self.work / "sashwire-release-link").exists())
        self.assertTrue((target / "precious").exists())
        self.assertEqual(self.spawned, [ACCOUNT])

    def test_refuses_any_other_name(self):
        for name in ("../owner-home", "sashwire-release-", "other", "sashwire-release-a/b", "-r"):
            with self.subTest(name=name):
                self.spawned.clear()

                for action, arguments in (("delete", [name]), ("copy", [name, str(self.owner_home)])):
                    with self.assertRaises(session.SessionError):
                        self.act(action, *arguments)
                self.assertEqual(self.spawned, [])

    def test_copies_a_folders_files_to_the_owner_read_as_the_runner_user_written_as_the_owner(self):
        secret = self.owner_home / "id_ecdsa"
        secret.write_text("the owner's key", encoding="utf-8")
        folder = self.work_folder()
        (folder / "key-link").symlink_to(secret)
        (folder / "Sashwire.app").mkdir()

        code = self.act("copy", folder.name, str(self.owner_home))

        self.assertEqual(code, 0)
        copy = self.owner_home / session.RELEASE_WORK_NAME / folder.name
        self.assertEqual(sorted(path.name for path in copy.iterdir()), ["Sashwire-1.0.0.zip", "appcast.xml"])
        self.assertEqual((copy / "Sashwire-1.0.0.zip").read_bytes(), b"zip")
        self.assertEqual(stat.S_IMODE(copy.stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE((copy / "appcast.xml").stat().st_mode), 0o600)
        self.assertEqual(self.spawned, [ACCOUNT, self.owner])
        self.assertIn(str(copy), self.out.getvalue())

    def test_refuses_a_file_over_the_limit_writing_nothing(self):
        # Sparse: it takes no room, yet reads as that many bytes.
        folder = self.work_folder()
        with open(folder / "huge", "wb") as file:
            file.truncate(session.MOST_WORK_FILE + 1)

        code = self.act("copy", folder.name, str(self.owner_home))

        self.assertEqual(code, 1)
        self.assertFalse((self.owner_home / session.RELEASE_WORK_NAME / folder.name).exists())
        self.assertIn("huge", self.out.getvalue())

    def test_refuses_files_together_over_the_limit_writing_nothing(self):
        cases = {
            "one file": ({"a": b"x" * 11}, (10, 100)),
            "together": ({"a": b"x" * 10, "b": b"x" * 10}, (10, 15)),
        }
        for case, (files, most) in cases.items():
            with self.subTest(case=case):
                folder = self.work_folder(f"sashwire-release-{case.replace(' ', '_')}", files)

                code = self.act("copy", folder.name, str(self.owner_home), most=most)

                self.assertEqual(code, 1)
                self.assertFalse((self.owner_home / session.RELEASE_WORK_NAME / folder.name).exists())

    def test_the_reader_refuses_files_over_the_limits_writing_nothing(self):
        cases = {
            "one file": ({"a": b"x" * 11}, (10, 100), "a is 11 bytes"),
            "together": ({"a": b"x" * 10, "b": b"x" * 10}, (10, 15), "20 bytes in all"),
        }
        for case, (files, most, said) in cases.items():
            with self.subTest(case=case):
                folder = self.work_folder(f"sashwire-release-{case.replace(' ', '_')}", files)

                read = subprocess.run(
                    [PYTHON_HERE, "-I", "-c", session.READ_WORK, str(folder), *map(str, most)],
                    capture_output=True,
                    timeout=60,
                )

                self.assertNotEqual(read.returncode, 0)
                self.assertEqual(read.stdout, b"")
                self.assertIn(said, read.stderr.decode())

    def test_a_file_it_cant_read_fails_the_copy_and_is_never_skipped(self):
        folder = self.work_folder()
        unreadable = folder / "a-key"
        unreadable.write_bytes(b"x")
        unreadable.chmod(0)

        code = self.act("copy", folder.name, str(self.owner_home))

        self.assertEqual(code, 1)
        self.assertFalse((self.owner_home / session.RELEASE_WORK_NAME / folder.name).exists())
        self.assertIn("a-key", self.out.getvalue())

    def test_copies_every_file_with_one_open_at_a_time(self):
        # Opened all at once, files past the limit on open files would be
        # skipped, and the copy would look whole.
        files = {f"file-{number:02}": b"x" for number in range(40)}
        folder = self.work_folder(files=files)
        self.most_open = 24

        code = self.act("copy", folder.name, str(self.owner_home))

        self.assertEqual(code, 0, self.out.getvalue())
        copy = self.owner_home / session.RELEASE_WORK_NAME / folder.name
        self.assertEqual(sorted(path.name for path in copy.iterdir()), sorted(files))

    def test_copies_a_file_bigger_than_a_chunk_intact(self):
        data = os.urandom(3 * 1024 * 1024 + 7)
        folder = self.work_folder(files={"Sashwire-1.0.0.zip": data})

        code = self.act("copy", folder.name, str(self.owner_home))

        self.assertEqual(code, 0)
        copy = self.owner_home / session.RELEASE_WORK_NAME / folder.name / "Sashwire-1.0.0.zip"
        self.assertEqual(copy.read_bytes(), data)

    def test_never_copies_over_a_folder_already_there(self):
        folder = self.work_folder()
        there = self.owner_home / session.RELEASE_WORK_NAME / folder.name
        there.mkdir(parents=True)

        code = self.act("copy", folder.name, str(self.owner_home))

        self.assertEqual(code, 1)
        self.assertEqual(list(there.iterdir()), [])

    def test_the_owner_is_whoever_owns_the_home_and_never_a_system_account(self):
        home = type("Info", (), {"st_uid": 501})
        entry = type("Entry", (), {"pw_uid": 501, "pw_gid": 20, "pw_dir": "/Users/owner"})
        self.assertEqual(
            session.home_owner("/Users/owner", stat=lambda path: home, lookup=lambda uid: entry),
            session.Account(501, 20, "/Users/owner"),
        )
        for uid in (0, 499, ACCOUNT.uid):
            with self.subTest(uid=uid):
                info = type("Info", (), {"st_uid": uid})
                with self.assertRaises(session.SessionError):
                    session.home_owner(
                        "/Users/owner",
                        stat=lambda path, info=info: info,
                        lookup=lambda uid: entry,
                        runner_uid=ACCOUNT.uid,
                    )

    def test_runs_each_child_as_its_user_with_no_other_group(self):
        calls = []

        def popen(command, **options):
            calls.append((command, options))
            return "child"

        child = session.spawn_as(ACCOUNT, "pass", ["x"], popen=popen)

        self.assertEqual(child, "child")
        # The Python this run uses, resolved, never /usr/bin/python3: an
        # xcrun shim, which picks the Python to run from the runner
        # user's own cache.
        command, options = calls[0]
        calls[0] = options
        self.assertEqual(command[0], os.path.realpath(sys.executable))
        self.assertNotEqual(command[0], "/usr/bin/python3")
        self.assertFalse(os.path.islink(command[0]))
        self.assertEqual(command[1:5], ["-I", "-S", "-c", "pass"])
        self.assertEqual(calls[0]["user"], ACCOUNT.uid)
        self.assertEqual(calls[0]["group"], ACCOUNT.gid)
        self.assertEqual(calls[0]["extra_groups"], [])
        self.assertEqual(calls[0]["cwd"], "/")
        self.assertEqual(calls[0]["env"]["HOME"], ACCOUNT.home)


def other_volume(paths):
    """Code for the emptying child to run first: its lstat then says each
    of `paths` is on another device, as a volume mounted there would
    be."""
    return f"""
import os
_lstat, _mounted = os.lstat, {sorted(str(path) for path in paths)!r}

class _Elsewhere:
    def __init__(self, info):
        self._info, self.st_dev = info, info.st_dev + 1

    def __getattr__(self, name):
        return getattr(self._info, name)

def _other(path, *args, **kwargs):
    info = _lstat(path, *args, **kwargs)
    return _Elsewhere(info) if os.path.abspath(os.fsdecode(path)) in _mounted else info

os.lstat = _other
"""


class EmptyHomeTests(unittest.TestCase):
    """The child that empties the runner user's home and its temporary
    and cache folders between jobs, run for real as the user running the
    tests, on made-up folders."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        # Whatever a failed test leaves locked must still be removable.
        unlock = (
            ["/usr/bin/chflags", "-R", "nouchg"],
            ["/bin/chmod", "-R", "-N"],
            ["/bin/chmod", "-R", "u+rwX"],
        )
        for command in unlock:
            self.addCleanup(subprocess.run, [*command, str(self.root)], capture_output=True)
        self.home = self.root / "home"
        self.home.mkdir(mode=0o700)
        self.temp_folder = self.root / "T"
        self.cache_folder = self.root / "C"
        for folder in (self.temp_folder, self.cache_folder):
            folder.mkdir()
        self.outside = self.root / "outside"
        self.outside.mkdir()
        (self.outside / "precious").write_text("x", encoding="utf-8")
        self.account = session.Account(uid=os.getuid(), gid=os.getgid(), home=str(self.home))
        self.spawned = []
        # Code the emptying child runs first (other_volume).
        self.prelude = ""
        # rm goes to any depth, where shutil.rmtree may not.
        self.addCleanup(subprocess.run, ["/bin/rm", "-rf", str(self.root)], capture_output=True)

    def spawn(self, account, code, arguments, stdin=None, stdout=None):
        self.spawned.append(account)
        if code == session.EMPTY_HOME:
            code = self.prelude + code
        return subprocess.Popen(
            [PYTHON_HERE, "-I", "-S", "-c", code, *arguments],
            stdin=stdin,
            stdout=stdout,
            stderr=subprocess.PIPE,
            env={"PATH": "/usr/bin:/bin", "LANG": session.LANG},
            cwd="/",
        )

    def session(self, folders=None):
        folders = folders or [f"{self.temp_folder}/", f"{self.cache_folder}/"]
        at_jobs = self.root / "at-jobs"
        at_jobs.mkdir(exist_ok=True)
        support = self.root / "support"
        support.mkdir(exist_ok=True)
        paths = session.Paths(support, support / session.RUNNER_ARCHIVE, support / "runner", self.root / "plist")
        return session.Session(
            FakeRoot(paths),
            paths=paths,
            account=self.account,
            out=io.StringIO(),
            sleep=lambda seconds: None,
            spawn=self.spawn,
            user_folders=lambda: folders,
            at_jobs=at_jobs,
            root_uid=os.getuid(),
        )

    def empty(self, folders=None):
        self.session(folders).empty_home()

    def plant(self, path, text="planted"):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        return path

    def test_leaves_only_release_work_folders_in_the_home(self):
        self.plant(self.home / ".gitconfig", "[core]\n\tfsmonitor = touch /tmp/planted\n")
        self.plant(self.home / "Library" / "LaunchAgents" / "org.example.agent.plist")
        self.plant(self.home / "Library" / "Preferences" / "com.apple.security.plist")
        (self.home / "link-out").symlink_to(self.outside)
        locked = self.home / "locked"
        self.plant(locked / "inside")
        subprocess.run(["/bin/chmod", "+a", "everyone deny delete", str(locked)], check=True)
        frozen = self.plant(self.home / "frozen")
        os.chflags(frozen, stat.UF_IMMUTABLE)
        # Immutable, its ACL can't change until the flag is off.
        sealed = self.plant(self.home / "sealed")
        subprocess.run(["/bin/chmod", "+a", "everyone deny delete", str(sealed)], check=True)
        os.chflags(sealed, stat.UF_IMMUTABLE)
        closed = self.home / "closed"
        self.plant(closed / "inside")
        closed.chmod(0o500)
        # A name chmod could take for an option.
        dashed = self.plant(self.home / "--" / "-x")
        subprocess.run(["/bin/chmod", "+a", "everyone deny delete", str(dashed)], check=True)
        work = self.home / session.RELEASE_WORK_NAME
        kept = self.plant(work / "sashwire-release-abc_123" / "Sashwire-1.0.0.zip", "zip")
        self.plant(work / "planted-file")
        (work / "sashwire-release-link").symlink_to(self.outside)

        self.empty()

        self.assertEqual(os.listdir(self.home), [session.RELEASE_WORK_NAME])
        self.assertEqual(os.listdir(work), ["sashwire-release-abc_123"])
        self.assertEqual(kept.read_text(encoding="utf-8"), "zip")
        self.assertEqual(os.listdir(self.outside), ["precious"])
        self.assertEqual(self.spawned, [self.account])

    def test_empties_the_users_temporary_and_cache_folders(self):
        for folder in (self.temp_folder, self.cache_folder):
            self.plant(folder / "xcrun_db")
            self.plant(folder / "clang" / "ModuleCache" / "Foundation.pcm")
            (folder / "link-out").symlink_to(self.outside)

        self.empty()

        self.assertEqual(os.listdir(self.temp_folder), [])
        self.assertEqual(os.listdir(self.cache_folder), [])
        self.assertEqual(os.listdir(self.outside), ["precious"])

    def test_refuses_a_temporary_or_cache_folder_made_a_link(self):
        # The folder above them is the runner user's, so a job can swap
        # either for a link: emptying it would empty what it names.
        for folder in (self.temp_folder, self.cache_folder):
            with self.subTest(folder=folder.name):
                moved = self.root / f"{folder.name}-moved"
                folder.rename(moved)
                folder.symlink_to(self.outside)

                with self.assertRaises(session.SessionError) as raised:
                    self.empty()

                self.assertIn(str(folder), str(raised.exception))
                self.assertEqual(os.listdir(self.outside), ["precious"])
                folder.unlink()
                moved.rename(folder)

    def test_clear_makes_a_folder_made_a_link_a_real_one_again(self):
        # Only the link goes, never what it names; macOS would make the
        # folder again, mode 700, as clear does.
        for folder in (self.temp_folder, self.cache_folder):
            with self.subTest(folder=folder.name):
                folder.rmdir()
                folder.symlink_to(self.outside)

                self.session().clear()

                self.assertFalse(folder.is_symlink())
                self.assertTrue(folder.is_dir())
                self.assertEqual(stat.S_IMODE(folder.lstat().st_mode), 0o700)
                self.assertEqual(os.listdir(self.outside), ["precious"])

    def test_names_a_folder_it_refuses_quoted_for_a_shell(self):
        hostile = self.root / "T a ~;x"
        hostile.symlink_to(self.outside)

        with self.assertRaises(session.SessionError) as raised:
            self.empty([f"{hostile}/", f"{self.cache_folder}/"])

        self.assertIn(session.shell_word(str(hostile)), str(raised.exception))
        self.assertEqual(os.listdir(self.outside), ["precious"])

    def test_opens_up_what_it_removes_through_no_link(self):
        # chmod -R -N strips the ACLs of what links name, in the tree too;
        # a folder that denies deleting what is in it keeps a link there
        # past rm's first try.
        target = self.outside / "precious"
        subprocess.run(["/bin/chmod", "+a", "everyone deny write", str(target)], check=True)
        locked = self.home / "locked"
        frozen = self.plant(locked / "frozen")
        os.chflags(frozen, stat.UF_IMMUTABLE)
        (locked / "link").symlink_to(target)
        subprocess.run(["/bin/chmod", "+a", "everyone deny delete_child", str(locked)], check=True)

        self.empty()

        self.assertEqual(os.listdir(self.home), [])
        listed = subprocess.run(["/bin/ls", "-le", str(target)], capture_output=True, text=True, timeout=30)
        self.assertIn("deny write", listed.stdout)

    def test_closes_the_home_to_others(self):
        self.home.chmod(0o755)

        self.empty()

        self.assertEqual(stat.S_IMODE(self.home.stat().st_mode), 0o700)

    def test_removes_folders_deeper_than_python_recurses(self):
        top = self.home / "deep"
        top.mkdir()
        descriptor = os.open(top, os.O_RDONLY)
        for _ in range(1100):
            os.mkdir("d", dir_fd=descriptor)
            inner = os.open("d", os.O_RDONLY, dir_fd=descriptor)
            os.close(descriptor)
            descriptor = inner
        # At the bottom, past PATH_MAX, a file rm can't remove at first.
        os.close(os.open("frozen", os.O_CREAT | os.O_WRONLY, dir_fd=descriptor))
        subprocess.run(["/usr/bin/chflags", "uchg", "frozen"], check=True, preexec_fn=lambda: os.fchdir(descriptor),
                       pass_fds=(descriptor,))
        os.close(descriptor)

        self.empty()

        self.assertEqual(os.listdir(self.home), [])

    def test_removes_nothing_on_another_volume_mounted_in_a_folder(self):
        # rm -x stays on the volume of each path it's given, whatever that
        # is: a volume mounted on the path itself would be emptied.
        for folder in (self.home, self.temp_folder):
            with self.subTest(folder=folder.name):
                theirs = self.plant(folder / "mounted" / "theirs")
                other = self.plant(folder / "other")
                self.prelude = other_volume([theirs.parent])

                with self.assertRaises(session.SessionError) as raised:
                    self.empty()

                said = f"{session.shell_word(str(theirs.parent))} (another volume is mounted there)"
                self.assertIn(said, str(raised.exception))
                self.assertTrue(theirs.exists())
                self.assertFalse(other.exists())
                subprocess.run(["/bin/rm", "-rf", str(theirs.parent)], check=True)

    def test_refuses_a_release_work_folder_on_another_volume(self):
        work = self.home / session.RELEASE_WORK_NAME
        kept = self.plant(work / "sashwire-release-abc" / "x")
        planted = self.plant(work / "planted")
        self.prelude = other_volume([work])

        with self.assertRaises(session.SessionError) as raised:
            self.empty()

        said = f"{session.shell_word(str(work))} (another volume is mounted there)"
        self.assertIn(said, str(raised.exception))
        self.assertTrue(planted.exists())
        self.assertTrue(kept.exists())

    def test_removes_a_work_folder_made_a_link(self):
        target = self.outside / "work"
        self.plant(target / "sashwire-release-abc" / "x")
        (self.home / session.RELEASE_WORK_NAME).symlink_to(target)

        self.empty()

        self.assertEqual(os.listdir(self.home), [])
        self.assertTrue((target / "sashwire-release-abc" / "x").exists())


class InstalledTests(unittest.TestCase):
    """Root runs only the scripts installed where only root can change
    them, never the checkout, which whatever runs as the owner can change."""

    @staticmethod
    def lstat_with(**changes):
        """A made-up lstat: every folder root's, mode 755, every file
        root's, mode 644, but for `changes` (path: (uid, mode), or None
        for a path not there)."""
        files = {str(session.INSTALLED_SCRIPT), str(session.CHECK_SCRIPT)}

        def lstat(path):
            path = str(path)
            kind = stat.S_IFREG if path in files else stat.S_IFDIR
            uid, mode = 0, (0o644 if path in files else 0o755)
            if path in changes:
                if changes[path] is None:
                    raise FileNotFoundError(path)
                uid, mode = changes[path]
                kind = stat.S_IFMT(mode) or kind
                mode = stat.S_IMODE(mode)
            return type("Info", (), {"st_uid": uid, "st_mode": kind | mode})

        return lstat

    def test_root_runs_only_the_installed_copies(self):
        self.assertEqual(session.INSTALLED, Path("/opt/sashwire-runner-scripts"))
        self.assertEqual(session.INSTALLED_SCRIPT, session.INSTALLED / "runner_session.py")
        self.assertEqual(session.CHECK_SCRIPT, session.INSTALLED / (check_runner_user.__name__ + ".py"))
        default = inspect.signature(session.Session).parameters["check_script"].default
        self.assertEqual(default, session.CHECK_SCRIPT)

    def test_takes_an_installed_script_that_only_root_can_change(self):
        for script in (session.INSTALLED_SCRIPT, session.CHECK_SCRIPT):
            with self.subTest(script=script.name):
                session.require_installed(script, lstat=self.lstat_with())

    def test_refuses_any_other_path(self):
        for script in (Path(session.__file__), Path("/opt/sashwire-runner-scripts/../x/runner_session.py")):
            with self.subTest(script=script):
                with self.assertRaises(session.SessionError) as raised:
                    session.require_installed(script, lstat=self.lstat_with())

                self.assertIn("/opt/sashwire-runner-scripts", str(raised.exception))

    def test_refuses_a_file_or_folder_someone_else_owns_or_can_write(self):
        script = str(session.INSTALLED_SCRIPT)
        cases = {
            "file owned by a person": {script: (501, 0o644)},
            "file the group can write": {script: (0, 0o664)},
            "file anyone can write": {script: (0, 0o646)},
            "file a link": {script: (0, stat.S_IFLNK | 0o755)},
            "folder owned by a person": {str(session.INSTALLED): (501, 0o755)},
            "folder the group can write": {str(session.INSTALLED): (0, 0o775)},
            "folder a link": {str(session.INSTALLED): (0, stat.S_IFLNK | 0o755)},
            "/opt anyone can write": {"/opt": (0, 0o777)},
            "/ owned by a person": {"/": (501, 0o755)},
        }
        for case, changes in cases.items():
            with self.subTest(case=case):
                with self.assertRaises(session.SessionError):
                    session.require_installed(session.INSTALLED_SCRIPT, lstat=self.lstat_with(**changes))

    def test_root_runs_the_command_line_tools_python(self):
        # Xcode's is in /Applications, which every admin can change.
        self.assertEqual(session.PYTHON, "/Library/Developer/CommandLineTools/usr/bin/python3")

    def test_looks_at_the_interpreter_and_everywhere_it_imports_from(self):
        found = session.interpreter_paths()

        expected = [sys.executable, sys.prefix, *filter(None, sys.path), *site.getsitepackages()]
        for path in expected:
            with self.subTest(path=path):
                self.assertIn(os.path.realpath(path), found)

    def test_takes_a_python_only_root_can_change(self):
        framework = "/Library/Developer/CommandLineTools/Library/Frameworks/Python3.framework/Versions/3.9"
        python = [f"{framework}/bin/python3.9", framework, "/Library/Python/3.9/site-packages"]
        lstat = self.lstat_with(**{
            "/Library/Python/3.9/site-packages": None,
            "/Library/Python/3.9": None,
            "/Library/Python": None,
            f"{framework}/bin/python3.9": (0, stat.S_IFREG | 0o755),
        })

        session.require_installed(session.INSTALLED_SCRIPT, lstat=lstat, python=python)

    def test_checks_the_python_it_runs_when_given_none(self):
        python = os.path.realpath(sys.executable)
        lstat = self.lstat_with(**{python: (501, stat.S_IFREG | 0o755)})

        with self.assertRaises(session.SessionError) as raised:
            session.require_installed(session.INSTALLED_SCRIPT, lstat=lstat)

        self.assertIn(f"{python} must be root's", str(raised.exception))

    def test_refuses_a_python_someone_else_can_change(self):
        framework = "/Library/Developer/CommandLineTools/Library/Frameworks/Python3.framework/Versions/3.9"
        python = f"{framework}/bin/python3.9"
        xcode = "/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9"
        site_packages = "/Library/Python/3.9/site-packages"
        cases = {
            "Xcode's, in /Applications, which admins can write": (
                [f"{xcode}/bin/python3.9", xcode], {"/Applications": (0, 0o775)}, "/Applications"
            ),
            "an interpreter a person owns": ([python], {python: (501, stat.S_IFREG | 0o755)}, python),
            "a prefix the group can write": ([python, framework], {framework: (0, 0o775)}, framework),
            "a link above it": (
                [python], {"/Library/Developer": (0, stat.S_IFLNK | 0o755)}, "/Library/Developer"
            ),
            "a site-packages folder not there yet, in a person's folder": (
                [site_packages],
                {site_packages: None, "/Library/Python/3.9": None, "/Library/Python": (501, 0o755)},
                "/Library/Python",
            ),
        }
        for case, (paths, changes, named) in cases.items():
            with self.subTest(case=case):
                with self.assertRaises(session.SessionError) as raised:
                    session.require_installed(
                        session.INSTALLED_SCRIPT, lstat=self.lstat_with(**changes), python=paths
                    )

                self.assertIn(f"{named} must be root's", str(raised.exception))
                self.assertIn(session.PYTHON, str(raised.exception))

    def test_main_refuses_to_run_root_commands_from_the_checkout(self):
        # These tests run the checkout's copy. None of these reaches sudo,
        # launchctl or GitHub: the refusal comes first.
        for argv in (["jobs"], ["check", "/Users/owner"], ["work", "list"], ["clear"]):
            with self.subTest(argv=argv):
                errors = io.StringIO()
                with contextlib.redirect_stderr(errors), contextlib.redirect_stdout(io.StringIO()):
                    code = session.main(argv)

                self.assertEqual(code, session.EXIT_FAILED)
                self.assertIn("/opt/sashwire-runner-scripts", errors.getvalue())


class AgreementTests(unittest.TestCase):
    """The session starts what the workflows and RUNNER.md expect."""

    def test_same_user_home_labels_and_path(self):
        self.assertEqual(session.RUNNER_USER, workflow.RUNNER_USER)
        self.assertEqual(session.RUNNER_HOME, workflow.RUNNER_HOME)
        self.assertEqual(session.RUNNER_HOME, check_runner_user.RUNNER_HOME)
        self.assertEqual(f"[{', '.join(session.LABELS)}]", workflow.RELEASE_RUNNER)
        # GitHub names a run's workflow by its path in the repository.
        self.assertEqual(workflow.REPO_ROOT / session.RELEASE_WORKFLOW, workflow.RELEASE_WORKFLOW)

    def test_takes_release_jobs_and_no_ci_job(self):
        # A runner takes a job only if it has every label the job's
        # runs-on asks for.
        def asked(path, name):
            lines = path.read_text(encoding="utf-8").splitlines()
            return set(workflow.labels(workflow.header(workflow.job(lines, name))))

        for name in ("build", "release"):
            with self.subTest(job=name):
                self.assertTrue(asked(workflow.RELEASE_WORKFLOW, name) <= set(session.LABELS))
        self.assertFalse(asked(workflow.CI_WORKFLOW, "test") <= set(session.LABELS))
        self.assertEqual(session.RUNNER_PATH, test_runner_python.RUNNER_ENV["PATH"])
        self.assertEqual(session.CHECK_NAME, Path(check_runner_user.__file__).name)

    def test_the_docs_run_only_the_installed_copy_with_roots_python(self):
        # Each command line: PYTHON -I -S SCRIPT COMMAND. -S: no site
        # processing, so no .pth file runs before the script's own checks.
        command = re.compile(r"(\S+) ((?:-[A-Za-z]+ )+)(\S*runner_session\.py) (serve|jobs|check|work|clear)\b")
        scripts = (Path(session.__file__), Path(check_runner_user.__file__))
        docs = (DOCS / "RUNNER.md", DOCS / "RELEASING.md", *scripts)
        for doc in docs:
            with self.subTest(doc=doc.name):
                found = command.findall(doc.read_text(encoding="utf-8"))
                self.assertTrue(found)
                self.assertEqual({path for _, _, path, _ in found}, {str(session.INSTALLED_SCRIPT)})
                self.assertEqual({python for python, _, _, _ in found}, {session.PYTHON})
                self.assertEqual({flags for _, flags, _, _ in found}, {"-I -S "})

    def test_when_a_job_cant_start_the_owner_runs_only_fixed_commands(self):
        text = (DOCS / "RUNNER.md").read_text(encoding="utf-8")
        section = text.split("### When a job can't start", 1)[1].split("\n## ", 1)[0]
        clear = f"sudo {session.PYTHON} -I -S {session.INSTALLED_SCRIPT} clear"
        # Only clear, and commands on no name a job chose; PATH, which
        # runner_session prints quoted, is quoted here too.
        allowed = {clear, f"sudo {session.UMOUNT} 'PATH'", f"sudo crontab -r -u {session.RUNNER_USER}",
                   "sudo atq", "sudo atrm NUMBER"}
        blocks = re.findall(r"```sh\n(.*?)```", section, re.S)
        commands = {re.sub(r"\s+#.*", "", line).strip() for block in blocks for line in block.splitlines()}
        prose = re.sub(r"```sh\n.*?```", "", section, flags=re.S)
        commands |= {" ".join(span.split()) for span in re.findall(r"`([^`]+)`", prose)}
        commands = {command for command in commands if "sudo" in command or "rm " in command}
        self.assertIn(clear, commands)
        self.assertLessEqual(commands, allowed)
        self.assertNotIn("chmod -R -N", text)

    def test_runner_md_installs_the_scripts_and_closes_cron_and_at(self):
        deny_files = ("cron.deny", "at.deny")
        text = (DOCS / "RUNNER.md").read_text(encoding="utf-8")
        install = (
            f"sudo install -o root -g wheel -m 644 scripts/runner_session.py scripts/{session.CHECK_NAME} "
            f"{session.INSTALLED}/"
        )
        expected = [
            install,
            f"sudo install -d -o root -g wheel -m 755 {session.INSTALLED}",
            *(f"echo {session.RUNNER_USER} | sudo tee -a /usr/lib/cron/{name}" for name in deny_files),
        ]
        for line in expected:
            with self.subTest(line=line):
                self.assertTrue(line in text, line)

    def test_the_release_work_folder_is_the_one_release_yml_makes(self):
        text = workflow.RELEASE_WORKFLOW.read_text(encoding="utf-8")
        self.assertIn(f'mkdir -p -m 700 "$HOME/{session.RELEASE_WORK_NAME}"', text)
        self.assertEqual(session.RUNNER_WORK, Path(session.RUNNER_HOME) / session.RELEASE_WORK_NAME)

    def test_runner_md_pins_the_same_runner_archive(self):
        text = (DOCS / "RUNNER.md").read_text(encoding="utf-8")
        for pinned in (f"{session.RUNNER_SHA256}  {session.RUNNER_ARCHIVE}",
                       f"/v{session.RUNNER_VERSION}/{session.RUNNER_ARCHIVE}", str(session.SUPPORT)):
            with self.subTest(pinned=pinned):
                self.assertTrue(pinned in text, f"RUNNER.md doesn't give {pinned}")
        self.assertRegex(session.RUNNER_SHA256, re.compile(r"^[0-9a-f]{64}$"))


if __name__ == "__main__":
    unittest.main()
