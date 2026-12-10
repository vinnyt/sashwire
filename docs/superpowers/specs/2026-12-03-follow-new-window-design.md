# Follow the app's new window when the shown window closes

Date: 2026-12-03. Ticket: CAS-64. Amends the picker spec
(`2026-12-02-picker-and-launch-design.md`, "The window closes" and
"A closed window").

## Why

Owner testing found it. TextEdit started with its Open panel as its only
window, so Casement showed the panel. Clicking New Document closed the
panel and opened a document window, and Casement went back to the
picker. Any app that opens a start-up window before the real one does
the same: TextEdit's Open panel, Xcode's welcome window, sign-in
windows.

## Behaviour (the owner's call)

When the shown window closes and the same app opens a new window within
about 2 s, Casement shows the new window instead of the picker. The
title row briefly says what happened, for example "Open closed, showing
Untitled". Otherwise the picker comes back with "⟨title⟩ closed", as it
does now.

## Approaches

- **Follow it** (chosen by the owner): automatic. It covers start-up
  windows without an extra key.
- **Picker, new window selected:** one Enter shows it. Less automatic,
  and it never surprises.
- **Leave as is.**

## Details (controller's calls)

- **Trigger:** after the shown window's first frame, the app's
  `.noSuchWindow` for it, whatever opened the show: the picker,
  `casement show`, a launch or an earlier follow. Before the first frame
  nothing changes, and other error codes don't change either.
- **New window:** a window of the same process (pid) whose id was not
  among that app's windows in the list the show started from
  (`ResolvedWindow.app.windows`). The rule is "since the show started",
  not "since the close", for two reasons. The hint's list may already
  have seen a window the app opened just before the close reached the
  CLI. And a window opened during the show is one the title row's
  "+1 window" already pointed at. When there are several new windows,
  the first in list order (frontmost) wins.
- **The wait:** once the close arrives, the session asks for the list
  at once, then every 250 ms, for up to 2 s from the close. Each request
  goes through the usual one-at-a-time path. The first list with a new
  window shows it. When 2 s have passed, the picker opens with the
  closed notice, as today. A list without the app's pid counts as "no
  new window yet", not as "the app quit": Casement.app lists only apps
  with a listable window, so the gap between a start-up window closing
  and the real one appearing looks the same as a quit. An app that
  quits therefore brings the picker back after 2 s; Esc or `Ctrl-]` `w`
  opens it at once.
- **During the wait:**
  - The pane keeps the last frame, and the title row reads the closed
    notice ("⟨pane title⟩ closed").
  - Esc and `Ctrl-]` `w` open the picker at once, with the closed notice
    and no window to go back to.
  - Ctrl-C and `Ctrl-]` `q` quit.
  - Every other key, every click and every mouse move is dropped:
    nothing may reach the new window before it is shown.
  - A resize redraws as usual.
- **Showing the new window:** as Enter in the picker shows a window,
  with origin `.picker`. A refusal before its first frame therefore opens
  the picker with the app's message rather than ending a `casement show`
  run.
- **Title row:**
  - From the new window's first frame, it reads "⟨old⟩ closed, showing
    ⟨new⟩". Each part is the window's title or, when that is blank, the
    app's name, and the whole row is fitted (`TerminalText.fitted`).
  - At the first hint tick at least 3 s after that frame, the usual
    title row with the hint takes over.
  - The app's input refusal notice no longer exists: a refusal for
    setup leaves the window for the picker instead
    (`2026-12-03-require-setup-design.md`).
- **The hint for the followed window** counts from the list it was found
  in.

## Not changing

Casement.app, the protocol, and the errors other than a closed window.

## Owner check

1. Launch… → TextEdit (Open panel showing) → New Document. The Untitled
   window shows, and its title row reads "Open closed, showing
   Untitled".
2. Show one of two TextEdit documents and close it. The picker comes
   back with "⟨title⟩ closed", because the other document is not new.
