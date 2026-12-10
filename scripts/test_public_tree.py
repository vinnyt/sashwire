"""Tests that the tree points at nothing the public repository lacks.
Run: python3 -I -m unittest discover -s scripts

The public repository is made from main's tree alone: no history, no
issues or pull requests, and no private security review. So no tracked
file may name a review's finding (SR-n, or another review's Fn), link
to a review, or refer to an issue or pull request of this repository
(#n, PR n, pull/n). And as it has one commit, the docs it serves as
current may name no other.
"""

import re
import subprocess
import unittest

import build_app
import release

# The dashes a finding or pull request may be written with: hyphen-minus,
# hyphen, non-breaking hyphen, en and em dash.
DASHES = "\\-\u2010\u2011\u2013\u2014"
# A finding of the private security review, SR-n, with a dash, a space
# or nothing before n; not one inside a word, such as USR-n.
FINDING = re.compile(rf"\bSR[ {DASHES}]?[0-9]")
# A finding of another private review, as "independent review, Fn".
OTHER_FINDING = re.compile(r"\breview,?\s+F[0-9]+\b")
# A link or path to a private review.
REVIEW = re.compile(r"security-review-[0-9]{4}-[0-9]{2}")
# The private reviews themselves, which stay out of the public tree.
PRIVATE = re.compile(r"docs/security-review-[0-9]{4}-[0-9]{2}\.md")
# An issue or pull request as GitHub links it: # and a number, with no
# word, slash, & or # just before it (so not PKCS#12 or &#35;). A number
# never starts with 0, so a colour such as #000 isn't one.
# This guards the public flip: the new repository has none of this one's
# issues or pull requests. Narrow or retire it once the public
# repository's own are referenced.
NUMBER = re.compile(r"(?<![&\w/#])#[1-9][0-9]{0,3}\b")
# A pull request by its number: PR n, PR #n, PR-n, pull request n.
PULL = re.compile(rf"\b(?:PR|[Pp]ull[ -][Rr]equest)s?[ {DASHES}]?#?[0-9]+\b")
# Plans and specs number their own pull requests ("PR n of the design").
OWN_NUMBERING = "docs/superpowers/"
# An issue or pull request by its path, bare (pull/n) or in a URL. One
# of another owner's repository, github.com/OWNER/REPO/pull/n, isn't ours.
PATH = re.compile(r"(?:github\.com/([\w.-]+)/[\w.-]+/)?\b(?:pull|issues)/[0-9]+")
# The owner of this repository and of the private ones beside it.
OWNER = "vinnyt"
# Lines whose #n isn't this repository's, as (file, exact line).
NOT_OURS = {
    # Unicode's annex on text segmentation.
    (
        "Sources/SashwireCore/Text/CellWidth.swift",
        "/// (UAX #29, Swift's `Character`), so a flag, a ZWJ family or a letter",
    ),
    # Quoted from mintty's changelog: mintty's own tracker.
    (
        "docs/research/2026-11-30-iterm2-graphics.md",
        '    Capabilities Feature Reporting (#1341, iTerm2)"). Konsole does not (KDE Discuss feature',
    ),
}
THIS_FILE = "scripts/test_public_tree.py"
# Docs that describe the tree as it is. Plans, specs and acceptance
# notes are dated records, and may name the commits they were made on.
CURRENT_DOCS = [
    "README.md",
    "CONTRIBUTING.md",
    "AGENTS.md",
    "SECURITY.md",
    ".github/pull_request_template.md",
    "docs/TESTING.md",
    "docs/SECURITY-MODEL.md",
    "docs/RUNNER.md",
    "docs/RELEASING.md",
]
# A word that may be a commit's hash, short or full.
HASH = re.compile(r"\b[0-9a-f]{7,40}\b")


def tracked_texts():
    """Each tracked text file's name and text, binary ones skipped."""
    listed = subprocess.run(
        [*release.GIT, "-C", str(build_app.ROOT), "ls-files", "-z"],
        check=True,
        capture_output=True,
    ).stdout.decode()
    for name in listed.split("\0"):
        path = build_app.ROOT / name
        if not name or not path.is_file():
            continue

        data = path.read_bytes()
        if b"\0" in data:
            continue

        yield name, data.decode("utf-8", errors="replace")


def git(*arguments):
    """Runs git in the repository, with no global config or hook."""
    return subprocess.run(
        [*release.GIT, "-C", str(build_app.ROOT), *arguments], capture_output=True, text=True
    )


def commits(text):
    """The words in `text` that name a commit in this repository."""
    words = sorted(set(HASH.findall(text)))
    return [word for word in words if git("cat-file", "-e", f"{word}^{{commit}}").returncode == 0]


def allowed(name, line):
    """Whether the #n in `line` of `name` is a known one not ours."""
    if (name, line) in NOT_OURS:
        return True

    # This file quotes the allowed lines.
    return name == THIS_FILE and any(text in line for _, text in NOT_OURS)


