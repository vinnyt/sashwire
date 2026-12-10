# The release runner

The release's `build` and `release` jobs run on the owner's Mac
(`github-release` runs on GitHub's), on self-hosted runners labelled
`self-hosted` and `sashwire-release`. They run as `sashwire-runner`,
a standard macOS user of its own, in a session of its own, so a job
there can't open the owner's keychains, SSH keys or home, nor anyone
else's home, nor reach a login session (CAS-95). Each job gets a
just-in-time runner that takes that one job and no other, in a runner
folder made for it. Nothing runs between releases.
`scripts/runner_session.py` does all of this; the owner starts it for a
release, from root's copy (Where it is). Only its runners carry
`sashwire-release`. CI's `test` job runs on GitHub's runners
(`xcode-27`), never on this Mac, where a pull request's code, a fork's
included, would run; a release runner never takes it. The owner's old
runner, `sashwire-mac` (labels `self-hosted`, `macOS`, `ARM64`), which
ran CI as the owner, goes once nothing needs it (Removing the old
runner). The release runner can be set up any time (Setting it up);
until it is, a tagged release's jobs wait for a runner with that label,
which nothing else serves, and GitHub fails them after 24 hours. To
move the release back to GitHub's runners too, see the end.

## Where it is

- **User:** `sashwire-runner`, standard (in none of the groups `admin`,
  `wheel`, `operator`), hidden from the login window, home
  `/Users/sashwire-runner`, mode 700.
- **Scripts:** `/opt/sashwire-runner-scripts`, mode 755, holding root's
  copies of `runner_session.py` and `check_runner_user.py`, mode 644,
  which every user can read and only root can change. Root runs only
  these, never the checkout's, which whatever runs as the owner can
  change, and with the Command Line Tools' Python, by its full path,
  with `-I -S` (What the jobs need); each command refuses to run from
  anywhere else, or while a copy, a folder above it or that Python
  isn't root's alone (Setting it up, step 4; Updating the scripts).
- **Root's folder:** `/opt/sashwire-runner`, mode 700, with one ACL
  entry, `user:sashwire-runner allow search`, which `runner_session.py`
  sets before each job: the runner's user may pass through it, no one
  else but root may open it. Its `session.lock`, root's, mode 600, is
  held by `jobs`, `check` and `clear` while each runs: one at a time.
- **Runner archive:** `/opt/sashwire-runner/actions-runner-osx-arm64-2.338.2.tar.gz`,
  which `runner_session.py` checks against its SHA-256 before each job.
- **Runner folder:** `/opt/sashwire-runner/runner`, made for each job and
  deleted after it. Root owns it and everything unpacked into it, such as
  `run.sh`, `bin/`, `.env` and `.path`; it is sticky, so the runner's user
  can add its own files there (its credentials, `_diag`, the work folder
  `_work`) but change none of root's. Only root and the runner's user can
  reach it, through root's folder. The work folder's path holds only
  ASCII letters, digits, `.`, `_`, `-` and `/`, with no symbolic link: the
  release's **Stop build processes** step refuses any other checkout path.
- **Daemon:** `/Library/LaunchDaemons/digital.homelab.sashwire.runner.plist`,
  `system/digital.homelab.sashwire.runner`, only while a job runs. No
  LaunchAgent, nothing at login or at load, nothing that restarts it.
- **Runners on GitHub:** one per job, `sashwire-release-DATE-TIME-N`,
  labelled `self-hosted` and `sashwire-release` and nothing else, gone
  with its job. `runner_session.py` removes any that no job took.
  GitHub's docs don't say whether it adds the default labels (an OS and
  an architecture) to a just-in-time runner, with which it could take a
  job that asks for them: `runner_session.py` checks the labels GitHub
  gives each, and if there are others, starts none and removes them.
- **Release work folders:** `/Users/sashwire-runner/.sashwire-release-work`,
  which the release makes, mode 700, and keeps (Release work folders,
  below).

GitHub queues a job while no runner is there and fails it after 24
hours. One job runs at a time.

## What the jobs need

- **Xcode 27.2 as `/Applications/Xcode.app`.** Each job selects it with
  `DEVELOPER_DIR`, set in the workflow (no sudo, no `xcode-select`), and
  stops if it is another version.
- **Apple's Command Line Tools in `/Library/Developer/CommandLineTools`**,
  for root's Python, `/Library/Developer/CommandLineTools/usr/bin/python3`: root runs only that one, by that
  full path, with `-I -S`, so it reads no `.pth` file, nothing from the
  current folder and nothing from the environment. Xcode's Python is in
  `/Applications`, which every admin user can change, and so whatever
  runs as you. Each command of
  `runner_session.py` also checks that every folder that Python runs or
  imports from is root's and writable by root alone; that Python has
  started by then, so the check finds a setup to fix before the next
  run and guards none under way: the full path is what does. If
  `/Library/Developer/CommandLineTools/usr/bin/python3 --version` doesn't print 3.9 or later,
  install them: `xcode-select --install`.
- **Gatekeeper assessments on** (`spctl --status`), for the release.
- **Apple's Developer ID G2 intermediate in the System keychain**
  (Setting it up, step 3), so codesign can build the release identity's
  chain.
- **The runner's own user, in its own session.** The first step of
  `build` and of `release`, **Runner user**, stops the job unless it runs as
  `sashwire-runner`, a standard user, with HOME `/Users/sashwire-runner`,
  which it can list; in launchd's session or its own, not another user's
  login session (`launchctl manageruid`); and unable to list or enter
  any person's home: each user's from UID 501 up, or in `/Users`. Other
  folders in `/Users`, such as `Shared`, aren't homes. It runs each tool
  by its absolute path. Of another account it names only a home outside
  `/Users` that it can open, with its UID, never a name or a home in
  `/Users`.

## Its environment

The owner's shell holds tokens, and SwiftPM prints a failed command's
environment into the job's log. So the daemon gives the runner only
`HOME`, `USER`, `LOGNAME`, `LANG` and `PATH`, and `TMPDIR` from the
user's own `getconf DARWIN_USER_TEMP_DIR`. The runner folder's `.env`
holds only `LANG`, and `.path`
`/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin`. So jobs run macOS's
`/usr/bin/python3` (3.9), whatever a developer's `PATH` finds first;
`scripts/test_runner_python.py` checks that every script loads with it.
No token is in either file, nor `DEVELOPER_DIR`, which each job sets.
The runner's config comes in a file only its user can read, which the
daemon reads into `ACTIONS_RUNNER_INPUT_JITCONFIG` and deletes as it
starts; the runner takes it from there and removes it from its
environment.

## Setting it up

Once, any time: no other runner takes the release's jobs, and these
runners take no CI job. At the Mac, logged in as the owner, in
Terminal, in the repository's checkout. No release may run meanwhile. `# (admin)` marks a
command that runs `sudo`, which asks for the owner's password and then
remembers it for a few minutes. Each block is one command, or a chain
that stops at the first failure: paste it whole.

1. **Create the user**, standard (no `-admin`), hidden from the login
   window, its home closed to others, and kept out of cron and at:

   ```sh
   sudo sysadminctl -addUser sashwire-runner -fullName "Sashwire runner" -password - &&
   sudo dscl . create /Users/sashwire-runner IsHidden 1 &&
   { [ -d /Users/sashwire-runner ] || sudo createhomedir -c -u sashwire-runner; } &&
   sudo chmod 700 /Users/sashwire-runner &&
   echo sashwire-runner | sudo tee -a /usr/lib/cron/cron.deny > /dev/null &&
   echo sashwire-runner | sudo tee -a /usr/lib/cron/at.deny > /dev/null &&
   ls -ld /Users/sashwire-runner   # (admin)
   ```

   `-password -` then asks for the new user's password: make it long and
   random and keep it in your password manager. Nothing needs it day to
   day. sysadminctl may warn that the user gets no SecureToken: that is
   right, it must not unlock FileVault. The last line must show
   `drwx------` and `sashwire-runner`. In System Settings, General,
   Sharing, set Remote Login's and Screen Sharing's "Allow access for" to
   "Only these users", without it.

2. **Close every person's home to it.** Each job stops at Runner user
   while it can list or enter any person's home. Your own:

   ```sh
   chmod 700 "$HOME"
   ```

   macOS makes a home `drwxr-x---`, group `staff`, and every local user
   is in `staff`: so any other account, the runner's included, could
   list your home and read what is group-readable there, such as
   `~/development` (this checkout and every other project, and the
   secrets kept in them), `~/.gitconfig`, `~/.config` and `~/.claude`.
   With `chmod 700`, no other account and no File Sharing guest can open
   it; `~/Public` and its Drop Box stop working for them. Your own access
   doesn't change. To undo: `chmod 750 "$HOME"`.

   Another person's home is theirs to close: they decide.
   They can run `chmod 700 ~` themselves, or you can, with their say,
   `sudo chmod 700 /Users/NAME` `# (admin)`. Until each is closed, every
   job stops at Runner user. Step 5 names every home the runner's user
   can still open.

3. **Add Apple's Developer ID G2 intermediate** to the System keychain:

   ```sh
   dir=$(mktemp -d) &&
   curl -fsSL -o "$dir/DeveloperIDG2CA.cer" https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer &&
   echo "f16cd3c54c7f83cea4bf1a3e6a0819c8aaa8e4a1528fd144715f350643d2df3a  $dir/DeveloperIDG2CA.cer" | shasum -a 256 -c - &&
   sudo security add-certificates -k /Library/Keychains/System.keychain "$dir/DeveloperIDG2CA.cer"   # (admin)
   rm -rf -- "$dir"
   ```

   The release's Developer ID Application certificate is issued by
   Apple's Developer ID Certification Authority G2. macOS ships only the
   first one, so a new account can't build the chain, unless the
   release's `.p12` carries the intermediate: codesign then fails with
   `unable to build chain to self-signed root` and
   `errSecInternalComponent`, and `find-identity -v` lists no valid
   identity. It is public: the same certificate is in every released
   app's signature. Its SHA-256 above is the one Sashwire.app's signature
   carries (`codesign -d --extract-certificates`), checked against
   Apple's download on 2026-12-07. If the hash doesn't match, nothing is
   added.

4. **Put the runner archive and the scripts in root's folders**, on a
   reviewed `main` (`git switch main && git pull --ff-only` first):

   ```sh
   git fetch -q origin &&
   git diff --quiet origin/main -- scripts/runner_session.py scripts/check_runner_user.py &&
   dir=$(mktemp -d) &&
   curl -fsSL -o "$dir/actions-runner-osx-arm64-2.338.2.tar.gz" https://github.com/actions/runner/releases/download/v2.338.2/actions-runner-osx-arm64-2.338.2.tar.gz &&
   (cd "$dir" && echo "25a065af409ffa317ab4d5a3b614dd15fc9c40f2172bc1b35a1b1258e919a388  actions-runner-osx-arm64-2.338.2.tar.gz" | shasum -a 256 -c -) &&
   sudo install -d -o root -g wheel -m 700 /opt/sashwire-runner &&
   sudo install -o root -g wheel -m 644 "$dir/actions-runner-osx-arm64-2.338.2.tar.gz" /opt/sashwire-runner/ &&
   sudo install -d -o root -g wheel -m 755 /opt/sashwire-runner-scripts &&
   sudo install -o root -g wheel -m 644 scripts/runner_session.py scripts/check_runner_user.py /opt/sashwire-runner-scripts/   # (admin)
   rm -rf -- "$dir"
   ```

   The `git diff` line stops the chain unless both scripts are `main`'s
   as GitHub has it. Root runs only these copies; whatever runs as you
   could change the checkout's, or your shell or git, which no step here
   can rule out (SECURITY-MODEL.md, Known limit 16). CI no longer runs
   here, but the old runner, until you remove it (Removing the old
   runner), runs as you any job that asks for its labels: remove it
   first. That stops later jobs but undoes nothing earlier ones did,
   those of Dependabot's pull requests, which moved actions, among them:
   install only once you have reviewed every job it ran since you last
   checked.

   The SHA-256 is the one the v2.338.2 release notes give for
   `actions-runner-osx-arm64-2.338.2.tar.gz` (the `BEGIN SHA osx-arm64`
   line, https://github.com/actions/runner/releases/tag/v2.338.2), and
   the one its download had on 2026-12-07; `runner_session.py` pins the
   same, and `scripts/test_runner_session.py` checks they agree.

5. **Check the account in the runner's session.** First copy some text,
   so the pasteboard check has something to find, then:

   ```sh
   echo sashwire-runner-probe | pbcopy
   sudo /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py check "$HOME"   # (admin)
   ```

   First it loads a harmless agent, `digital.homelab.sashwire.probe`,
   into `sashwire-runner`'s launchd domain, as a job could, and stops
   unless booting out the domain removes it: that is what keeps a job's
   agents from the next job, and only a Mac can show it. Then it empties
   the user's home and folders, as before a job, and starts root's copy
   of `check_runner_user.py` as `sashwire-runner` in the LaunchDaemon a
   job gets, with no secret, and shows what it prints. It
   checks that it runs as `sashwire-runner`, a standard user, with its own
   HOME, closed to others; that it can open no person's home (it names
   each one it can, and checks `"$HOME"`, yours, is among those it
   tried); that it runs in a session of its own, from which `pbpaste`
   reads nothing and `open -a Calculator` starts nothing (if Calculator
   appears on your screen, that check failed: quit it); Xcode 27.2
   through `DEVELOPER_DIR`, `/opt/homebrew/bin` and `/usr/bin/python3`;
   the G2 intermediate; and that codesign signs and verifies a test
   binary with a throwaway self-signed identity, in a temporary keychain
   set up as the release's **Keychain** step sets up its own. That
   briefly puts the keychain first in the runner user's search list.
   Before it does, the check prints how to put the list back (`NOTE`);
   then it puts the list back and deletes the keychain, with Ctrl-C held
   off until that is done. If making the keychain changed the user's
   default keychain, it sets that back and says so (`WARN`). Each check
   prints PASS, WARN, FAIL or NOTE, then a verdict. Fix every FAIL and run
   it again until it says `Verdict: PASS`. That verdict covers only what
   it checked: it signed with a throwaway identity, not the Developer ID
   one, which only a release's **Keychain** step sets up.

## Running it for a release

Before pushing the tag (RELEASING.md, Releasing from CI), in a Terminal
window of its own:

```sh
caffeinate -i /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py serve   # (admin)
```

As the owner, it asks GitHub (`gh`, signed in as the owner) for two
just-in-time runners, one for `build` and one for `release`, and never
shows their configs. Then it runs itself as root through `sudo`, once,
and for each runner in turn: boots out `sashwire-runner`'s launchd
domain, with any agent a job loaded there, and stops if the domain
still lists a service from a file someone but root could change, or
from none, whatever its label; stops every process the user still runs,
waits 11 seconds and stops if one came back (launchd restarts a job no
sooner than 10 seconds after it ends), or if the user has a crontab or
an at job; stops if a volume is mounted in the user's home or folders,
or the user mounted one; empties, as that user, its home, but for the
release work folders (below), and its temporary and cache folders,
through no link and onto no other volume, closes its home (mode 700),
and stops if anything is left (When a job can't start, below); does all
that went before the emptying again, for whatever the emptying left; unpacks a new runner folder from the checked archive;
and starts the daemon. So `build` fetches SwiftPM's packages afresh
each time. It shows the runner's output as plain text, such as
`Listening for Jobs` and `Running job: build`. When the job ends, it
boots the daemon out, stops what is left of the user's processes and
deletes the folder and the plist; Ctrl-C does the same at any time,
and so does `serve` when it stops a job (below). Once both jobs have
run, it removes the runners and ends. `caffeinate -i` keeps the Mac
awake meanwhile.

Before it asks for any runner, `serve` reads GitHub's open runs
(requested, pending, waiting, queued or in progress), as you, with
GETs only. It registers none, and names the run, unless each is the
release's own or your own with no job a release runner would take. The
release's own is a push of a `v*` tag, from
`.github/workflows/release.yml`, its code from this repository, started
(and any re-run) by the repository's owner; the tag must be there at
the run's commit, and no branch may share its name. A run from anyone
else, such as a fork's pull request, stops it whatever its jobs ask
for, since a job it starts later could ask for a release runner: wait
for it to end, or cancel it (`gh run cancel ID`), then serve again. If
GitHub can't be asked, or answers in a way `serve` can't read, it stops
too.

While root runs the jobs, `serve` keeps watching, every 2 seconds from
before the first runner starts: when one of its runners takes a job, it
finds that job's run and checks it the same way. If the run isn't the
release's own, or `serve` can't tell (the runner was gone before
`serve` saw its job, GitHub named no job within 10 seconds, or GitHub
couldn't be asked, or gave no answer within 30 seconds), it says why
and closes root's input. Root, which looks at that input each second,
then boots the daemon out, deletes the runner folder and starts no
other job; `serve` removes the runner. That can't stop the job's first
seconds: it has run as `sashwire-runner` until then, a few seconds as
a rule, 15 to 20 if GitHub is slow to name the job, and up to 30
seconds a call if GitHub stalls (SECURITY-MODEL.md, Known limit 16).
What keeps an outside job off these runners is GitHub's approval setting
and these rules, with the check before any runner exists:

- **Fork pull request workflows need approval:** the repository's
  Settings, Actions, General, Approval for running fork pull request
  workflows from contributors, must be "Require approval for all
  external contributors".
- **Never approve an outside contributor's workflow run while `serve`
  runs.** Once the repository is public, a fork's pull request can
  change a workflow to ask for `sashwire-release`. Its run gets no
  secret, but on a release runner its code would run on this Mac as
  `sashwire-runner`, and the release's own job would be left without a
  runner.
- **Read any pull request that touches `.github/` before approving its
  run**, at any time: a changed workflow decides where its jobs run.

A just-in-time runner takes whichever waiting release job it is
offered first, such as another tag's `build`: if `release` is left
waiting, serve one more with `--jobs 1`. To see what waits:

```sh
gh run list --status queued
```

### When a job can't start

`runner_session.py` names what stops it, each path and label quoted as
one shell word, on one line. For what a job left, once `serve` has
ended (it refuses while `serve`'s jobs run, between them too, or the
check runs: each holds root's `session.lock`), run:

```sh
sudo /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py clear   # (admin)
```

If it says `jobs`, `check` or `clear` is running, one is, with the PID
it names: wait for it to end, or stop it with Ctrl-C where it runs.
The lock ends with it; there is nothing to delete.

It takes no path and runs nothing through a shell. It boots out each
service `sashwire-runner`'s launchd domain still holds from a file
someone but root could change, or from none, whatever its label, such
as a simulator device CoreSimulator submitted (`path = (submitted by
…)`): it hands launchctl the label as an argument, and says where each
came from. Then, as before a job, it stops the user's processes; and,
as the user, makes its temporary or cache folder a real folder again
if a job made it a link, removing only the link, and empties its home,
but for the release work folders, and its temporary and cache folders,
through no link and onto no other volume. It names whatever it still
couldn't remove.

It unmounts nothing. If a volume is mounted in the user's home or
folders, or the user mounted one anywhere, it stops and prints, for
each, the command that unmounts it, its path quoted: `sudo /sbin/umount
'PATH'`. See what the volume is before you run that. A crontab or an at
job it leaves for you to read first: remove the crontab with `sudo
crontab -r -u sashwire-runner`; list at jobs with `sudo atq`, and
remove one with `sudo atrm NUMBER`.

## Release work folders

`release.py` makes each release's work folder, a `sashwire-release-*`
folder (`release: work files are in …` after a failure), in `TMPDIR`,
which the release's **Work folder** step sets to `.sashwire-release-work`
in the home of the user it runs as:

- from CI, `/Users/sashwire-runner/.sashwire-release-work`, which only
  the runner's user can open;
- from the Mac (RELEASING.md, Releasing from the Mac), your own
  `~/.sashwire-release-work`.

Each holds the app, the zip, the feed and the feed as the site last
served it, and no key. `runner_session.py work` reaches CI's as the
runner's user:

```sh
sudo /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py work list   # (admin)
sudo /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py work copy sashwire-release-XXXXXXXX "$HOME"   # (admin)
sudo /Library/Developer/CommandLineTools/usr/bin/python3 -I -S /opt/sashwire-runner-scripts/runner_session.py work delete sashwire-release-XXXXXXXX   # (admin)
```

`list` prints each folder and when it last changed. `copy` copies the
folder's files, but not the folders in it (the app), to a new folder of
yours, `~/.sashwire-release-work/sashwire-release-XXXXXXXX`, mode 700,
and prints its path: finish a failed release by hand from that copy
(RELEASING.md, When a step fails). It reads as the runner's user and
writes as you, through no link, and never into a folder already there.
It takes at most 64 MiB a file and 128 MiB in all (the 0.4.0 zip is 4
MB), refusing more before it writes anything.
`delete` deletes the folders it is given, as the runner's user: a link,
not what it names. Root itself opens nothing in either home. Copy a
folder before serving another release, whose jobs run as the same user
and could change it. Once a release is live, delete its folders: CI's
with `work delete`, yours with `rm -r
~/.sashwire-release-work/sashwire-release-XXXXXXXX`.

## Removing the old runner

CI used to run on the owner's own runner, `sashwire-mac` (labels
`self-hosted`, `macOS`, `ARM64`), in `~/actions-runners/sashwire`, with a
LaunchAgent that ran it as the owner. While it is registered and
running, a job that asks for its labels runs on this Mac as you, with
your keychains, SSH keys, `gh` login and home. These workflows don't
ask for it, but until CI's move to GitHub's runners is on the `main` of
the repository it was registered to, CI there does: removed sooner,
each pull request's required check there waits for it. So remove it
after the last merge there that still needs it, and before that
repository is renamed or deleted. Only the owner can; these are the
runner's own steps:

1. **On GitHub,** in the Settings of the repository it was registered
   to, Actions, Runners, click `sashwire-mac`, then **Remove**. GitHub
   shows a command for the Mac, with a token, and **Force remove this
   runner**: force remove it. Step 2 deletes the Mac's copy, and the
   command would put the token on the screen and on a command line.
2. **At the Mac,** as you, stop and uninstall its service, then delete
   it and its logs:

   ```sh
   cd ~/actions-runners/sashwire &&
   ./svc.sh stop && ./svc.sh uninstall &&
   cd && rm -rf ~/actions-runners/sashwire ~/Library/Logs/actions.runner.vinnyt-sashwire.sashwire-mac &&
   rmdir ~/actions-runners
   security list-keychains -d user   # no release.keychain-db left
   ```

   `svc.sh uninstall` removes the LaunchAgent,
   `~/Library/LaunchAgents/actions.runner.vinnyt-sashwire.sashwire-mac.plist`.
   Releases once ran on this runner as you: the last line must list no
   `release.keychain-db`.
3. **Check** that
   `gh api repos/OWNER/NAME/actions/runners --jq '.runners[].name'`,
   with `OWNER/NAME` the repository it was registered to, by the name it
   has then, lists no `sashwire-mac`, and `ls ~/Library/LaunchAgents` no
   `actions.runner.` file. Once that repository is renamed, its old name
   may name another, which never had the runner: such a check passes
   whatever is left.

## At the public flip

The repository is made afresh as a new `vinnyt/sashwire`, and nothing
here stays registered between releases: `runner_session.py` asks the
new repository, by the same name, for each job's runner.

Right after the new repository is made public, turn on in its settings
what GitHub refuses while a repository is private, or what matters
only once it is public:

- private vulnerability reporting, where SECURITY.md sends reporters;
- for fork pull request workflows, "Require approval for all external
  contributors";
- for Actions, "Require actions to be pinned to a full-length commit
  SHA" (pinning, not a list of allowed actions: any action pinned to a
  commit SHA may still run);
- secret scanning and push protection.

Then check two of them; each prints `true`:

```sh
gh api repos/vinnyt/sashwire/private-vulnerability-reporting --jq .enabled
gh api repos/vinnyt/sashwire/actions/permissions --jq .sha_pinning_required
```

## Updating the scripts

Root runs its copies in `/opt/sashwire-runner-scripts` until you install
new ones. Once a pull request that changes `scripts/runner_session.py`
or `scripts/check_runner_user.py` is merged, in the checkout:

```sh
git switch main && git pull --ff-only &&
git diff --quiet origin/main -- scripts/runner_session.py scripts/check_runner_user.py &&
sudo install -o root -g wheel -m 644 scripts/runner_session.py scripts/check_runner_user.py /opt/sashwire-runner-scripts/   # (admin)
```

As in Setting it up, step 4: only from a reviewed `main`.

## Updating the runner

GitHub stops sending jobs to a runner some time after a newer release,
and a runner here can't update itself: root owns its files. Update
`RUNNER_VERSION` and `RUNNER_SHA256` in `scripts/runner_session.py` and
this file in a pull request (the hash from the release notes' `BEGIN SHA
osx-arm64` line), then repeat Setting it up, step 4, with the new
version (which installs the new scripts too), and delete the old
archive:
`sudo rm /opt/sashwire-runner/actions-runner-osx-arm64-OLD.tar.gz` `# (admin)`.

## What a job can reach

A job runs as `sashwire-runner`, in a session of its own. It can't open
any person's home, the owner's keychains and SSH keys included, nor
reach a login session's pasteboard or apps; Runner user checks the homes
and the session before each job. It can read what every local user can
(the system, `/Applications`, `/opt/homebrew`) and write where every
local user can (`/tmp`, `/Users/Shared`). Don't let outside pull
requests run here: Running it for a release says how.

Each job's runner is new, from a checked archive, and root's: a job
can't change the runner that serves the next one. Its credentials, in
its runner folder, which only root and the runner's user can reach,
take that one job: a job that copies them can't take another, such as
`release` with its secrets. Before the next job starts, the user's
launchd domain is booted out, and the next job doesn't start while it
lists a service that isn't Apple's; every process of the user is
stopped, and if one comes back within 11 seconds, or the user has a
crontab or an at job, the next job doesn't start. cron and at are
closed to the user (step 1). A volume the user mounted stops the next
job too. Then, as the user, its home is emptied, but for the release
work folders, and so are its temporary and cache folders, through no
link and onto no other volume: a `~/.gitconfig`, keychain preferences, SwiftPM's and Xcode's
caches or a LaunchAgent that `build` leaves never meet `release`. That
runs root's Python, `/Library/Developer/CommandLineTools/usr/bin/python3`, resolved, never `/usr/bin/python3`, which
picks the Python to run from the user's own cache; then the domain,
processes and scheduled work are checked again. `release.py`'s git also
reads no global config and runs no hook or fsmonitor.

What still carries over: the release work folders; the per-user folder
next to the temporary and cache ones (`getconf DARWIN_USER_DIR`); what
the user can write outside its home, such as `/tmp` and
`/Users/Shared`; and a service a job loaded from a file only root can
change, such as one of Apple's, which the bootout should remove and the
check shows it does. Another job, such as another tag's `build`,
may also run between `build` and `release`. A second user for `release`
alone would close this; see SECURITY-MODEL.md, Known limit 16.

CI's jobs don't run here: they run on GitHub's runners. The old runner,
until you remove it (Removing the old runner), runs as you any job that
asks for its labels: such a job can do anything you can, including use
your `gh` login or change what you run next.

The `release` job, here, also:

- runs no SwiftPM and builds nothing, so it reads nothing from
  `.build` or SwiftPM's caches: it downloads Sparkle's archive from
  Sparkle's GitHub release with `/usr/bin/curl` and keeps only
  `sign_update`, checked by SHA-256 and code signature, in its temporary
  folder (`scripts/sparkle_tools.py`);
- runs every tool, `python3` and `git` included, without xcrun's lookup
  cache (`xcrun_nocache=1`, as `build` does; each lookup runs
  `xcodebuild -find` instead), and the Swift script that checks the
  signatures with a new module cache: `build`'s package plugins,
  sandboxed as they are, can write the per-user temporary and cache
  folders where xcrun and Swift keep theirs;
- has `release.py` make its work folder in
  `/Users/sashwire-runner/.sashwire-release-work`, in the runner user's
  home, which the plugins can't write. Unlike the runner's temporary
  folder, it stays after the job, for finishing a failed release by
  hand (Release work folders, above);
- puts a temporary keychain first in the runner user's keychain search
  list until **Clean up** deletes it;
- stops any Xcode build service the runner's user runs; the owner's own
  Xcode runs as the owner, whom the job can't signal;
- keeps the keys in its runner folder's temporary folder (the runner
  user's alone) until **Clean up**, which runs after failures and cancels
  too. The runner folder is deleted when the job ends. If the Mac stops
  mid-release, check the runner user's search list for a leftover
  `release.keychain-db`: `sudo -u sashwire-runner security list-keychains
  -d user` `# (admin)`.

## If signing fails

`check_runner_user` and the release's **Keychain** and **Release** steps
meet the same kind of keychain in the same kind of session. Run the
check again, as in Setting it up, step 5, to reproduce a failure
without a release:

- `unable to build chain to self-signed root` with
  `errSecInternalComponent`: the G2 intermediate is missing (step 3).
- `expected one Developer ID Application identity … found 0` from the
  release: `find-identity -v` lists only valid identities, and one whose
  chain can't be built isn't: the G2 intermediate is missing (step 3),
  or the `.p12` holds no key.
- `errSecInternalComponent` alone: codesign couldn't use the key. The
  keychain is locked, or the key's partition list isn't set; the check
  and the **Keychain** step set both.
- `User interaction is not allowed`: the keychain wanted a prompt no one
  can answer, because it is locked or the key's access list doesn't let
  codesign in.
- `no identity found`: the temporary keychain isn't in the search list,
  as when the runner user's preferences can't be written.

## Moving back to GitHub's runners

1. In a pull request, move `build` and `release` to `runs-on: xcode-27`,
   as CI's `test` job already is: `sudo xcode-select --switch
   /Applications/Xcode_27.2.app` as each toolchain step's first line in
   place of `DEVELOPER_DIR`, and without the **Runner user** steps;
   `scripts/test_release_workflow.py` pins both. `release`'s toolchain
   step reads `$DEVELOPER_DIR/../version.plist`, so fails without
   `DEVELOPER_DIR`: read `"$(xcode-select -p)/../version.plist"`. And
   `test_only_the_release_jobs_run_on_the_owners_mac` expects both jobs
   on a release runner: change it with them. `github-release` already
   runs on GitHub's `ubuntu-24.04`.
2. Remove what is here:

   ```sh
   sudo rm -rf /opt/sashwire-runner /opt/sashwire-runner-scripts &&
   sudo sysadminctl -deleteUser sashwire-runner   # (admin)
   ```
