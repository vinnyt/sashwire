# Follow the App's New Window Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** When the shown window closes and the same app has a window it
didn't have when the show started, within 2 s, the session shows that
window instead of the picker.

**Architecture:** CLI only, in the session (`ShowFlow`). On the
post-first-frame `.noSuchWindow`, the session enters a short follow
wait. It asks for the list through the existing one-request-at-a-time
path, then shows a new window of the same pid, or opens the picker as
today. Casement.app and the protocol don't change.

**Tech Stack:** Swift 6, Swift Testing, the CLI's existing fakes in
`Tests/CasementTestSupport`.

**Spec:** `docs/superpowers/specs/2026-12-03-follow-new-window-design.md`.
It amends `docs/superpowers/specs/2026-12-02-picker-and-launch-design.md`.

## Global Constraints

- Swift 6 language mode, strict concurrency, `.treatAllWarnings(as: .error)`, macOS 15 minimum, no third-party dependencies.
- Swift Testing only (`@Suite`, `@Test("plain-English behaviour")`, `#expect`, `#require`); never XCTest. Fakes live in `Tests/CasementTestSupport`, never in `Sources/`.
- swift-format strict (100 columns). SwiftLint strict: files ≤ 400 lines, types ≤ 250 lines, function bodies ≤ 50 lines, cyclomatic complexity ≤ 10, identifiers ≥ 3 characters except `id, x, y, i, ok`. No force unwrap, `try!` or IUO. Every public declaration has a `///` comment.
- Coverage ≥ 95% lines for each gated module (CasementCore, CasementCLI, CasementPOSIX, CasementCodeSign, CasementAppCore).
- Focused run: `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift test --filter <Suite>`. Full run: `scripts/test.sh`. Never run SwiftPM with the full shell environment; never print the environment; never `--no-verify`; never disable commit signing.
- Every string from another app reaches the terminal only through `TerminalText.fitted(_:toCells:)`.
- Logs: `SessionEvent`s only. Never an app name, title, bundle identifier, path or key.
- Agents never install, launch or quit Casement.app.
- Visibility: new declarations are `internal` unless another module uses them. No existing `private` member is widened; a task that needs one stops and asks.
- Named constants for every interval, limit and fixed text; enums instead of boolean parameters; early returns; braces always. Conventional Commits ≤ 50 characters, signed.
- Tests never spawn load generators or busy loops. Timing goes through the injected sleeper or ticker fakes, never the wall clock.
- **One request at a time:** replies carry no request id. Every list request goes through `ShowFlow.send(_:_:)` and `PickerRequests`, as the picker's and the hint's do. While a launch waits, the follow's requests are held like any other; the 2 s limit still runs.
- **The terminal is restored on every exit path**, including a quit during the follow wait.

## Review Focus

1. A key or click during the wait must never reach the app. The new window may be raised under the pane before it is shown.
2. A list answer that arrives after the wait ended (follow found, picker opened, or quit) must answer the oldest waiting request, as every reply does, and must not show a window twice or reopen the picker.
3. App titles with control characters or bidi overrides in the "closed, showing" row.
4. An app with no listable window between closing one window and opening the next: it is missing from the list, and the session must keep waiting rather than open the picker.
5. A follow whose new window is refused before its first frame, in a session `casement show` started: it must open the picker, not end the run.

---

### Task 1: Follow a new window after the shown one closes

**Files:**
- Modify: `Sources/CasementCLI/ShowFlow+Switch.swift`: the `.noSuchWindow` branch of `handleServerError(_:_:)`, and the list-reply handling while a window is shown.
- Modify: `Sources/CasementCLI/ShownWindow.swift`: the follow notice and its expiry, as the title row needs them.
- Modify: `Sources/CasementCLI/WindowPicker.swift` or a new `Sources/CasementCLI/WindowFollow.swift`, whichever keeps files and types inside the lint limits. Constants and the notice text go here.
- Modify: the session state (`ShowState`, `PickerRequests`) only as far as the wait needs.
- Modify: `README.md` and the picker spec's two "closed" lines, to describe the new rule.
- Test: the existing session suites that cover a window closing (find them with `grep -rn closedNotice Tests`), plus new tests beside them.

