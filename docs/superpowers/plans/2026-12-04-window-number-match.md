# Window Number Match Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Typing and clicks reach windows whose title differs between the window server and Accessibility (CAS-66), by matching the shown window by its window number.

**Architecture:** `WindowMatching` (CasementAppCore) compares window numbers when both sides have one, else keeps today's frame-and-title rule. `AXWindowFocus` (CasementMac) reads each Accessibility window's number through one private-call wrapper.

**Tech Stack:** Swift 6, ApplicationServices (Accessibility), Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-04-window-number-match-design.md`.

## Global Constraints

- Swift 6 language mode, strict concurrency, `.treatAllWarnings(as: .error)`, macOS 15 minimum, no third-party dependencies.
- Swift Testing only; fakes in `Tests/CasementTestSupport`.
- swift-format strict (100 columns). SwiftLint strict: files ≤ 400 lines, types ≤ 250 lines, function bodies ≤ 50 lines, cyclomatic complexity ≤ 10, identifiers ≥ 3 characters except `id, x, y, i, ok`. No force unwrap, `try!` or IUO. Every public declaration has a `///` comment.
- Coverage ≥ 95% lines for each gated module.
- Focused run: `env -i HOME="$HOME" PATH="$PATH" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 swift test --filter <Suite>`. Full run: `scripts/test.sh`. Never print the environment; never `--no-verify`; never disable commit signing.
- Agents never install, launch or quit Casement.app.
- Visibility: new declarations `internal` unless another module uses them; no `private` member widened without asking.
- **The private call** `_AXUIElementGetWindow(AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError` is declared exactly once, with `@_silgen_name("_AXUIElementGetWindow")`, in a `private` wrapper inside `Sources/CasementMac/AXWindowFocus.swift`, with a comment saying it is undocumented and why it's used (CAS-66). Nothing else declares or calls it.
- A failed call, or any error, means "number unknown" (`nil`), never a guess.

## Review Focus

1. A window whose Accessibility title is "Activity Monitor – All Processes" while the window server says "Activity Monitor", same frame and same number: focused, and raised (test 1, test 4).
2. Two windows with the same frame and title but different numbers (native tabs): only the one with the shown number counts (test 2, test 5).
3. A focused window whose number can't be read: today's frame-and-title rule decides (test 3).
4. A focused window whose number is readable but different, with a matching frame and title: not focused (test 2).
5. An app whose windows have no readable numbers at all: the raise falls back to today's rule (test 6).

---

### Task 1: Match by window number

**Files:**
- Modify: `Sources/CasementAppCore/WindowMatching.swift`: `WindowSummary.windowID`; `state` and `raiseTarget` take the shown window's number.
- Modify: `Sources/CasementMac/AXWindowFocus.swift`: read each window's number; pass `target.windowID`.
- Test: `Tests/CasementAppCoreTests/WindowMatchingTests.swift`; update other callers of `WindowSummary(frame:title:)` only if the new parameter has no default.

**Interfaces:**
- `WindowSummary.init(frame: Rect, title: String?, windowID: UInt32? = nil)` and `public let windowID: UInt32?`.
- `WindowMatching.state(frontmost:targetPID:targetWindowID:targetFrame:targetTitle:focused:) -> FocusState`.
- `WindowMatching.raiseTarget(windowID:frame:title:windows:) -> Int?`.

- [ ] **Step 1: Write the failing tests:**
  1. "a focused window with the shown number is focused even when its title differs": target number 42, frame F, server title "Activity Monitor". Focused summary: frame F, title "Activity Monitor – All Processes", number 42. Result `.focused`.
  2. "a focused window with a different number is not focused, even with the same frame and title": number 43 → `.notFocused`.
  3. "a focused window whose number is unknown falls back to frame and title": number nil, frame F, title equal → `.focused`; title different → `.notFocused`.
  4. "the raise picks the window with the shown number": windows `[A(F, "x", 7), B(F, "Activity Monitor – All Processes", 42)]`, target 42 with server title "Activity Monitor" → index 1.
  5. "the raise never picks a same-frame window with another number": windows `[A(F, "Doc", 7)]`, target 42, title "Doc" → `nil`.
  6. "the raise falls back to frame and title when no window has a number": the existing `raiseTarget` cases still pass with every number nil.
- [ ] **Step 2: Run them and see them fail.**
- [ ] **Step 3: Implement.**
  - `state`: when the focused summary has a number, focused exactly when the app is frontmost and the number equals `targetWindowID`. Otherwise use today's rule.
  - `raiseTarget`: the first window whose number equals `windowID`. Otherwise, apply today's frame-and-title rule only to windows whose number is unknown. A window with a different known number is never picked.
  - `AXWindowFocus`: `summary(of:)` fills `windowID` from the wrapper, and `nil` on any error.
- [ ] **Step 4: Run `scripts/test.sh`,** then `python3 -I scripts/build_app.py`. Don't install or open the app.
- [ ] **Step 5: Commit:** `fix: match the shown window by its number`.
