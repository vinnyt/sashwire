"""Tests for .github/workflows/release.yml, read as text. Run:
python3 -I -m unittest discover -s scripts -p 'test_release_workflow.py'

Stdlib only, so this reads just the shapes the workflow uses: top-level
and job-level blocks, and each job's list of steps, each with name, id,
uses, with, if, env and a `run: |` script.
"""

import hashlib
import re
import shutil
import subprocess
import tempfile
import textwrap
import typing
import unittest
from pathlib import Path, PurePosixPath

import build_app
import release
import sparkle_bundle
import sparkle_tools

REPO_ROOT = Path(__file__).resolve().parent.parent
WORKFLOWS = REPO_ROOT / ".github" / "workflows"
SCRIPTS = REPO_ROOT / "scripts"
RELEASE_WORKFLOW = WORKFLOWS / "release.yml"
CI_WORKFLOW = WORKFLOWS / "ci.yml"
RELEASING = REPO_ROOT / "docs" / "RELEASING.md"

# Every action, pinned to the commit its release tag names (v7.0.1,
# v7.0.2, v8.0.2): a moved tag can't change what runs.
CHECKOUT = "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1"
UPLOAD_ARTIFACT = "actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9"
DOWNLOAD_ARTIFACT = "actions/download-artifact@9000827ccba6bdab643e8b6fd33ac0654aef8333"
PINNED = re.compile(r"[a-z-]+/[a-z-]+@[0-9a-f]{40}")
# The release job hands the published files to github-release in this
# artifact.
ARTIFACT = "release"
# The build job hands the release job what --prebuilt takes (both
# executables and Sparkle, release.py's _check_prebuilt), archived outside
# .build, in this artifact. The release job checks the archive's SHA-256,
# which the build job records as its output, then unpacks it.
BUILD_ARTIFACT = "build"
BUILD_ARCHIVE = '"$RUNNER_TEMP/sashwire-build.tar"'
PREBUILT_ITEMS = (build_app.APP_PRODUCT, build_app.CLI_PRODUCT, sparkle_bundle.FRAMEWORK)
BUILD_OUTPUT = "sha256: ${{ steps.build.outputs.sha256 }}"
BUILD_SHA256 = "${{ needs.build.outputs.sha256 }}"
DOWNLOADED_ARCHIVE = '"$RUNNER_TEMP/build/sashwire-build.tar"'
PREBUILT = '"$RUNNER_TEMP/prebuilt"'
# GitHub runs a `shell: bash` script as this, with the script's path last.
GITHUB_BASH = ("/bin/bash", "--noprofile", "--norc", "-eo", "pipefail")
SECRET_NAMES = {
    "DEVELOPER_ID_P12",
    "DEVELOPER_ID_P12_PASSWORD",
    "NOTARY_API_KEY",
    "NOTARY_API_KEY_ID",
    "NOTARY_API_ISSUER",
    "SPARKLE_PRIVATE_KEY",
    "R2_ACCESS_KEY_ID",
    "R2_SECRET_ACCESS_KEY",
    "R2_ACCOUNT_ID",
}
# The Cloudflare account the update bucket is in, which names its S3 URL.
# Not a credential, but no file in the repository holds it, and it is a
# secret only so that GitHub masks it in every log line: a variable's
# value shows in each step's env, and curl's errors may name the host.
# Like every secret, it reaches a step only as its env entry, never inside
# a script, where GitHub would paste it before bash reads it (zizmor's
# template-injection). Two steps hold it: R2 account, which checks it
# before any key is on the runner, and Release, which passes it to
# release.py as --r2-account.
ACCOUNT_SECRET = "R2_ACCOUNT_ID"
ACCOUNT_VALUE = "${{ secrets.R2_ACCOUNT_ID }}"
ACCOUNT_ENTRY = f"          {ACCOUNT_SECRET}: {ACCOUNT_VALUE}"
# Every secret's env entries: one each, but the account's two.
SECRET_ENTRIES = [*SECRET_NAMES, ACCOUNT_SECRET]
VARS_CONTEXT = re.compile(r"\bvars\b", re.IGNORECASE)
# What R2 account runs: the secret's guard, then its format, never its
# value, in the error.
ACCOUNT_CHECK = (
    'if [ -z "$R2_ACCOUNT_ID" ]; then',
    'echo "::error::Secret R2_ACCOUNT_ID is empty or not set"',
    "exit 1",
    "fi",
    'if ! [[ "$R2_ACCOUNT_ID" =~ ^[0-9a-f]{32}$ ]]; then',
    'echo "::error::Secret R2_ACCOUNT_ID isn\'t 32 lowercase hex digits"',
    "exit 1",
    "fi",
)
# The IDs aren't secret, and release.py takes them as arguments; nor is
# the account, which is a secret only to be masked.
RELEASE_STEP_SECRETS = {"NOTARY_API_KEY_ID", "NOTARY_API_ISSUER", ACCOUNT_SECRET}
# The Mac keeps it beside the bucket's token, in the login keychain's
# sashwire-r2 items, set once with `security` prompting for the value.
# RELEASING's r2_account_id prints it, or fails with ACCOUNT_REFUSED
# unless it is 32 lowercase hex digits. Whatever reaches the bucket calls
# it first, before the token is on disk, into r2_account, and goes on
# only if it succeeds, passing it to release.py as --r2-account.
SECURITY = "/usr/bin/security"
KEYCHAIN_SETUP = f"{SECURITY} add-generic-password -U -s sashwire-r2 -a account-id -w"
KEYCHAIN_LOOKUP = "find-generic-password -s sashwire-r2 -a account-id -w"
ACCOUNT_HELPER = "r2_account_id() {"
ACCOUNT_REFUSED = "The keychain's sashwire-r2 account-id isn't 32 lowercase hex digits"
KEYCHAIN_READ = "r2_account=$(r2_account_id) &&"
KEYCHAIN_ACCOUNT = '"$r2_account"'
# Made up, and built here: no tracked file holds an account ID.
ACCOUNT_ID = "0123456789abcdef" * 2
# The curl config's writer, run once the account checks out.
WRITE_TOKEN = 'r2_config "$auth_dir" &&'

# Files the job writes secrets to, as the workflow's shell names them.
KEYCHAIN = '"$RUNNER_TEMP/release.keychain-db"'
P12 = '"$RUNNER_TEMP/developer-id.p12"'
NOTARY_KEY = '"$RUNNER_TEMP/notary.p8"'
SPARKLE_KEY = '"$RUNNER_TEMP/sparkle.key"'
# curl's config holding the bucket's token (release.py --updates-auth).
UPDATES_AUTH = '"$RUNNER_TEMP/r2.curlrc"'
# The bucket's token, written into UPDATES_AUTH only: R2's access key ID
# and secret, each lowercase hex of its length.
BUCKET_SECRETS = ("R2_ACCESS_KEY_ID", "R2_SECRET_ACCESS_KEY")
BUCKET_SECRET_LENGTHS = {"R2_ACCESS_KEY_ID": 32, "R2_SECRET_ACCESS_KEY": 64}
# Where release.py copies the zip and the feed it published, and the
# folder the release job uploads.
PUBLISHED = '"$RUNNER_TEMP/github-release"'
# Where release.py makes its work folder (TMPDIR) on the Mac.
WORK_ROOT = '"$HOME/.sashwire-release-work"'
# What a release used to reach the site repository with (CAS-101): a
# deploy key in an SSH agent, and a clone.
SITE_TRACES = ("SITE_DEPLOY_KEY", "SITE_HOST_KEY", "ssh-agent", "ssh-add", "git clone", "agent.")

# CI and releases build on Xcode 27.2 (27B52), the Xcode that built 0.1.0
# on the owner's Mac. macos-26's newest Xcode, 26.6, fails the universal
# build on the lint plugins ("reference to a missing target"), so the
# v0.2.0 release stopped at its build. Every Mac job, CI's and the
# release's, runs on GitHub's standard xcode-27 image, free for public
# repositories. Xcode 27.2 isn't that image's default, so each job's
# toolchain step selects Xcode_27.2.app first, then checks the version, so
# another Xcode stops the job.
MAC_RUNNER = "xcode-27"
SELECT_XCODE = "sudo xcode-select --switch /Applications/Xcode_27.2.app"
# github-release, which holds no key, runs on GitHub's Linux image.
LINUX_RUNNER = "ubuntu-24.04"
# What a job may ask for: one of GitHub's own images, where each job gets
# a new virtual machine that is gone when it ends.
GITHUB_RUNNERS = ([MAC_RUNNER], [LINUX_RUNNER])
# Labels of self-hosted runners: `self-hosted`, which each has, and
# `sashwire-release`, which this repository's release runners once had.
# No line of any workflow names either, in any case, comments included.
SELF_HOSTED_LABELS = ("self-hosted", "sashwire-release")
# With it, xcrun and the /usr/bin tools it stands in for (python3, git,
# strip) skip its lookup cache, in the per-user temporary folder, which
# sandboxed SwiftPM manifests and plugins can write. Only the build job
# runs package code, so only it needs it.
NO_XCRUN_CACHE = 'xcrun_nocache: "1"'
BUILD_JOB_ENV = ["      " + NO_XCRUN_CACHE]
CHECK_XCODE = (
    "xcode=$(xcodebuild -version | sed -n 1p)",
    'if [ "$xcode" != "Xcode 27.2" ]; then',
)
# The release job, which runs no xcodebuild, reads the version from the
# selected Xcode's version.plist instead.
CHECK_XCODE_VERSION = (
    'xcode=$(plutil -extract CFBundleShortVersionString raw "$(xcode-select -p)/../version.plist")',
    'if [ "$xcode" != "27.2" ]; then',
)
# Programs that build or run Swift package code: SwiftPM (`swift package
# resolve` compiles and runs package manifests), its executables, the
# compiler and xcodebuild. The release job, which holds the keys, runs
# none (CAS-105).
SWIFT_TOOLS = {
    "swift",
    "swift-build",
    "swift-package",
    "swift-run",
    "swift-test",
    "swiftc",
    "xcodebuild",
}
# Where the release job's Sparkle tools step puts sign_update, fetched
# from Sparkle's pinned archive, and what release.py --sign-update gets.
SPARKLE_FOLDER = '"$RUNNER_TEMP/sparkle"'
SIGN_UPDATE = f'"$RUNNER_TEMP/sparkle/{sparkle_tools.TOOL}"'
# release.py --build-only's build (build_app.build), one per product.


def _release_builds():
    """The swift build commands release.py --build-only runs, as script
    lines in the checkout ($GITHUB_WORKSPACE)."""
    commands = []

    def run(command, **_):
        commands.append(command)
        return subprocess.CompletedProcess(command, 0, stdout="bin\n", stderr="")

    checkout = Path("$GITHUB_WORKSPACE")
    build_app.build(run, checkout, release.RELEASE_CONFIGURATION, build_app.Arch.UNIVERSAL)
    return tuple(
        " ".join(f'"{word}"' if word.startswith("$") else word for word in command)
        for command in commands
        if "--show-bin-path" not in command
    )