**Interfaces:**
- Consumes: `ResolvedWindow` (`app.windows` is the start list), `ShownWindow`, `WindowPicker.closedNotice(_:)`, `ShowFlow.send(_:_:)`, `takeAnswer`, `backToPicker`, the hint ticker (`ShownWindow.hintInterval`), and the picker's way of showing a chosen window.
- Produces (internal):
  - `WindowFollow.limit: Duration = .seconds(2)`
  - `WindowFollow.interval: Duration = .milliseconds(250)`
  - `WindowFollow.noticeTime: Duration = .seconds(3)`
  - `WindowFollow.notice(closed: String, showing: String) -> String`, giving `"⟨closed⟩ closed, showing ⟨showing⟩"`
  - The names may change if a better home exists; the values may not.

**Behaviour.** The spec's "Details" section is binding. In short:
- Trigger: `.noSuchWindow` after the shown window's first frame, whatever its origin. Before the first frame nothing changes, and other codes don't change either.
- New window: same pid, id not in the start list (`shown.window.app.windows`). When there are several, the first in list order wins.
- Wait: ask for the list at once and every 250 ms, for up to 2 s after the close. A list without the pid counts as no new window yet. When the time is up, the picker opens with `WindowPicker.closedNotice(pane title)`, as today.
- During the wait:
  - The last frame stays, and the title row is the closed notice.
  - Esc and `Ctrl-]` `w` open the picker at once, with the closed notice and no return window.
  - Ctrl-C and `Ctrl-]` `q` quit, with the terminal restored.
  - All other input is dropped and never forwarded.
  - A resize redraws.
- Follow: show the window as Enter in the picker does, with origin `.picker`. Its hint counts from the list it was found in.
- Title row:
  - From the followed window's first frame it is `WindowFollow.notice(closed:showing:)`. Each part is the window title, or the app name when the title is blank (`TerminalText.isBlank`). The row is fitted.
  - At the first hint tick at least `noticeTime` after that frame, the usual title row returns.
  - An app input-refusal notice still wins.

- [ ] **Step 1: Write the failing tests.** Use the session suites' existing fakes and style. Each test is named for the behaviour it checks:
  1. "a closed window is followed to the app's new window": the start list has P:[W1]; W1 is shown and has a frame; `.noSuchWindow` arrives; the next list has P:[W2]. Expect a `show` for W2, no picker drawn, and, after W2's first frame, a title row containing `WindowFollow.notice(closed: W1 title, showing: W2 title)`.
  2. "the follow asks again until the new window appears": the first list has no P (the app has no listable window for a moment) and the second, one interval later, has P:[W2]. Expect a follow to W2.
  3. "with no new window in time the picker opens with the closed notice": every list lacks P or has only P's start windows. After `limit`, expect the picker with `WindowPicker.closedNotice(W1 pane title)`, and no more than 9 list requests sent.
  4. "an app missing from the list is waited out": no list has P. Expect no picker before `limit`, then the picker with the closed notice.
  5. "windows the app had at the start are not followed": the start list has P:[W1, W3] and the list after the close has P:[W3]. Expect the picker.
  6. "a window opened during the show is followed": the start list has P:[W1]; a hint list showed P:[W1, W4]; after the close the list has P:[W4]. Expect a follow to W4.
  7. "Esc during the follow opens the picker", "Ctrl-C during the follow quits and restores the terminal", and "keys and clicks during the follow are dropped" (the fake app receives no input message).
  8. "the follow notice gives way to the title after noticeTime": after a hint tick ≥ 3 s past the first frame, the row is `WindowTitle.row` again.
  9. "blank titles in the follow notice use the app name".
  10. "hostile titles in the follow notice are fitted": control characters, bidi overrides, and a 4 KiB title at 10 and 80 columns. Nothing unsanitised reaches the terminal, and the row fits.
  11. "a followed window refused before its first frame opens the picker, even in a show session": origin `.command`.
  12. "a late list answer after the follow ended answers its request and changes nothing".
- [ ] **Step 2: Run them to see them fail.** Run the focused suites (command above). Expect failures, not build errors, for the right reason. Use stub constants if the tests need names to compile.
- [ ] **Step 3: Implement.** Use the smallest change that passes. Reuse the session's existing request, ticker and show paths; no new timers outside the injected ones.
- [ ] **Step 4: Run the full suite with `scripts/test.sh`.** It must pass with no warnings and coverage ≥ 95% in each gated module.
- [ ] **Step 5: Update the docs.** In `README.md`, change the line that says a closed window brings the picker back, if there is one. In the picker spec, edit the two "closed" passages (≈ lines 105, 215–217 and 434) to point to the new design.
- [ ] **Step 6: Commit.** Message: `fix: follow the app's new window on close`.
