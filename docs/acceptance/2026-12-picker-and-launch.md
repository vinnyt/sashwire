# Acceptance: window picker and launch (slice 3 part 1)

Build: 22e2fce (feat/picker-launch), release, installed at
~/Applications/Casement.app on 2026-12-03.
Client: Ghostty 1.4.0 over `ssh -t localhost`; check 6 over plain
`ssh localhost`; check 10's legacy-terminal step in Terminal.app.
Mac: macOS 26.6.2, OpenSSH 10.3p1.

Owner's report, in full: "from what I could tell they all worked". No
per-check notes were given, so the Notes column records only what the
check needed.

| # | Check | Result | Notes |
|---|---|---|---|
| 1 | `casement` opens the picker; typing filters; ↑↓, Page Up/Down, Home/End, the wheel and a click move and choose. | pass | |
| 2 | Enter shows the window with no flicker; `Ctrl-]` `w` returns; Esc goes back to it. | pass | |
| 3 | Close the shown window on the Mac: the picker returns with "⟨title⟩ closed". | pass | |
| 4 | Launch… → Notes (not running) starts and shows; a running app with no window gets a new one; Esc while starting goes back. | pass | |
| 5 | Two copies of one app (if present) show file name and folder. | pass | Needs two copies installed; the report doesn't say whether this Mac has them. |
| 6 | `casement launch Notes` from a script prints "Started Notes (…)"; `casement launch xyz` fails; an ambiguous name lists candidates. | pass | Run without a terminal (`ssh localhost …/casement launch …`); `Cal` as the ambiguous name. |
| 7 | `Ctrl-]` `?` in the picker and over a window; the next key closes it and isn't typed. | pass | |
| 8 | Cmd-N in the shown app: the title row shows "+1 window, prefix w". | pass | |
| 9 | Revoke Screen Recording: the picker shows the refusal, the setup window comes forward once (not every 2 s); grant it: the list returns. | pass | |
| 10 | Ctrl-C, Esc and `Ctrl-]` `q` from the picker leave the shell clean; Caps Lock on, `Ctrl-]` `W` still opens the picker in a legacy terminal. | pass | |
| 11 | Launch with setup unfinished (Accessibility put off with "Not now"): the message says to finish setup at the Mac; at 80 columns the instruction is readable. | pass | |
| 12 | Esc while an app is starting, then Enter on a window: it appears once the start answers (up to 20 s). | pass | No comment on how the wait felt. |
| 13 | Type while "Starting ⟨name⟩…" shows: the banner keeps saying it is starting. | pass | |
| 14 | Over a window: `Ctrl-]` `?`, then `Ctrl-]` `w` — the help closes and the picker opens (nothing typed into the app). `Ctrl-]` `?`, then `Ctrl-]` alone closes the help and arms the prefix, so a following `q` quits. | pass | No objection to the armed prefix. |
| 15 | Move a shown window to another display: the picker comes back with "The window moved to another display."; Esc returns to the window. | pass | Needs a second display; the report doesn't say whether one was attached. |

## Known limits

- Two copies with the same file name (for example Xcode.app in
  /Applications and ~/Applications) can't be told apart by
  `casement launch`; the picker can launch either (CAS-62).
- `casement launch` and `casement list` have no client-side time limit;
  they rely on Casement.app's own (20 s worst case for a launch)
  (CAS-61).
- macOS's own first-launch prompts (Gatekeeper, Rosetta) appear at the
  Mac; a remote launch waiting on one answers "couldn't start" after
  10 s.
- The `casement` tool isn't put on the PATH yet; the checks ran it from
  `Casement.app/Contents/Helpers`.