# CI runs exactly these, so a tag is never the first time they run.
UNIVERSAL_BUILDS = _release_builds()

# A step's env entry that maps a secret to a variable of the same name:
# the only way the workflow may name the secrets context.
# GitHub's contexts ignore case, so these do too.
SECRET_ENTRY = re.compile(r" {10}([A-Z0-9_]+): \$\{\{ secrets\.\1 \}\}", re.IGNORECASE)
SECRETS_CONTEXT = re.compile(r"\bsecrets\b", re.IGNORECASE)
SECRET_VALUE = re.compile(r"\$\{\{ secrets\.([A-Z0-9_]+) \}\}", re.IGNORECASE)
USES = re.compile(r"^\s*(?:- )?uses:\s*(\S+)")
# What an `echo` prints: its arguments, up to the next command.
ECHOED = re.compile(r"\becho\b([^;|&]*)")
# A step that uses secrets starts by checking each, in this shape.
GUARD = re.compile(r'if \[ -z "\$([A-Z0-9_]+)" \]; then')
GUARD_LINES = ('echo "::error::Secret {} is empty or not set"', "exit 1", "fi")
# Then the bucket's, in this shape: a value's format, never the value.
FORMAT = re.compile(r'if ! \[\[ "\$([A-Z0-9_]+)" =~ \^\[0-9a-f\]\{([0-9]+)\}\$ \]\]; then')
FORMAT_LINES = ('echo "::error::Secret {} isn\'t {} lowercase hex digits"', "exit 1", "fi")
# The environment checks below are a lint, not a shell parser. They read
# each script line alone, so a command continued onto the next line or a
# heredoc's text isn't followed, and they ignore quoting, so a quoted `;`
# or `#` splits or ends a line too. They know only the commands named
# here; review a step that runs anything else with a secret.
#
# Where a line splits into simple commands: lists, pipes, groups,
# subshells and command substitutions; a `|` in `>|` is a redirection.
COMMAND_BREAK = re.compile(r"[;&(){}`]|(?<!>)\|")
# Stand-ins for a quoted or escaped < and >, which redirect nothing.
QUOTED_ANGLES = str.maketrans("<>", "\x01\x02")
ANGLES = str.maketrans("\x01\x02", "<>")
# Words before a simple command's program: reserved words and
# assignments, and wrappers that run the words after them.
RESERVED_WORDS = {"!", "coproc", "if", "then", "elif", "else", "do", "while", "until"}
ASSIGNMENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=.*")
# Shells, which a wrapper can be, and their options that take a value.
SHELLS = {"bash", "sh", "zsh"}
SHELL_VALUES = {"-o", "+o", "-O", "+O", "--rcfile", "--init-file"}
# Each wrapper, by basename: its options that take a value (skipped with
# it), and how many operands come before the command it runs (timeout's
# duration). In a cluster, as getopt reads it, the first such option
# takes the rest of the cluster (`-uroot`), or the next word when last
# (`-Eu root`).
WRAPPERS = {
    "arch": ({"-arch", "-d", "-e"}, 0),
    "bash": (SHELL_VALUES, 0),
    "builtin": (set(), 0),
    "caffeinate": ({"-t", "-w"}, 0),
    "command": (set(), 0),
    "eval": (set(), 0),
    "exec": ({"-a"}, 0),
    "nice": ({"-n"}, 0),
    "nohup": (set(), 0),
    "sh": (SHELL_VALUES, 0),
    "sudo": ({"-C", "-D", "-g", "-h", "-p", "-R", "-r", "-T", "-t", "-U", "-u"}, 0),
    "time": ({"-f", "-o"}, 0),
    "timeout": ({"-k", "-s", "--kill-after", "--signal"}, 1),
    "trap": (set(), 0),
    "xargs": ({"-E", "-I", "-J", "-L", "-n", "-P", "-R", "-S", "-s"}, 0),
    "zsh": (SHELL_VALUES, 0),
}
# Short options given together, such as curl's -sSfLo.
SHORT_FLAGS = re.compile(r"-[A-Za-z]+")
# A redirection, with its file in the same word or the next: output for
# `>`, `>>`, `>|` and `<>`. An output one may follow a word directly
# (`printf x>key`).
REDIRECTION = re.compile(r"[0-9]*(<>|<<?<?|>\||>>?)(.*)")
JOINED_OUTPUT = re.compile(r"([^<>]+)((?:<>|>\||>>?).*)")
# Commands that print every variable, with a secret's value: env and
# printenv, and a lookup of either (`$(which env)`); set, export and the
# like with no operands or only listing flags; and set -x, which prints
# each command with its values.
ENVIRONMENT_PRINTERS = {"env", "printenv"}
LOOKUPS = {"type", "whence", "whereis", "which"}
VARIABLE_LISTERS = {"declare", "export", "readonly", "set", "typeset"}
LISTING_FLAGS = re.compile(r"-[px]+")
# Commands that write a file other than through a redirection: with any
# operand (None), or with one of these options, given alone, with its
# value joined (`--output=key`, `-i.bak`) or, for a one-letter option,
# in a cluster (`curl -sSfLo key`).
FILE_WRITERS = {
    "base64": ("-o", "--output"),
    "cp": None,
    "curl": ("-o", "--output", "-O", "--remote-name"),
    "dd": ("of=",),
    "ditto": None,
    "gpg": ("-o", "--output"),
    "install": None,
    "ln": None,
    "mkdir": None,
    "mv": None,
    "openssl": ("-out",),
    "plutil": ("-o",),
    "rsync": None,
    "security": ("create-keychain", "export"),
    "sed": ("-i", "--in-place"),
    "tar": ("-c", "-x", "--create", "--extract"),
    "tee": None,
    "touch": None,
}


class Command(typing.NamedTuple):
    """A simple command: the basename of the program it runs ("" when
    there is none), its arguments, the files it redirects output into,
    and whether a shell wrapping it traces (`bash -x`)."""

    program: str
    arguments: list
    outputs: list
    traced: bool


def _option_value(word, values):
    """The value a wrapper's option word takes, as getopt reads it: None
    for none, the rest of the cluster after the first option that takes
    one (`-uroot`), or "" when that option is last and the value is the
    next word (`-Eu root`). `values` are the options that take one."""
    if word.startswith("--"):
        name, joined, value = word.partition("=")
        return (value if joined else "") if name in values else None
    if word in values:
        return ""
    for index, letter in enumerate(word[1:]):
        if word[0] + letter in values:
            return word[index + 2 :]
    return None


def _wrapped(words, start):
    """Where the command after the wrapper at `start` begins, past its
    options, their values and its operands; and whether the wrapper is a
    shell that traces (-x, or -o xtrace)."""
    wrapper = PurePosixPath(words[start]).name
    values, operands = WRAPPERS[wrapper]
    shell = wrapper in SHELLS
    traced = False
    start += 1
    while start < len(words):
        word = words[start]
        if word == "--":
            start += 1
            break
        if not word.startswith("-") and not (shell and word.startswith("+")):
            break
        start += 1
        if shell and not word.startswith("--"):
            # As bash reads it: each -o or -O in a cluster takes the next
            # word, and the cluster goes on (`-eox pipefail`).
            letters = word[1:]
            count = sum(word[0] + letter in values for letter in letters)
            taken = words[start : start + count]
            start += count
            tracing = "x" in letters or ("o" in letters and "xtrace" in taken)
            traced = traced or (word.startswith("-") and tracing)
            continue
        if _option_value(word, values) == "":
            start += 1
    return start + operands, traced


def _shell_text(line):
    """`line` up to its comment (`#` starting a word, outside quotes),
    with each quoted or escaped < and > swapped for a stand-in."""
    text, quote, escaped = [], None, False
    for char in line:
        if escaped:
            escaped = False
            char = char.translate(QUOTED_ANGLES)
        elif char == "\\" and quote != "'":
            escaped = True
        elif quote is not None:
            if char == quote:
                quote = None
            char = char.translate(QUOTED_ANGLES)
        elif char in "'\"":
            quote = char
        elif char == "#" and (not text or text[-1].isspace()):
            break
        text.append(char)
    return "".join(text)


def _split_joined(words):
    """`words`, unquoted, with an output redirection joined to the word
    before it given as a word of its own."""
    for word in words:
        joined = JOINED_OUTPUT.fullmatch(word)
        if joined is not None and not REDIRECTION.fullmatch(word):
            yield joined.group(1).strip("'\"\\")
            yield joined.group(2).strip("'\"\\")
        else:
            yield word.strip("'\"\\")


def simple_commands(line):
    """Each simple command in a shell line, as a Command, past reserved
    words, assignments and wrappers."""
    for part in COMMAND_BREAK.split(_shell_text(line)):
        words, outputs = [], []
        raw = part.split()
        # In [[ ]], < and > compare.
        test = next((word for word in raw if word not in RESERVED_WORDS), "") == "[["
        given = iter(_split_joined(raw))
        for word in given:
            redirection = None if test else REDIRECTION.fullmatch(word)
            if redirection is None:
                words.append(word.translate(ANGLES))
                continue
            target = redirection.group(2) or next(given, "")
            operator = redirection.group(1)
            if (operator.startswith(">") or operator == "<>") and target:
                outputs.append(target.strip("'\"\\").translate(ANGLES))
        start, traced = 0, False
        while start < len(words):
            if words[start] in RESERVED_WORDS or ASSIGNMENT.fullmatch(words[start]):
                start += 1
            elif PurePosixPath(words[start]).name in WRAPPERS:
                start, tracing = _wrapped(words, start)
                traced = traced or tracing
            else:
                break
        program = PurePosixPath(words[start]).name if start < len(words) else ""
        yield Command(program, words[start + 1 :], outputs, traced)


def shows_environment(arguments):
    """ps prints each process's environment: with E among its options, or
    e among BSD-style ones, given first without a dash (`ps eww`)."""
    bsd = arguments[:1] if arguments and arguments[0].isalpha() else []
    dashed = [word for word in arguments if word.startswith("-") and not word.startswith("--")]
    return any("e" in word for word in bsd) or any("E" in word for word in dashed)


def prints_environment(line):
    """The line runs a command that prints the environment, or every
    variable: a secret's value with them."""
    for command in simple_commands(line):
        program, arguments = command.program, command.arguments
        if command.traced or program in ENVIRONMENT_PRINTERS:
            return True
        looked_up = {PurePosixPath(word).name for word in arguments}
        if program in LOOKUPS and looked_up & ENVIRONMENT_PRINTERS:
            return True
        if program == "ps" and shows_environment(arguments):
            return True
        if program in VARIABLE_LISTERS and all(
            LISTING_FLAGS.fullmatch(word) for word in arguments
        ):
            return True
        tracing = [word for word in arguments if word.startswith("-") and "x" in word]
        if program == "set" and (tracing or "xtrace" in arguments):
            return True
        flags = "".join(word[1:] for word in arguments if word.startswith("-"))
        if program == "shopt" and "s" in flags and "o" in flags and "xtrace" in arguments:
            return True
    return False


