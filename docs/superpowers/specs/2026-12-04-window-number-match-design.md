# Match the shown window by its number

Date: 2026-12-04. Ticket: CAS-66. Short design (a small change).

## Why

Before posting a key press or click, Casement checks that the shown window is the one in front. To do that, it matches the window server's window to an Accessibility window by frame and title. Windows with a subtitle break that match. Activity Monitor's window server title is "Activity Monitor", while Accessibility reports "Activity Monitor – All Processes". The check never passes, so every press is dropped without a word. Terminal's title, which changes while a command runs, has the same risk.

## Approaches

1. **Window number (owner's pick, 2026-12-04).** Ask Accessibility for each window's window server number (`_AXUIElementGetWindow`, a call Apple doesn't document but window managers have used for years) and compare it with the shown window's number. This is exact, ignores titles, and also tells native tabs apart. The risk is that Apple could change or remove the call.
2. **Allow a subtitle.** Accept an Accessibility title that is the window server title plus " – " and a subtitle. It uses public calls only, but fixes subtitles alone.

## Design

- **The window number decides when it can be read.** It applies to both the focus check and the raise.
  - **Focus check.** The app is frontmost, and its focused window has the shown window's number.
  - **Raise.** Raise the app's window with that number.
  - **When the number can't be read** (the call fails, or a future macOS drops it): use today's frame-and-title rule for that window. Nothing gets worse than today.
- **Pure rules in `CasementAppCore`.** `WindowMatching` stays a set of pure rules there, with tests. `WindowSummary` gains the window's number, or nil when it couldn't be read.
- **The private call stays in one place.** It is declared once, in `CasementMac`, next to `AXWindowFocus`. Nothing else calls it.

## Not changing

The protocol, the 300 ms focus budget, and the raise steps (frontmost, raise, main).

## Owner check

Show Activity Monitor and type into its search field. Click a row. Both work.