def ours(path):
    """Whether a PATH match names an issue or pull request of this owner's,
    or one with no repository named."""
    owner = path.group(1)
    return owner is None or owner.lower() == OWNER


def hits(name, text):
    """Each place in `text`, from file `name`, that points at what the
    public repository lacks, as "file:line: what"."""
    found = []
    for number, line in enumerate(text.splitlines(), start=1):
        matches = [m for pattern in (FINDING, OTHER_FINDING, REVIEW) for m in pattern.finditer(line)]
        matches += [m for m in PATH.finditer(line) if ours(m)]
        if not name.startswith(OWN_NUMBERING):
            matches += PULL.finditer(line)
        if not allowed(name, line):
            matches += NUMBER.finditer(line)

        found += [f"{name}:{number}: {match.group()}" for match in matches]
    return found


class PublicTreeTests(unittest.TestCase):
    # Show every place found, not the first few.
    maxDiff = None

    def test_no_tracked_file_points_at_what_the_public_tree_lacks(self):
        names = []
        found = []
        for name, text in tracked_texts():
            names.append(name)
            if PRIVATE.fullmatch(name):
                continue

            found += hits(name, text)

        # The control: git listed this file.
        self.assertIn(THIS_FILE, names)
        self.assertEqual(found, [])

    def test_current_docs_name_no_commit(self):
        # The public repository's one commit is new, so a hash here would
        # name nothing there.
        found = {}
        for name in CURRENT_DOCS:
            named = commits((build_app.ROOT / name).read_text(encoding="utf-8"))
            if named:
                found[name] = named

        self.assertEqual(found, {})

    def test_the_commit_check_finds_a_commit_and_nothing_else(self):
        head = git("rev-parse", "HEAD").stdout.strip()
        tree = git("rev-parse", "HEAD^{tree}").stdout.strip()

        # The controls: HEAD, short and full, and its tree, which is no
        # commit.
        self.assertEqual(commits(f"as of {head[:7]}, or {head}"), sorted([head[:7], head]))
        self.assertEqual(commits(f"the tree {tree}, field 1.2.840.113635"), [])

    def test_each_allowed_line_is_still_there(self):
        texts = dict(tracked_texts())
        for name, line in sorted(NOT_OURS):
            with self.subTest(file=name):
                self.assertIn(line, texts[name].splitlines())

    def test_the_check_finds_each_kind(self):
        # Built here, so this file holds none of them.
        planted = [
            f"(SR-{3}, fixed later)",
            f"(SR {3})",
            f"(SR{3})",
            # Hyphen, non-breaking hyphen, en and em dash.
            *[f"SR{dash}{3}" for dash in "\u2010\u2011\u2013\u2014"],
            f"[the review](security-review-{2026}-{12}.md)",
            f"(independent review, F{2})",
            f"independent review F{5}",
            f"fixed by #{77}.",
            f"#{64} moves CI",
            f"PR {64} moves CI",
            f"PR #{64} moves CI",
            f"PR#{64} moves CI",
            *[f"PR{dash}{64}" for dash in "-\u2010\u2011\u2013\u2014"],
            f"pull request {71}",
            f"Pull request #{71}",
            f"see pull/{64}",
            f"https://github.com/vinnyt/sashwire/pull/{64}",
            f"https://github.com/vinnyt/sashwire/issues/{5}",
        ]
        for line in planted:
            with self.subTest(line=line):
                self.assertNotEqual(hits("docs/X.md", line), [])

    def test_plans_and_specs_may_number_their_own_pull_requests(self):
        line = f"PR {1} `feat/x` (Tasks 1-3), then PR {2}"
        for name in ("docs/superpowers/plans/X.md", "docs/superpowers/specs/X.md"):
            with self.subTest(file=name):
                self.assertEqual(hits(name, line), [])
                # The controls: #n is still found there, and PR n elsewhere.
                self.assertNotEqual(hits(name, f"merged in #{64}"), [])
        self.assertNotEqual(hits("docs/X.md", line), [])

    def test_the_check_passes_what_isnt_ours(self):
        lines = [
            "reads the PKCS#12 it writes",
            "https://github.com/warpdotdev/warp/issues/16586",
            "https://github.com/ghostty-org/ghostty/pull/8000",
            "&#35; and ##3",
            "CAS-95, version 0.4.1",
            "USR-1, MSR-2 and SR-IOV",
            "color: #000; border: #0000",
            "PRIO_DARWIN_BG; pull requests run CI",
            "press F2, then review it",
        ]
        for line in lines:
            with self.subTest(line=line):
                self.assertEqual(hits("docs/X.md", line), [])
        for name, line in NOT_OURS:
            with self.subTest(file=name):
                self.assertEqual(hits(name, line), [])


if __name__ == "__main__":
    unittest.main()