def runs_swift(line):
    """The line runs one of SWIFT_TOOLS: as a simple command's program or
    as any of its words, so `xcrun swift`, `env -i … swift` and
    `$(xcrun -f swift)` count too."""
    for command in simple_commands(line):
        words = [command.program, *command.arguments]
        if any(PurePosixPath(word).name in SWIFT_TOOLS for word in words):
            return True
    return False


def _given(option, word):
    """`word` gives `option`: alone, with its value joined, or (a
    one-letter option) in a cluster of short options."""
    if word.startswith(option):
        return True
    short = len(option) == 2 and option.startswith("-")
    return short and SHORT_FLAGS.fullmatch(word) is not None and option[1] in word[1:]


def writes_file(line):
    """The line writes a file: a redirection other than to /dev/null or a
    stream, or a command that writes one."""
    for command in simple_commands(line):
        if any(output != "/dev/null" for output in command.outputs):
            return True
        if command.program not in FILE_WRITERS:
            continue
        options = FILE_WRITERS[command.program]
        arguments = command.arguments
        if options is None and any(not word.startswith("-") for word in arguments):
            return True
        if options is not None and any(
            _given(option, word) for option in options for word in arguments
        ):
            return True
    return False


def step_shells(lines):
    """The lines that set a step's shell, which would override the
    workflow's bash, the shell the checks above read scripts as."""
    return [
        line
        for line in lines
        if _indent(line) == STEP_KEY_INDENT and line.strip().startswith("shell:")
    ]


# Indentation of a step's keys, and of its env entries and script lines.
STEP_KEY_INDENT = 8
STEP_BODY_INDENT = 10


def _indent(line):
    return len(line) - len(line.lstrip(" "))


def _is_comment(line):
    return line.strip().startswith("#")


def block(lines, header):
    """The lines under `header` (a whole line, such as "on:"), up to the
    next line that isn't a comment and is indented no deeper."""
    depth = _indent(header)
    body = []
    for line in lines[lines.index(header) + 1 :]:
        if line.strip() and not _is_comment(line) and _indent(line) <= depth:
            break
        body.append(line)
    return body


def _content(lines):
    """`lines` without blank lines and comments."""
    return [line for line in lines if line.strip() and not _is_comment(line)]


def job(lines, name):
    """The lines of the job `name`."""
    return block(lines, f"  {name}:")


# Any line that sets runs-on, at any depth, its key quoted or not.
_RUNS_ON_KEY = re.compile(r"""\s*["']?runs-on["']?\s*:""")
# The only runs-on labels() reads: a job's `runs-on: a` or `runs-on: [a, b]`.
_LABEL = r"[A-Za-z0-9._-]+"
_RUNS_ON = re.compile(rf"    runs-on: (?:({_LABEL})|\[\s*({_LABEL}(?:\s*,\s*{_LABEL})*)\s*\])")


def labels(job_lines):
    """The labels a job's `runs-on: a` or `runs-on: [a, b]` asks for.
    ValueError unless `job_lines` set runs-on once, in one of those forms:
    not a block list, a group, an expression, quotes or a comment."""
    found = [line for line in job_lines if _RUNS_ON_KEY.match(line)]
    if len(found) != 1:
        raise ValueError(f"not one runs-on: {found}")

    match = _RUNS_ON.fullmatch(found[0])
    if not match:
        raise ValueError(f"a runs-on these tests can't read: {found[0]!r}")

    one, listed = match.groups()
    return [one] if one else re.split(r"\s*,\s*", listed)


def header(job_lines):
    """A job's lines before its steps."""
    return job_lines[: job_lines.index("    steps:")]


def steps(lines):
    """The steps of the job whose `lines` these are, in order, each
    parsed by _step."""
    items = []
    for line in block(lines, "    steps:"):
        if line.startswith("      - "):
            items.append([line.replace("- ", "  ", 1)])
        elif items:
            items[-1].append(line)
    return [_step(item) for item in items]


def _step(item):
    """A step as a dict: scalars (name, id, uses, if) as strings, env and
    with as dicts, run as the script's lines, and lines as its text
    without the comments around it."""
    step = {"env": {}, "with": {}, "run": [], "lines": []}
    key = None
    for line in item:
        in_script = key == "run" and (not line.strip() or _indent(line) > STEP_KEY_INDENT)
        if in_script:
            step["run"].append(line[STEP_BODY_INDENT:])
            step["lines"].append(line)
            continue
        if not line.strip() or _is_comment(line):
            continue

        step["lines"].append(line)
        name, _, value = line.strip().partition(":")
        value = value.split(" #")[0].strip()
        if _indent(line) == STEP_KEY_INDENT:
            key = name
            if name == "run" and value != "|":
                step["run"] = [value]
            elif value and name != "run":
                step[name] = value
        elif isinstance(step.get(key), str):
            # A folded scalar, such as ci.yml's `if: >-`, goes on below.
            step[key] += " " + line.strip()
        else:
            step[key][name] = value
    return step


def _uncommented(lines):
    """`lines` without a trailing comment each."""
    return [line.split(" #")[0] for line in lines]


def secret_env(step):
    """The step's env names whose value is a secret."""
    return {name for name, value in step["env"].items() if SECRET_VALUE.fullmatch(value)}


def script(step):
    """The step's script as one string, with line continuations joined."""
    return "\n".join(step["run"]).replace("\\\n", " ")


def find_step(all_steps, text):
    """The one step whose script contains `text`."""
    found = [step for step in all_steps if text in script(step)]
    if len(found) != 1:
        raise AssertionError(f"{len(found)} steps run {text!r}, not 1")
    return found[0]


def uses(lines):
    """Every action the workflow's `lines` use."""
    return [match.group(1) for match in map(USES.match, lines) if match]


def stray_secrets(lines):
    """The lines, as (number, line), that name the secrets context other
    than as a step's `NAME: ${{ secrets.NAME }}` entry: `secrets.X` in an
    `if:`, `secrets['X']`, `toJSON(secrets)` and the like, in any case.
    Comments count too: GitHub expands `${{ }}` in a script's comments."""
    return [
        (number, line)
        for number, line in enumerate(lines, start=1)
        if SECRETS_CONTEXT.search(line) and not SECRET_ENTRY.fullmatch(line)
    ]


class ReleaseWorkflowTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.text = RELEASE_WORKFLOW.read_text(encoding="utf-8")
        cls.lines = cls.text.splitlines()
        cls.build_job = job(cls.lines, "build")
        cls.build_steps = steps(cls.build_job)
        cls.build = find_step(cls.build_steps, "scripts/release.py --build-only")
        cls.release_job = job(cls.lines, "release")
        cls.steps = steps(cls.release_job)
        cls.built = find_step(cls.steps, "$BUILD_SHA256")
        cls.release = find_step(cls.steps, "scripts/release.py --prebuilt")
        cls.cleanup = find_step(cls.steps, "security delete-keychain")
        cls.live = find_step(cls.steps, "scripts/release.py --wait-live")
        cls.github_release_job = job(cls.lines, "github-release")
        cls.github_release_steps = steps(cls.github_release_job)

    def every_step(self):
        return self.build_steps + self.steps + self.github_release_steps

    def secret_steps(self):
        found = [step for step in self.steps if secret_env(step)]
        self.assertTrue(found, "no step uses a secret")
        return found

    def after_cleanup(self):
        return self.steps[self.steps.index(self.cleanup) + 1 :]

    def test_github_release_runs_on_githubs_runner_one_at_a_time(self):
        # It holds no key and needs no Mac: a Linux machine of its own.
        github_release = header(self.github_release_job)
        self.assertEqual(labels(github_release), [LINUX_RUNNER])
        concurrency = _content(block(self.github_release_job, "    concurrency:"))
        self.assertEqual(
            concurrency, ["      group: github-release", "      cancel-in-progress: false"]
        )

    # 1
    def test_runs_only_on_v_tags_one_at_a_time(self):
        self.assertEqual(_content(block(self.lines, "on:")), ["  push:", "    tags: ['v*']"])
        self.assertEqual(_content(block(self.lines, "permissions:")), ["  contents: read"])

        jobs = [line for line in _content(block(self.lines, "jobs:")) if _indent(line) == 2]
        self.assertEqual(jobs, ["  build:", "  release:", "  github-release:"])
        release = header(self.release_job)
        # 90 minutes covers notarization's one-hour limit and the rest.
        expected = (
            "needs: build",
            "runs-on: " + MAC_RUNNER,
            "environment: release",
            "timeout-minutes: 90",
        )
        for line in expected:
            with self.subTest(line=line):
                self.assertIn("    " + line, release)
        for name, lines in (("release", self.release_job), ("release-build", self.build_job)):
            with self.subTest(job=name):
                concurrency = _content(block(lines, "    concurrency:"))
                expected = [f"      group: {name}", "      cancel-in-progress: false"]
                self.assertEqual(concurrency, expected)

    def test_only_github_release_may_write_and_it_holds_no_key(self):
        # The release job keeps the workflow's contents: read; build says
        # so itself.
        self.assertFalse([line for line in self.release_job if "permissions:" in line])
        self.assertEqual(self.text.count("permissions:"), 3)
        self.assertEqual(self.text.count("contents: write"), 1)

        github_release = header(self.github_release_job)
        permissions = _content(block(github_release, "    permissions:"))
        self.assertEqual(_uncommented(permissions), ["      contents: write"])
        for line in ("needs: release", "runs-on: " + LINUX_RUNNER):
            with self.subTest(line=line):
                self.assertIn("    " + line, github_release)
        self.assertFalse([line for line in github_release if "environment:" in line])
        named = [line for line in self.github_release_job if SECRETS_CONTEXT.search(line)]
        self.assertEqual(named, [])

    # 2
    def test_the_build_job_holds_no_key(self):
        # SwiftPM and its build plugins run here: no environment, no
        # secret, nothing that names the secrets context (comments
        # included), and read-only access.
        build = header(self.build_job)
        self.assertIn("    runs-on: " + MAC_RUNNER, build)
        self.assertFalse([line for line in build if "environment:" in line])
        self.assertEqual([line for line in self.build_job if SECRETS_CONTEXT.search(line)], [])
        for step in self.build_steps:
            with self.subTest(step=step.get("name") or step.get("uses")):
                self.assertFalse(secret_env(step))
        permissions = _content(block(build, "    permissions:"))
        self.assertEqual(_uncommented(permissions), ["      contents: read"])
        self.assertEqual(_content(block(build, "    outputs:")), ["      " + BUILD_OUTPUT])

    def test_only_the_release_job_holds_secrets(self):
        entries = [SECRET_ENTRY.fullmatch(line) for line in self.release_job]
        self.assertCountEqual([match.group(1) for match in entries if match], SECRET_ENTRIES)
        others = self.build_job + self.github_release_job
        self.assertEqual([line for line in others if SECRETS_CONTEXT.search(line)], [])

    def test_each_mac_job_starts_with_the_checkout(self):
        # GitHub gives each job a new machine, gone when the job ends: build
        # and release share nothing but the artifact build uploads, so
        # nothing needs checking before the checkout.
        for name, job_steps in (("build", self.build_steps), ("release", self.steps)):
            with self.subTest(job=name):
                self.assertEqual(job_steps[0].get("uses"), CHECKOUT)

    def test_each_mac_job_selects_xcode_27_2_as_ci_does(self):
        # The toolchain step selects Xcode_27.2.app, then checks the
        # version; no DEVELOPER_DIR. release reads the version from the
        # selected Xcode's version.plist: it runs no xcodebuild.
        self.assertFalse([line for line in self.lines if "DEVELOPER_DIR" in line])
        checks = {"build": (self.build_steps, CHECK_XCODE), "release": (self.steps, CHECK_XCODE_VERSION)}
        for name, (job_steps, check) in checks.items():
            with self.subTest(job=name):
                toolchain = find_step(job_steps, SELECT_XCODE)
                selected = tuple(line.strip() for line in toolchain["run"][:3])
                self.assertEqual(selected, (SELECT_XCODE, *check))

    def test_only_clean_up_runs_after_a_failure(self):
        # Every other step runs only once the steps before it passed.
        conditional = [step for step in self.every_step() if "if" in step]
        self.assertEqual(conditional, [self.cleanup])

    def test_the_build_job_builds_the_tag(self):
        checkout, on_main, toolchain, build, upload = self.build_steps

        self.assertEqual(checkout.get("uses"), CHECKOUT)
        self.assertEqual(checkout["with"].get("fetch-depth"), "0")
        self.assertIn('git merge-base --is-ancestor "$GITHUB_SHA" origin/main', script(on_main))
        # Xcode 27.2 is checked before anything runs Swift; the log names it.
        self.assertIn("swift package resolve", script(toolchain))
        self.assertIn("xcodebuild -version", script(toolchain))
        self.assertIs(build, self.build)
        self.assertEqual(build.get("id"), "build")
        self.assertEqual(upload.get("uses"), UPLOAD_ARTIFACT)

    def test_the_build_uploads_only_what_prebuilt_takes(self):
        # Unsigned, as --build-only leaves it, and never .build itself: an
        # archive of the bin folder's executables and Sparkle.framework
        # (symlinks kept, extended attributes left out), and its SHA-256.
        lines = [line.strip() for line in self.build["run"] if line.strip()]
        self.assertEqual(lines[0], "bin=$(python3 -I scripts/release.py --build-only)")
        expected = [
            f"archive={BUILD_ARCHIVE}",
            'tar --no-mac-metadata -cf "$archive" -C "$bin" ' + " ".join(PREBUILT_ITEMS),
            "sha256=$(shasum -a 256 \"$archive\" | cut -d ' ' -f 1)",
            'echo "sha256=$sha256" >> "$GITHUB_OUTPUT"',
        ]
        self.assertEqual(lines[-len(expected) :], expected)

        upload = self.build_steps[-1]
        expected = {
            "name": BUILD_ARTIFACT,
            "path": "${{ runner.temp }}/sashwire-build.tar",
            "if-no-files-found": "error",
            "retention-days": "7",
            # A re-run of every job builds, and uploads, again.
            "overwrite": "true",
        }
        self.assertEqual(upload["with"], expected)

    def test_the_build_is_checked_before_any_key_is_written(self):
        checkout, toolchain, download, built = self.steps[:4]

        self.assertEqual(checkout.get("uses"), CHECKOUT)
        self.assertIn("spctl --status", script(toolchain))
        self.assertEqual(download.get("uses"), DOWNLOAD_ARTIFACT)
        self.assertEqual(download["with"], {"name": BUILD_ARTIFACT, "path": "${{ runner.temp }}/build"})

        # BuiltAppStepTests runs its script.
        self.assertIs(built, self.built)
        self.assertEqual(built["env"], {"BUILD_SHA256": BUILD_SHA256})
        lines = [line.strip() for line in built["run"] if line.strip()]
        self.assertEqual(lines[:2], [f"archive={DOWNLOADED_ARCHIVE}", f"prebuilt={PREBUILT}"])
        first_key = self.steps.index(self.secret_steps()[0])
        self.assertLess(self.steps.index(built), first_key)
        for step in self.steps[:first_key]:
            with self.subTest(step=step.get("name") or step.get("uses")):
                self.assertFalse(secret_env(step))

    def test_the_release_job_builds_nothing(self):
        # --prebuilt releases what build made.
        for step in self.steps:
            with self.subTest(step=step.get("name") or step.get("uses")):
                self.assertNotIn("swift build", script(step))
                self.assertNotIn("--build-only", script(step))

    def test_the_release_job_runs_no_swift_package_code(self):
        # It holds the keys: no SwiftPM, which compiles and runs package
        # manifests and reads the caches other jobs write, and no
        # xcodebuild, in any of its steps (CAS-105). release.py still runs
        # `xcrun swift` on its own script (test_release.py), and xcrun's
        # uncached lookups run `xcodebuild -find`.
        for step in self.steps:
            for line in step["run"]:
                with self.subTest(step=step.get("name") or step.get("uses"), line=line):
                    self.assertFalse(runs_swift(line))

    def test_the_swift_check_catches_every_way_to_run_it(self):
        running = [
            "swift package resolve",
            "swift build --scratch-path .build -c release",
            "swift --version",
            "swift run",
            "swift test",
            "/usr/bin/swift package resolve",
            '"/usr/bin/swift" package resolve',
            "swift-build -c release",
            "swift-package resolve",
            "xcrun swift build",
            "xcrun --sdk macosx swift-build",
            "xcrun swiftc -o verify verify.swift",
            '"$(xcrun -f swift)" package resolve',
            "xcodebuild -version",
            "xcode=$(xcodebuild -version | sed -n 1p)",
            "DEVELOPER_DIR=/x xcodebuild -resolvePackageDependencies",
            "env -i PATH=/usr/bin swift package resolve",
            "time swift build",
            "caffeinate -i swift build",
            "if true; then swift package resolve; fi",
            "true && swift package resolve",
        ]
        harmless = [
            f"python3 -I scripts/sparkle_tools.py {SPARKLE_FOLDER}",
            f"python3 -I scripts/release.py --prebuilt {PREBUILT}",
            SELECT_XCODE,
            CHECK_XCODE_VERSION[0],
            "gatekeeper=$(spctl --status)",
            '"$swiftlint" lint --strict --quiet',
            "echo \"::error::This runner's Xcode is '$xcode'\"",
            'tar -xf "$archive" -C "$prebuilt"',
            "# swift package resolve",
        ]
        for line in running:
            with self.subTest(line=line):
                self.assertTrue(runs_swift(line))
        for line in harmless:
            with self.subTest(line=line):
                self.assertFalse(runs_swift(line))

    def test_sparkle_tools_are_fetched_and_checked_before_any_key(self):
        # sign_update reads the Sparkle key. It comes from Sparkle's
        # archive at Package.resolved's version, checked by SHA-256 and code
        # signature (sparkle_tools.py), into a folder this job makes in its
        # own temporary folder; release.py checks it again in its
        # preflight and just before each use.
        tools = find_step(self.steps, "scripts/sparkle_tools.py")
        command = script(tools).strip()
        self.assertEqual(command, f"python3 -I scripts/sparkle_tools.py {SPARKLE_FOLDER}")
        self.assertEqual(tools["env"], {})
        self.assertNotIn("if", tools)
        keychain = find_step(self.steps, "security create-keychain")
        self.assertLess(self.steps.index(tools), self.steps.index(keychain))
        self.assertLess(self.steps.index(tools), self.steps.index(self.secret_steps()[0]))
        self.assertIn(f" --sign-update {SIGN_UPDATE} ", " ".join(script(self.release).split()))

    def test_every_script_runs_in_bash(self):
        # The checks here read scripts as bash, which GitHub runs as
        # `bash --noprofile --norc -eo pipefail`; no job or step overrides it.
        self.assertEqual(_content(block(self.lines, "defaults:")), ["  run:", "    shell: bash"])
        self.assertEqual([line for line in self.lines if "defaults:" in line], ["defaults:"])
        self.assertEqual([line for line in self.lines if "shell:" in line], ["    shell: bash"])
        ci_lines = CI_WORKFLOW.read_text(encoding="utf-8").splitlines()
        for name, lines in (("release", self.lines), ("ci", ci_lines)):
            with self.subTest(workflow=name):
                self.assertEqual(step_shells(lines), [])
        self.assertEqual(step_shells(["        shell: zsh {0}"]), ["        shell: zsh {0}"])

    def test_secrets_reach_steps_only_through_env(self):
        self.assertEqual(stray_secrets(self.lines), [])

        entries = [SECRET_ENTRY.fullmatch(line) for line in self.lines]
        self.assertCountEqual([match.group(1) for match in entries if match], SECRET_ENTRIES)

    def test_the_secret_check_catches_every_way_to_name_secrets(self):
        lines = [
            "          ALL: ${{ toJSON(secrets) }}",
            "          ONE: ${{ secrets['R2_SECRET_ACCESS_KEY'] }}",
            "        if: secrets.R2_SECRET_ACCESS_KEY != ''",
            "        if: ${{ contains(toJSON(secrets), 'KEY') }}",
            "          KEY: ${{ secrets.R2_SECRET_ACCESS_KEY }} ",
            "          OTHER: ${{ secrets.R2_SECRET_ACCESS_KEY }}",
            # GitHub expands ${{ }} in a run: script's shell comment too.
            "          # ${{ secrets.SPARKLE_PRIVATE_KEY }}",
            # Contexts ignore case.
            "          KEY: ${{ SECRETS.SPARKLE_PRIVATE_KEY }}",
            "          KEY: ${{ Secrets['SPARKLE_PRIVATE_KEY'] }}",
        ]
        caught = [number for number, _ in stray_secrets(lines)]
        self.assertEqual(caught, list(range(1, len(lines) + 1)))
        self.assertEqual(stray_secrets(["          A_B: ${{ secrets.A_B }}"]), [])

    def test_every_step_with_a_secret_checks_it_is_set_first(self):
        for step in self.secret_steps():
            names = secret_env(step)
            lines = [line.strip() for line in step["run"]]
            checked = set()
            for start in range(0, 4 * len(names), 4):
                with self.subTest(step=step.get("name"), line=lines[start]):
                    guard = GUARD.fullmatch(lines[start])
                    self.assertIsNotNone(guard)
                    name = guard.group(1)
                    expected = [line.format(name) for line in GUARD_LINES]
                    self.assertEqual(lines[start + 1 : start + 4], expected)
                    checked.add(name)
            self.assertEqual(checked, names)

    def test_no_step_prints_the_environment(self):
        # With a step's secrets in it, the environment is a secret too.
        for step in self.every_step():
            for line in step["run"]:
                with self.subTest(step=step.get("name"), line=line):
                    self.assertFalse(prints_environment(line))

    def test_the_environment_check_catches_every_way_to_print_it(self):
        printing = [
            "env",
            "printenv",
            "printenv R2_SECRET_ACCESS_KEY",
            "env | sort",
            "/usr/bin/env",
            "/usr/bin/printenv | sort",
            '"env"',
            "set",
            "set > vars.txt",
            "set 2>&1",
            "set -x",
            "set -euxo pipefail",
            "set -o xtrace",
            "export",
            "export -p",
            "declare",
            "declare -p",
            "declare -x",
            "declare -px",
            "typeset",
            "typeset -p",
            "typeset -x",
            "readonly",
            "readonly -p",
            "builtin export -p",
            "if true; then env; fi",
            "if false; then true; else env; fi",
            "while true; do env; done",
            "{ env; }",
            "! env",
            "FOO=1 env",
            "x=`env`",
            'x="$(printenv)"',
            "true && printenv",
            "false || env",
            "command env",
            "command -p env",
            "exec env",
            "sudo env",
            "sudo -E printenv",
            "nohup env",
            "time env",
            "time -p env",
            "echo | xargs env",
            "eval env",
            "bash -c 'env'",
            'sh -c "printenv | sort"',
            "ps eww",
            "ps eww -p 1",
            "ps -E",
            "ps -axE",
            "ps -p 1 -E",
            # Wrappers by path, with their options' values and operands.
            "/usr/bin/sudo env",
            "sudo -u root env",
            "sudo -Eu root printenv",
            # getopt: an option that takes a value takes the rest of its
            # cluster.
            "sudo -uroot env",
            "sudo -Euroot printenv",
            "sudo -- env",
            "nice -n 10 env",
            "echo | xargs -n 1 env",
            "echo | xargs -n1 env",
            "timeout 5 env",
            "timeout -s KILL 5 env",
            "arch -arm64 env",
            "arch -arch x86_64 printenv",
            "caffeinate -i env",
            "caffeinate -t 60 env",
            "/usr/bin/time -o log env",
            # A shell that traces prints each command with its values.
            "bash -x scripts/release.py",
            "sh -xc 'echo done'",
            "bash -euxo pipefail script.sh",
            "bash -o xtrace script.sh",
            "shopt -so xtrace",
            "shopt -s -o xtrace",
            # bash: -o takes the next word, and the cluster goes on.
            "bash -ox s",
            "bash -eox pipefail s.sh",
            "bash -oe xtrace s.sh",
            "bash --rcfile x -c env",
            "bash --init-file x -c env",
            # A quoted # starts no comment.
            'echo "x #"; env',
            "echo 'a #'; printenv",
            "zsh -x script.sh",
            # Commands run later, or found first.
            "trap 'env' EXIT",
            "trap 'printenv | sort' EXIT",
            "coproc env",
            '"$(which env)"',
            "x=$(command -v printenv)",
            "`which printenv` | sort",
        ]
        harmless = [
            "set -euo pipefail",
            "set +x",
            "umask 077",
            'environment="$RUNNER_TEMP"',
            'export PATH="$HOME/bin:$PATH"',
            "declare -x FOO=1",
            'echo "::error::Secret R2_ACCESS_KEY_ID is empty or not set"',
            "python3 -I scripts/release.py --wait-live",
            'pkill -f SWBBuildService || [ "$?" -eq 1 ]',
            'if ! [[ "$R2_ACCESS_KEY_ID" =~ ^[0-9a-f]{32}$ ]]; then',
            'digest=$(shasum -a 256 "$zip")',
            'ps -p "$pid" -o comm=',
            "ps -e -o pid",
            'printf \'%s\' "$DEVELOPER_ID_P12" | base64 --decode > "$p12"',
            "# the environment: env, printenv",
            "bash -c 'echo done'",
            "bash -eo pipefail script.sh",
            "bash +x script.sh",
            "shopt -uo xtrace",
            "bash -oe pipefail s.sh",
            "bash --rcfile x s.sh",
            "shopt -s nullglob",
            "shopt -o xtrace",
            'trap \'rm -f "$p12"\' EXIT',
            "trap - EXIT",
            "timeout 5 swift build",
            "sudo -u root true",
            "caffeinate -i swift build",
            "arch -arm64 swift build",
            "which swift",
        ]
        for line in printing:
            with self.subTest(line=line):
                self.assertTrue(prints_environment(line))
        for line in harmless:
            with self.subTest(line=line):
                self.assertFalse(prints_environment(line))

    def test_every_key_file_is_written_after_umask_077(self):
        # Created readable only by the job's user, from the first byte.
        writers = []
        for step in self.secret_steps():
            lines = [line.strip() for line in step["run"]]
            writes = [
                index
                for index, line in enumerate(lines)
                if writes_file(line)
            ]
            if not writes:
                continue
            writers.append(step.get("name"))
            with self.subTest(step=step.get("name")):
                self.assertIn("umask 077", lines)
                self.assertGreater(min(writes), lines.index("umask 077"), lines[min(writes)])
        self.assertEqual(writers, ["Keychain", "Key files"])

    def test_the_write_check_catches_every_way_to_write_a_file(self):
        writing = [
            'printf x > "$RUNNER_TEMP/key"',
            "printf x >> key",
            "printf x >key",
            "printf x 2> log",
            "printf x | tee key",
            "printf x | tee -a key",
            "cp a key",
            "mv a key",
            "install -m 600 a key",
            "ditto a key",
            "touch key",
            'printf x | base64 --decode -o "$key"',
            "base64 --decode --output=key",
            "openssl rand -out key 32",
            "curl -o key https://example.com/",
            "dd if=a of=key",
            'security create-keychain -p "$password" "$keychain"',
            "if true; then printf x > key; fi",
            "curl -sSfLo key https://example.com/",
            "curl -fsSLO https://example.com/key",
            "exec 3<>key",
            "ln -s a key",
            "rsync a key",
            "plutil -convert binary1 -o key a.plist",
            "sed -i '' 's/a/b/' key",
            "sed -i.bak 's/a/b/' key",
            "gpg --output key --decrypt a.gpg",
            "gpg -o key -d a.gpg",
            "mkdir -p folder",
            'tar -xf a.tar -C "$folder"',
            "tar --no-mac-metadata -cf key folder",
            # A redirection joined to the word before it.
            'printf \'%s\' "$X">"$RUNNER_TEMP/k"',
            "printf x>key",
            'echo "$K">>f',
            "printf x>|key",
            "printf x >|key",
        ]
        harmless = [
            "printf x > /dev/null",
            "command 2>&1",
            "echo x >&2",
            'rm -f "$p12"',
            "password=$(openssl rand -base64 32)",
            'security unlock-keychain -p "$password" "$keychain"',
            'pkill -f SWBBuildService || [ "$?" -eq 1 ]',
            "umask 077",
            "base64 --decode",
            "tee",
            "curl -fsSL https://example.com/",
            "sed -n 1p",
            "xcode=$(xcodebuild -version | sed -n 1p)",
            "plutil -lint a.plist",
            "gpg --verify a.sig",
            "tar -tf a.tar",
            "cat < key",
            "printf x>/dev/null",
            # A quoted > and [[ ]]'s comparison aren't redirections.
            'echo "a->b"',
            'echo "a -> b"',
            "echo 'x>y'",
            '[[ "$a" > "$b" ]]',
            "printf x >|/dev/null",
            "echo x>&2",
        ]
        for line in writing:
            with self.subTest(line=line):
                self.assertTrue(writes_file(line))
        for line in harmless:
            with self.subTest(line=line):
                self.assertFalse(writes_file(line))

    def test_the_bucket_token_is_checked_as_hex_before_it_is_written(self):
        # A pasted value with a newline, quote or space would corrupt
        # curl's config; R2's IDs and secrets are lowercase hex.
        keys = find_step(self.steps, '"$NOTARY_API_KEY"')
        lines = [line.strip() for line in keys["run"]]
        start = 4 * len(secret_env(keys))
        expected = []
        for name in BUCKET_SECRETS:
            length = BUCKET_SECRET_LENGTHS[name]
            expected.append(f'if ! [[ "${name}" =~ ^[0-9a-f]{{{length}}}$ ]]; then')
            expected += [line.format(name, length) for line in FORMAT_LINES]
        self.assertEqual(lines[start : start + len(expected)], expected)
        self.assertLess(start + len(expected) - 1, lines.index("umask 077"))
        for line in expected[::4]:
            with self.subTest(line=line):
                self.assertRegex(line, FORMAT)

    def test_no_step_echoes_or_traces_a_secret(self):
        for step in self.every_step():
            variables = [f"${name}" for name in secret_env(step)]
            variables += [f"${{{name}" for name in secret_env(step)]
            for line in step["run"]:
                with self.subTest(step=step.get("name"), line=line):
                    self.assertNotRegex(line, r"set -[a-z]*x|xtrace")
                    for printed in ECHOED.findall(line):
                        for variable in variables:
                            self.assertNotIn(variable, printed)
                    # printf writes a secret only into a file or a pipe.
                    if line.lstrip().startswith("printf") and any(v in line for v in variables):
                        self.assertRegex(line, r'"\s*(>|\|)')

    # 3
    def test_only_pinned_actions_and_checkout_without_credentials(self):
        ci_lines = CI_WORKFLOW.read_text(encoding="utf-8").splitlines()
        self.assertEqual(uses(ci_lines), [CHECKOUT])

        self.assertEqual(uses(self.build_job), [CHECKOUT, UPLOAD_ARTIFACT])
        self.assertEqual(uses(self.release_job), [CHECKOUT, DOWNLOAD_ARTIFACT, UPLOAD_ARTIFACT])
        self.assertEqual(uses(self.github_release_job), [DOWNLOAD_ARTIFACT])
        self.assertEqual(len(uses(self.lines)), 6)
        for action in uses(self.lines):
            with self.subTest(action=action):
                self.assertRegex(action, PINNED)
        for job_steps in (self.build_steps, self.steps):
            checkouts = [step for step in job_steps if step.get("uses") == CHECKOUT]
            self.assertEqual(len(checkouts), 1)
            self.assertEqual(checkouts[0]["with"].get("persist-credentials"), "false")

    # 4
    def test_cleanup_always_runs_and_removes_every_secret(self):
        cleanup = self.cleanup
        # Even after a failure or a cancel.
        self.assertEqual(cleanup.get("if"), "always()")
        self.assertFalse(secret_env(cleanup))
        self.assertEqual(self.steps.index(cleanup), self.steps.index(self.release) + 1)

        lines = script(cleanup).splitlines()
        deletes = [line for line in lines if "security delete-keychain" in line]
        self.assertTrue(any(KEYCHAIN in line for line in deletes), deletes)
        removes = " ".join(line for line in lines if line.strip().startswith("rm -f "))
        for path in (P12, NOTARY_KEY, SPARKLE_KEY, UPDATES_AUTH):
            with self.subTest(path=path):
                self.assertIn(path, removes)

    def test_no_action_runs_while_a_key_is_on_the_runner(self):
        first_secret = self.steps.index(self.secret_steps()[0])
        with_keys = self.steps[first_secret : self.steps.index(self.cleanup) + 1]
        for step in with_keys:
            with self.subTest(step=step.get("name")):
                self.assertNotIn("uses", step)
        for step in self.after_cleanup():
            with self.subTest(step=step.get("name") or step.get("uses")):
                self.assertFalse(secret_env(step))
                # No `if:`, so it runs only once every step before succeeded.
                self.assertNotIn("if", step)

    def test_secret_files_are_private_and_written_after_the_build(self):
        keychain = find_step(self.steps, "security create-keychain")
        keys = find_step(self.steps, '"$NOTARY_API_KEY"')
        built_index = self.steps.index(self.built)
        for step in (keychain, keys):
            with self.subTest(step=step.get("name")):
                self.assertGreater(self.steps.index(step), built_index)
                self.assertIn("umask 077", step["run"])

        imported = script(keychain)
        partition_list = "security set-key-partition-list -S apple-tool:,apple:,codesign: -s"
        for text in (
            f"keychain={KEYCHAIN}",
            f"p12={P12}",
            # No timeout and no lock on sleep: it never locks by itself.
            'security set-keychain-settings "$keychain"\n',
            'base64 --decode > "$p12"',
            "-T /usr/bin/codesign",
            'rm -f "$p12"',
            partition_list,
            # First in the search list, keeping the others, then unlocked.
            '| xargs security list-keychains -d user -s "$keychain"',
            'security unlock-keychain -p "$password" "$keychain"',
        ):
            with self.subTest(text=text):
                self.assertIn(text, imported)

        written = script(keys)
        self.assertIn(f"printf '%s' \"$NOTARY_API_KEY\" > {NOTARY_KEY}", written)
        self.assertIn(f"printf '%s' \"$SPARKLE_PRIVATE_KEY\" > {SPARKLE_KEY}", written)
        # curl's config syntax; printf is the shell's own, so the token
        # is on no command line.
        config = "printf 'user = \"%s:%s\"\\n' \"$R2_ACCESS_KEY_ID\" \"$R2_SECRET_ACCESS_KEY\""
        self.assertIn(f"{config} > {UPDATES_AUTH}", written)

    def test_the_bucket_token_goes_only_into_curls_config(self):
        # release.py gets the config's path; curl reads the token from it.
        holders = [step for step in self.steps if set(BUCKET_SECRETS) & secret_env(step)]
        self.assertEqual(len(holders), 1, [step.get("name") for step in holders])
        keys = holders[0]
        self.assertTrue(set(BUCKET_SECRETS) <= secret_env(keys))
        for step in self.steps:
            for line in step["run"]:
                used = [name for name in BUCKET_SECRETS if re.search(rf"\$\{{?{name}\b", line)]
                checked = GUARD.fullmatch(line.strip()) or FORMAT.fullmatch(line.strip())
                if not used or checked:
                    continue
                with self.subTest(step=step.get("name"), line=line):
                    self.assertIs(step, keys)
                    self.assertTrue(line.strip().endswith(f"> {UPDATES_AUTH}"), line)

    def test_nothing_reaches_the_site_repository(self):
        # Releases publish to the bucket: no deploy key, agent or clone.
        for trace in SITE_TRACES:
            with self.subTest(trace=trace):
                self.assertNotIn(trace, self.text)

    # 5
    def test_the_release_step_passes_paths_not_secrets(self):
        release = self.release
        self.assertEqual(secret_env(release), RELEASE_STEP_SECRETS)
        self.assertEqual(set(release["env"]), RELEASE_STEP_SECRETS)
        self.assertEqual(release["env"][ACCOUNT_SECRET], ACCOUNT_VALUE)

        command = " ".join(script(release).split())
        expected = (
            f"python3 -I scripts/release.py --prebuilt {PREBUILT}"
            f" --updates-auth {UPDATES_AUTH}"
            f' --r2-account "${ACCOUNT_SECRET}"'
            f" --notary-key {NOTARY_KEY}"
            ' --notary-key-id "$NOTARY_API_KEY_ID" --notary-issuer "$NOTARY_API_ISSUER"'
            f" --sparkle-key {SPARKLE_KEY}"
            f" --sign-update {SIGN_UPDATE}"
            f" --keychain {KEYCHAIN}"
            f" --published {PUBLISHED}"
            " --no-wait"
        )
        self.assertIn(expected, command)

    def test_the_r2_account_reaches_steps_only_through_env(self):
        # No variable, whose value the log would show: the account is a
        # secret, named only in its two env entries.
        ci_text = CI_WORKFLOW.read_text(encoding="utf-8")
        self.assertEqual([line for line in self.lines if VARS_CONTEXT.search(line)], [])
        self.assertNotIn("vars.R2_ACCOUNT_ID", ci_text)
        named = [line for line in self.lines if ACCOUNT_SECRET in line and "${{" in line]
        self.assertEqual(named, [ACCOUNT_ENTRY] * 2)

        account = find_step(self.steps, ACCOUNT_CHECK[4])
        holders = [step for step in self.every_step() if ACCOUNT_SECRET in step["env"]]
        self.assertEqual(holders, [account, self.release])
        for step in holders:
            with self.subTest(step=step.get("name")):
                self.assertEqual(step["env"][ACCOUNT_SECRET], ACCOUNT_VALUE)
        # No script, comments included, has GitHub paste in any value.
        for step in self.every_step():
            for line in step["run"]:
                with self.subTest(step=step.get("name"), line=line):
                    self.assertNotIn("${{", line)

    def test_the_r2_account_is_checked_before_any_key(self):
        # The first step to hold a secret, before any key is written. An
        # unset secret reads as "".
        account = find_step(self.steps, ACCOUNT_CHECK[4])
        lines = tuple(line.strip() for line in account["run"] if line.strip())
        keychain = find_step(self.steps, "security create-keychain")

        self.assertEqual(lines, ACCOUNT_CHECK)
        self.assertRegex(lines[0], GUARD)
        self.assertEqual(lines[1:4], tuple(line.format(ACCOUNT_SECRET) for line in GUARD_LINES))
        self.assertRegex(lines[4], FORMAT)
        self.assertEqual(lines[5:], tuple(line.format(ACCOUNT_SECRET, 32) for line in FORMAT_LINES))
        self.assertEqual(account["env"], {ACCOUNT_SECRET: ACCOUNT_VALUE})
        self.assertNotIn("if", account)
        self.assertIs(self.secret_steps()[0], account)
        self.assertLess(self.steps.index(account), self.steps.index(keychain))

    def test_the_release_works_in_the_jobs_own_temporary_folder(self):
        # release.py makes its work folder in TMPDIR: here the user's
        # temporary folder, on a machine of the job's own where no package
        # code ran, gone with it when the job ends (docs/RELEASING.md,
        # Reading a failure).
        lines = [line.strip() for line in self.release["run"]]
        release = next(line for line in lines if "scripts/release.py" in line)

        self.assertTrue(release.startswith("python3 -I scripts/release.py "), release)
        self.assertNotIn("TMPDIR", self.release["env"])
        self.assertNotIn(".sashwire-release-work", self.text)

    def test_only_the_build_job_skips_xcruns_cache(self):
        # SwiftPM's sandboxed manifests and plugins can write it, and it
        # names the tool xcrun runs: python3 itself, git, swift and the
        # tools release.py runs. Set for the whole build job, as Build's
        # lookups come after Toolchain and packages ran manifests; no step
        # sets it otherwise. release runs no package code, on a machine
        # where none ran, and release.py's tools skip the cache anyway
        # (release.NO_XCRUN_CACHE).
        self.assertEqual(_content(block(header(self.build_job), "    env:")), BUILD_JOB_ENV)
        self.assertNotIn("    env:", header(self.release_job))
        self.assertEqual(release.NO_XCRUN_CACHE, {"xcrun_nocache": "1"})
        for step in self.every_step():
            with self.subTest(step=step.get("name") or step.get("uses")):
                self.assertNotIn("xcrun_nocache", step["env"])

    def test_the_live_feed_is_awaited_once_the_keys_are_gone(self):
        # Up to 10 minutes; the keys needn't wait with it. The feed it
        # waits for is the one the release published.
        live = self.live
        self.assertEqual(self.after_cleanup()[0], live)
        self.assertEqual(live["env"], {})
        command = script(live).strip()
        expected = f"python3 -I scripts/release.py --wait-live --published {PUBLISHED}"
        self.assertEqual(command, expected)

    def test_only_the_published_zip_and_feed_are_uploaded(self):
        # release.py copies only those two into the folder (test_release.py).
        live, upload = self.after_cleanup()
        self.assertIs(live, self.live)

        self.assertEqual(upload.get("uses"), UPLOAD_ARTIFACT)
        expected = {
            "name": ARTIFACT,
            "path": "${{ runner.temp }}/github-release",
            "if-no-files-found": "error",
            "retention-days": "7",
        }
        self.assertEqual(upload["with"], expected)

    def test_github_release_publishes_the_zip_and_its_feed_with_the_job_token(self):
        download, publish = self.github_release_steps

        self.assertEqual(download.get("uses"), DOWNLOAD_ARTIFACT)
        self.assertEqual(download["with"], {"name": ARTIFACT, "path": ARTIFACT})
        self.assertEqual(publish["env"], {"GH_TOKEN": "${{ github.token }}"})

        published = " ".join(script(publish).split())
        for text in (
            "version=${GITHUB_REF_NAME#v}",
            f'zip="{ARTIFACT}/Sashwire-$version.zip"',
            # A lasting copy of the signed feed, for restoring the bucket's.
            f'feed="{ARTIFACT}/appcast.xml"',
            'digest=$(shasum -a 256 "$zip" | cut -d \' \' -f 1)',
            'gh release create "$GITHUB_REF_NAME" "$zip" "$feed" --repo "$GITHUB_REPOSITORY"'
            ' --verify-tag --title "Sashwire $version" --generate-notes --notes "$notes"',
        ):
            with self.subTest(text=text):
                self.assertIn(text, published)
        notes = script(publish).split('notes="', 1)[1].split('"', 1)[0]
        self.assertIn("SHA-256: $digest", notes)
        self.assertIn("update themselves from sashwire.homelab.digital", notes)


@unittest.skipUnless(
    all(Path(tool).exists() for tool in (GITHUB_BASH[0], "/usr/bin/shasum", "/usr/bin/tar")),
    "needs bash, shasum and tar",
)
class BuiltAppStepTests(unittest.TestCase):
    """Runs the release job's Built app script as GitHub would, on
    archives made here: it unpacks only the archive whose SHA-256 the
    build job recorded, and only what --prebuilt takes as it should be."""

    @classmethod
    def setUpClass(cls):
        lines = RELEASE_WORKFLOW.read_text(encoding="utf-8").splitlines()
        cls.script = script(find_step(steps(job(lines, "release")), "$BUILD_SHA256"))

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.temp = Path(temp.name)
        self.runner_temp = self.temp / "runner"
        (self.runner_temp / "build").mkdir(parents=True)
        self.archive = self.runner_temp / "build" / "sashwire-build.tar"
        self.prebuilt = self.runner_temp / "prebuilt"

    def archive_of(self, layout=None):
        """Archives a bin folder as the build job does; `layout` may change
        the folder first. Returns the archive's SHA-256."""
        folder = self.temp / "bin"
        folder.mkdir()
        app, cli, framework = (folder / name for name in PREBUILT_ITEMS)
        app.write_bytes(b"app")
        cli.write_bytes(b"cli")
        (framework / "Versions" / "B").mkdir(parents=True)
        (framework / "Versions" / "Current").symlink_to("B")
        if layout is not None:
            layout(folder)
        subprocess.run(
            ["/usr/bin/tar", "-cf", str(self.archive), "-C", str(folder), *PREBUILT_ITEMS],
            env={"PATH": "/usr/bin:/bin"},
            capture_output=True,
            check=True,
            timeout=60,
        )
        return hashlib.sha256(self.archive.read_bytes()).hexdigest()

    def run_step(self, sha256):
        step = self.temp / "step.sh"
        step.write_text(self.script, encoding="utf-8")
        env = {
            "PATH": "/usr/bin:/bin",
            "LANG": "en_US.UTF-8",
            "HOME": str(self.temp),
            "RUNNER_TEMP": str(self.runner_temp),
            "BUILD_SHA256": sha256,
        }
        return subprocess.run(
            [*GITHUB_BASH, str(step)], env=env, capture_output=True, text=True, timeout=60
        )

    def test_unpacks_the_archive_the_build_job_made(self):
        result = self.run_step(self.archive_of())

        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        unpacked = sorted(path.name for path in self.prebuilt.iterdir())
        self.assertEqual(unpacked, sorted(PREBUILT_ITEMS))
        current = self.prebuilt / sparkle_bundle.FRAMEWORK / "Versions" / "Current"
        self.assertTrue(current.is_symlink())

    def test_refuses_another_archive_or_none_recorded(self):
        built = self.archive_of()
        other = hashlib.sha256(b"another archive").hexdigest()
        cases = {
            other: f"::error::The build artifact's SHA-256 is {built}, not {other} as built",
            "": "::error::The build job recorded no SHA-256 for its artifact",
            built.upper(): "::error::The build job recorded no SHA-256 for its artifact",
        }
        for recorded, error in cases.items():
            with self.subTest(recorded=recorded):
                result = self.run_step(recorded)

                self.assertEqual(result.returncode, 1)
                self.assertIn(error, result.stdout)
                self.assertFalse(self.prebuilt.exists())

    def test_refuses_links_and_other_kinds_at_the_top(self):
        # A link could point --prebuilt anywhere the job's user can read.
        app, cli, framework = PREBUILT_ITEMS
        not_file, not_folder = "isn't a regular file", "isn't a folder"
        cases = (
            ("app link", app, lambda path: path.symlink_to("/usr/bin/true"), not_file),
            ("cli folder", cli, lambda path: path.mkdir(), not_file),
            ("framework link", framework, lambda path: path.symlink_to(path.parent), not_folder),
            ("framework file", framework, lambda path: path.write_bytes(b""), not_folder),
        )
        for case, name, replace, error in cases:
            with self.subTest(case=case):
                self.setUp()

                def layout(folder):
                    path = folder / name
                    if path.is_dir():
                        shutil.rmtree(path)
                    else:
                        path.unlink()
                    replace(path)

                result = self.run_step(self.archive_of(layout))

                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertIn(f"::error::The build artifact's {name} {error}", result.stdout)


def workflow_files():
    """Every workflow, sorted."""
    return sorted(path for path in WORKFLOWS.iterdir() if path.suffix in (".yml", ".yaml"))


class RunnerTests(unittest.TestCase):
    """Every job of every workflow runs on one of GitHub's own images,
    a new machine for each job, never on a self-hosted runner."""

    def test_no_workflow_names_a_self_hosted_runner(self):
        # A self-hosted runner keeps what each job leaves for the next,
        # and would run a pull request's code, a fork's included, on its
        # machine. GitHub matches labels in any case, so no line of any
        # workflow, comments included, may name one.
        for workflow in workflow_files():
            lines = workflow.read_text(encoding="utf-8").splitlines()
            named = [
                (number, line)
                for number, line in enumerate(lines, start=1)
                if any(label in line.lower() for label in SELF_HOSTED_LABELS)
            ]
            with self.subTest(workflow=workflow.name):
                self.assertEqual(named, [])

    def test_every_job_runs_on_githubs_images(self):
        # An allowlist, as labels such as [macOS, ARM64] could pick a
        # self-hosted runner too. labels() fails on a runs-on it can't
        # read. The Mac jobs run on xcode-27, github-release on Linux.
        expected = {
            ("ci.yml", "test"): [MAC_RUNNER],
            ("release.yml", "build"): [MAC_RUNNER],
            ("release.yml", "release"): [MAC_RUNNER],
            ("release.yml", "github-release"): [LINUX_RUNNER],
        }
        workflows = workflow_files()
        self.assertLessEqual({CI_WORKFLOW, RELEASE_WORKFLOW}, set(workflows))
        seen = set()
        for workflow in workflows:
            lines = workflow.read_text(encoding="utf-8").splitlines()
            for line in _content(block(lines, "jobs:")):
                if _indent(line) != 2:
                    continue

                name = line.strip().rstrip(":")
                seen.add((workflow.name, name))
                with self.subTest(workflow=workflow.name, job=name):
                    asked = labels(job(lines, name))
                    self.assertIn(asked, GITHUB_RUNNERS)
                    self.assertEqual(asked, expected.get((workflow.name, name), asked))
        self.assertLessEqual(set(expected), seen)

    def test_labels_refuses_a_runs_on_it_cant_read(self):
        # So no runs-on goes unchecked: GitHub reads each of these, and
        # some pick a runner by group or by a value set elsewhere.
        self.assertEqual(labels(["  a:", "    runs-on: xcode-27"]), ["xcode-27"])
        self.assertEqual(labels(["    runs-on: [macOS, ARM64]"]), ["macOS", "ARM64"])
        unreadable = {
            "none": ["    name: a"],
            "two": ["    runs-on: xcode-27", "    runs-on: [macOS, ARM64]"],
            "block list": ["    runs-on:", "      - macOS"],
            "group": ["    runs-on:", "      group: mac"],
            "flow mapping": ["    runs-on: {group: mac}"],
            "expression": ["    runs-on: ${{ matrix.os }}"],
            "quoted": ['    runs-on: "macOS"'],
            "quoted key": ['    "runs-on": xcode-27'],
            "comment": ["    runs-on: xcode-27 # or macOS"],
            "empty list": ["    runs-on: []"],
            "nested": ["      runs-on: xcode-27"],
        }
        for case, lines in unreadable.items():
            with self.subTest(case=case), self.assertRaises(ValueError):
                labels(lines)


class CIWorkflowTests(unittest.TestCase):
    """CI builds on GitHub's runner with the release's Xcode, including the
    release's universal build, so a tag is never that build's first run."""

    @classmethod
    def setUpClass(cls):
        cls.lines = CI_WORKFLOW.read_text(encoding="utf-8").splitlines()
        cls.test_job = job(cls.lines, "test")
        cls.steps = steps(cls.test_job)

    def test_runs_on_githubs_xcode_27_image(self):
        # GitHub's standard image, free for public repositories (not
        # xcode-27-xlarge, a larger runner, which is billed). Xcode 27.2
        # is there, but isn't its default: the toolchain step selects it.
        self.assertEqual(labels(header(self.test_job)), [MAC_RUNNER])
        self.assertNotIn("    env:", header(self.test_job))
        self.assertFalse([line for line in self.lines if "DEVELOPER_DIR" in line])

        toolchain = find_step(self.steps, "swift --version")
        selected = tuple(line.strip() for line in toolchain["run"][:3])
        self.assertEqual(selected, (SELECT_XCODE, *CHECK_XCODE))
        first_swift = next(step for step in self.steps if "swift " in script(step))
        self.assertIs(first_swift, toolchain)

    def test_builds_the_release_universal(self):
        build = find_step(self.steps, UNIVERSAL_BUILDS[0])
        self.assertEqual(build["run"], list(UNIVERSAL_BUILDS))

    def test_dependencies_match_package_resolved_before_the_build(self):
        # A manifest change without its Package.resolved fails here, before
        # anything is fetched past the pinned versions (CAS-46).
        resolved = find_step(self.steps, "swift package resolve")
        self.assertEqual(
            [line for line in resolved["run"] if line.strip()],
            [
                "swift package resolve --force-resolved-versions",
                "git diff --exit-code -- Package.resolved",
            ],
        )
        first_build = next(step for step in self.steps if "swift build" in script(step))
        self.assertLess(self.steps.index(resolved), self.steps.index(first_build))


def mac_fallback_commands():
    """The shell commands of RELEASING.md's Releasing from the Mac, each
    logical line (continuations joined) as one string, in order."""
    text = RELEASING.read_text(encoding="utf-8")
    section = text.split("\n## Releasing from the Mac (fallback)\n", 1)[1].split("\n### ", 1)[0]
    return sh_commands(section)


def sh_commands(text):
    """The commands of `text`'s sh blocks, each logical line
    (continuations joined) as one string, in order."""
    commands, fenced = [], False
    for line in text.splitlines():
        if line.strip().startswith("```"):
            fenced = line.strip() == "```sh"
            continue
        if not fenced:
            continue
        if commands and commands[-1].endswith("\\"):
            commands[-1] = commands[-1][:-1] + line.strip()
        else:
            commands.append(line.strip())
    return commands


class MacFallbackTests(unittest.TestCase):
    """Releasing from the Mac keeps what CI's two machines keep apart
    apart: no token or Sparkle tool on disk while SwiftPM builds, no xcrun
    cache, and the work folder where build's plugins can't write."""

    @classmethod
    def setUpClass(cls):
        cls.commands = mac_fallback_commands()

    def index(self, text):
        found = [i for i, command in enumerate(self.commands) if text in command]
        self.assertEqual(len(found), 1, text)
        return found[0]

    def test_it_builds_before_the_token_or_sign_update_is_on_disk(self):
        build = self.index("scripts/release.py --build-only")
        auth = self.index("mktemp -d")
        release = self.index("scripts/release.py --prebuilt")

        self.assertTrue(self.commands[build].startswith("bin=$("))
        self.assertLess(build, auth)
        self.assertLess(auth, self.index("scripts/sparkle_tools.py"))
        self.assertLess(auth, self.index('r2_config "$auth_dir"'))
        self.assertIn('--prebuilt "$bin"', self.commands[release])

    def test_python_skips_xcruns_cache(self):
        # /usr/bin/python3 is an xcrun shim too.
        runs = [command for command in self.commands if "python3 -I scripts/" in command]
        self.assertEqual(len(runs), 3)
        for command in runs:
            with self.subTest(command=command):
                for match in re.finditer(r"(\S+) -I scripts/", command):
                    prefix = command[: match.start()]
                    self.assertEqual(match.group(1), "/usr/bin/python3")
                    self.assertTrue(prefix.endswith("xcrun_nocache=1 "), prefix)

    def test_the_release_reads_the_r2_account_from_the_keychain_first(self):
        # Before the token or sign_update is on disk.
        read = self.index(KEYCHAIN_READ)
        release = self.commands[self.index("scripts/release.py --prebuilt")]

        self.assertLess(self.index("mktemp -d"), read)
        self.assertLess(read, self.index("scripts/sparkle_tools.py"))
        self.assertLess(read, self.index(WRITE_TOKEN))
        expected = f'--updates-auth "$auth_dir/r2.curlrc" --r2-account {KEYCHAIN_ACCOUNT}'
        self.assertIn(expected, release)

    def test_the_work_folder_is_in_the_home_folder(self):
        # Kept once the token is deleted, for finishing a step by hand.
        named = self.index(f"work_root={WORK_ROOT}")
        release = self.commands[self.index("scripts/release.py --prebuilt")]
        python = "xcrun_nocache=1 /usr/bin/python3 -I scripts/release.py"

        self.assertLess(named, self.index('mkdir -p -m 700 "$work_root"'))
        self.assertIn(f'TMPDIR="$work_root" {python}', release)


class ReleasingAccountTests(unittest.TestCase):
    """RELEASING.md names no Cloudflare account: whatever reaches the
    bucket from the Mac reads it from the login keychain."""

    @classmethod
    def setUpClass(cls):
        cls.commands = sh_commands(RELEASING.read_text(encoding="utf-8"))

    def test_every_run_with_the_token_reads_the_account_first(self):
        # The smoke test and the release from the Mac: each reads the
        # account before it writes the token's config, and goes on only
        # if that worked.
        runs = [
            index
            for index, cmd in enumerate(self.commands)
            if "scripts/release.py" in cmd and "--updates-auth" in cmd
        ]
        self.assertEqual(len(runs), 2)
        for run in runs:
            with self.subTest(command=self.commands[run]):
                before = self.commands[:run]
                read = len(before) - 1 - before[::-1].index(KEYCHAIN_READ)
                token = len(before) - 1 - before[::-1].index(WRITE_TOKEN)
                self.assertLess(read, token)
                chain = self.commands[read:run]
                self.assertTrue(all(cmd.endswith(" &&") for cmd in chain), chain)
                self.assertIn(f" --r2-account {KEYCHAIN_ACCOUNT}", self.commands[run])

    def test_the_bucket_by_hand_reads_the_account_first(self):
        # As When a step fails defines it for s3: no bucket unless
        # r2_account_id worked.
        bucket = 'bucket="https://$r2_account.r2.cloudflarestorage.com/sashwire-updates"'
        index = self.commands.index(bucket)

        self.assertEqual(self.commands[index - 1], KEYCHAIN_READ)

    def test_the_keychain_item_sits_with_the_token_and_is_set_with_a_prompt(self):
        # -w last: security prompts, so the value is on no command line.
        # Only r2_account_id reads it.
        text = RELEASING.read_text(encoding="utf-8")
        self.assertEqual(self.commands.count(KEYCHAIN_SETUP), 1)
        self.assertEqual(self.commands.count(ACCOUNT_HELPER), 1)
        self.assertEqual(text.count(KEYCHAIN_LOOKUP), 1)
        self.assertEqual(self.commands.count(KEYCHAIN_READ), 3)
        self.assertNotIn("r2-account-id", text)

    def test_the_failures_name_the_helpers_message(self):
        text = RELEASING.read_text(encoding="utf-8")
        failures = " ".join(text.split("\n### When a step fails\n", 1)[1].split("\n### ", 1)[0].split())

        self.assertIn(ACCOUNT_REFUSED, failures)

    def test_ci_gets_the_account_as_a_secret(self):
        # gh prompts, so the value is on no command line; listed with the
        # other secrets.
        text = RELEASING.read_text(encoding="utf-8")
        self.assertEqual(self.commands.count(f"gh secret set {ACCOUNT_SECRET} --env release"), 1)
        self.assertNotIn("gh variable", text)
        self.assertEqual(text.count(f"   | `{ACCOUNT_SECRET}` | "), 1)


def account_helper():
    """The sh block of RELEASING that defines r2_account_id, dedented."""
    blocks, block = [], None
    for line in RELEASING.read_text(encoding="utf-8").splitlines():
        if line.strip().startswith("```"):
            if block is not None:
                blocks.append(textwrap.dedent("\n".join(block)))
            block = [] if line.strip() == "```sh" and block is None else None
            continue
        if block is not None:
            block.append(line)
    return [found for found in blocks if ACCOUNT_HELPER in found]


class AccountHelperTests(unittest.TestCase):
    """RELEASING's r2_account_id, in macOS's bash 3.2 and zsh, with a
    stand-in for /usr/bin/security: it prints the keychain's account ID,
    or fails with a message that doesn't show the value."""

    SHELLS = (("/bin/bash", "--noprofile", "--norc"), ("/bin/zsh", "-f"))
    # Says what the keychain holds as `security -w` does, or fails as it
    # does for a missing item; refuses any other lookup.
    STUB = textwrap.dedent(
        """\
        #!/bin/sh
        [ "$*" = "find-generic-password -s sashwire-r2 -a account-id -w" ] || exit 99
        if [ "$STUB_STATUS" != 0 ]; then
          echo "security: The specified item could not be found in the keychain." >&2
          exit "$STUB_STATUS"
        fi
        printf '%s\\n' "$STUB_SAYS"
        """
    )

    # Words that run a command some other way than by the path given.
    INDIRECT = re.compile(r"\b(?:command|builtin|env|exec|eval)\b", re.IGNORECASE)
    # Any absolute path: once SECURITY is taken out, none may be left.
    ABSOLUTE = re.compile(r"(?<![\w.])/\w")

    @classmethod
    def setUpClass(cls):
        blocks = account_helper()
        cls.helper = blocks[0] if len(blocks) == 1 else None

    def setUp(self):
        self.assertIsNotNone(self.helper, "RELEASING defines r2_account_id once")
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.stub = Path(folder.name) / "security"
        self.stub.write_text(self.STUB)
        self.stub.chmod(0o700)
        # Before any shell runs.
        self.script = self.stand_in_script(self.helper)

    def stand_in_script(self, helper):
        """`helper` calling the stand-in instead of /usr/bin/security,
        then r2_account_id. Fails unless that path is the only way
        `helper` can reach security: any other could reach the real
        keychain and print its ID in CI's unmasked log. zsh's `command -p`
        finds /usr/bin/security whatever PATH says, and macOS's file
        system ignores case."""
        named = helper.count(SECURITY)
        mentioned = len(re.findall(r"\bsecurity\b", helper, re.IGNORECASE))
        self.assertGreater(named, 0, "r2_account_id names /usr/bin/security")
        self.assertEqual(mentioned, named, "r2_account_id names security only as /usr/bin/security")
        self.assertIsNone(self.INDIRECT.search(helper), "r2_account_id runs nothing indirectly")
        others = helper.replace(SECURITY, "")
        self.assertIsNone(self.ABSOLUTE.search(others), "r2_account_id names no other path")

        # The stand-in by its path, and first in PATH.
        script = helper.replace(SECURITY, str(self.stub)) + "\nr2_account_id\n"
        self.assertNotIn(SECURITY, script)
        return script

    def call(self, shell, says, status=0):
        script = self.script
        env = {
            "PATH": f"{self.stub.parent}:/usr/bin:/bin",
            "LANG": "en_US.UTF-8",
            "STUB_SAYS": says,
            "STUB_STATUS": str(status),
        }
        return subprocess.run([*shell, "-c", script], capture_output=True, text=True, env=env, timeout=30)

    def test_it_reaches_security_only_by_the_path_it_replaces(self):
        # Each could reach the real keychain (stand_in_script).
        others = (
            "command -p security",
            "builtin command security",
            "env security",
            "exec /usr/bin/security",
            "eval /usr/bin/security",
            "/usr//bin/security",
            "/usr/bin/./security",
            "/usr/bin/Security",
            "/bin/sh -c security",
            "PATH=/usr/bin security",
        )
        for other in others:
            with self.subTest(other=other):
                with self.assertRaises(AssertionError):
                    self.stand_in_script(self.helper.replace(SECURITY, other))

    def test_it_prints_the_accounts_id(self):
        for shell in self.SHELLS:
            with self.subTest(shell=shell[0]):
                called = self.call(shell, ACCOUNT_ID)

                said = (called.returncode, called.stdout, called.stderr)
                self.assertEqual(said, (0, ACCOUNT_ID + "\n", ""))

    def test_it_refuses_anything_else_without_showing_it(self):
        malformed = (
            "",
            ACCOUNT_ID[:-1],
            ACCOUNT_ID + "0",
            ACCOUNT_ID.upper(),
            " " + ACCOUNT_ID,
            ACCOUNT_ID + "\nx",
            "evil.example/x?y=",
        )
        for shell in self.SHELLS:
            for says in malformed:
                with self.subTest(shell=shell[0], says=says):
                    called = self.call(shell, says)

                    self.assertEqual((called.returncode, called.stdout), (1, ""))
                    self.assertEqual(called.stderr, ACCOUNT_REFUSED + "\n")

    def test_a_missing_item_is_refused_too(self):
        for shell in self.SHELLS:
            with self.subTest(shell=shell[0]):
                called = self.call(shell, ACCOUNT_ID, status=44)

                self.assertEqual((called.returncode, called.stdout), (1, ""))
                self.assertTrue(called.stderr.endswith("\n" + ACCOUNT_REFUSED + "\n"), called.stderr)


class DependabotTests(unittest.TestCase):
    """Dependabot watches the Swift packages and the pinned actions."""

    def test_watches_swift_packages_and_actions_weekly(self):
        config = (WORKFLOWS.parent / "dependabot.yml").read_text(encoding="utf-8")
        for ecosystem in ("swift", "github-actions"):
            with self.subTest(ecosystem=ecosystem):
                self.assertIn(f'package-ecosystem: "{ecosystem}"', config)
        self.assertEqual(config.count('interval: "weekly"'), 2)

    def test_waits_a_week_before_proposing_a_new_release(self):
        # A hijacked package's release is usually caught within days; the
        # cooldown keeps it out of the pull requests until then.
        config = (WORKFLOWS.parent / "dependabot.yml").read_text(encoding="utf-8")
        self.assertEqual(config.count("cooldown:\n      default-days: 7"), 2)


if __name__ == "__main__":
    unittest.main()
