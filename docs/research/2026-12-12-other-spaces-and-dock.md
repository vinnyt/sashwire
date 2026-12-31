# Sashwire: showing windows on other Spaces or in the Dock

Research date: 2026-12-12. Scope: issue 40 ("Capture: windows on other Spaces or in the Dock").
No code was changed. Paths are relative to the repository root, and code is named by its
symbol. Every web source was read on 2026-12-12 and is listed under [Sources](#sources).

## Recommendation (short)

Build it in two parts. Use documented API only, and never move a window between Spaces.

1. **The Dock and hidden apps.** This part is reliable.
   - List minimised windows and windows of hidden apps, each with a tag.
   - To show one, either un-minimise it through Accessibility (set `kAXMinimizedAttribute` to
     false) or unhide its app (`NSRunningApplication.unhide()`).
   - Wait until ScreenCaptureKit reports the window on screen, then share it as today.
   - When the window's last share ends, put its frame back (issue 10's record), then send it back
     to the Dock or hide the app again.
2. **Other Spaces, full screen included.** This part only partly works.
   - List these windows with a tag.
   - To show one, make its app frontmost, as the raise already does, and let macOS switch Space.
   - macOS switches only when the Mac's "When switching to an application, switch to a Space with
     open windows for the application" setting is on. macOS also picks which Space.
   - If the window isn't on screen within 2 s, refuse with a message that names the setting.
   - Don't switch the Mac back when the share ends.

Before either part changes what the Mac's screen shows, ask in the pane, and say so in the
Mac's menu.

Leave these out:
- capturing a window where it is with a single-window filter: view only, no menus or sheets,
  and its content may stall;
- pressing items in the app's Window menu;
- the Dock's own interface;
- every CGS/SkyLight Space call, which is private API.

There is no documented way to move another app's window to the current Space. Apple's own
support engineer said so in June 2026 (§3.3).

---

## 1. Today's flow

### Listing

- `ScreenCaptureCatalog.windows()` (`Sources/SashwireMac/ScreenCaptureCatalog.swift`) reads
  `ShareableContent.onScreen()`, which is
  `SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)`.
  - Each `SCWindow` that has an owning app becomes a `CatalogWindow`: ID, layer, pid, bundle
    ID, app name, title, frame and `isOnScreen`.
  - Windows that no app owns are dropped.
- `CatalogFilter.apps(from:excludingBundleID:)` (`Sources/SashwireAppCore/CatalogFilter.swift`)
  lists a window only if `listedEntry(for:excluding:)` passes it. That needs:
  - layer 0, and `window.isOnScreen`;
  - an app that isn't Sashwire;
  - a finite origin, and each side at least `minimumSide` (40 pt).

  At most `WireLimits.maxListWindows` windows are listed, the first in catalog order, grouped by
  app and sorted by app name. Because the catalog already asks for on-screen windows only, the
  `isOnScreen` test is a second, redundant drop today.
- `AppSession` (on a list request) and `LaunchRunner` call it.
  - The reply is `.listReply`, made of `AppEntry` and `WindowEntry`
    (`Sources/SashwireCore/Wire/ControlPayloads.swift`).
  - A `WindowEntry` holds an ID, a title, a width and a height, and is encoded as JSON.
  - The CLI turns the entries into `WindowRow`s (`Sources/SashwireCLI/WindowRow.swift`).

### Picking and capturing

`ShareController.show(_:)` (`Sources/SashwireAppCore/ShareController.swift`) runs in this order:

1. `plan(_:)`:
   - The pane must have pixels.
   - Remote viewing must be allowed.
   - `gate.require()`: setup must be finished.
   - `listedWindow(_:)` reads the catalog again and asks
     `CatalogFilter.window(_:in:excludingBundleID:)`.
   - `placement(of:in:)` asks `SCWindowReader.snapshot(windowID:)`. It also reads on-screen
     content only, so a window that isn't on screen gives nil and a `noSuchWindow` refusal.
2. `stopSharing(.any)`, then `startSharing(_:)`:
   - `ScreenCaptureService.start` builds
     `SCContentFilter(display:including:[app], exceptingWindows:)`, again from on-screen content.
     This is a display filter for the window's app, not a single-window filter.
   - The share is registered, which puts it in the status menu.
   - It builds an `InputInjector` and a `WindowFitter`, and starts two workers: one sends
     frames and one runs `CaptureTracker`.
3. `WindowFitter.fit(to:)` resizes the window to the pane through Accessibility.
   - `FittedWindows` keeps the frame from before the first fit.
   - The window's last share puts that frame back in `WindowFitter.restore()` (issue 10).

### Raising

Nothing raises the window when a share starts. `InputInjector` raises it before a press when the
focus check fails, through `AXWindowFocus.raiseWindow(_:)`. That function, in order:

- sets the app's `kAXFrontmostAttribute`;
- performs `kAXRaiseAction`;
- sets `kAXMainAttribute`.

It acts on the element that `AXElements.sharedWindow(_:)` finds. That element comes from the
app's `kAXWindowsAttribute`, matched by window number through the undocumented
`_AXUIElementGetWindow` (looked up at run time, CAS-66). When that call is missing, it is matched
by frame and title (`WindowMatching.raiseTarget`).

### While a window is shown

`CaptureTracker.run` reads `SCWindowReader.snapshot` once a second. When the snapshot is nil,
`CaptureTracking.action` returns `.closed`, and the share ends with "The window was closed."

So today, if the person at the Mac minimises the shared window or switches Space, the CLI is
told the window closed. `WindowFollow` then looks for a new window of the same app. The list it
compares against was read while the share started, and held on-screen windows only. A window of
that app on the Space just switched to was not in it, so it counts as new and is shown. Issue 40's
full listing fixes this misreading too (§6).

### Where windows that aren't on screen are dropped

| Place | Change for issue 40 |
|---|---|
| `ShareableContent.onScreen()` in the catalog | Catalog reads all windows |
| `CatalogFilter.listedEntry`, the `isOnScreen` test | Lists them, with a tag |
| `SCWindowReader.snapshot`, `ScreenCaptureService.filter` (on-screen content) | Keep as they are: they run after the window is brought here |

## 2. What ScreenCaptureKit documents for windows that aren't on screen

### 2.1 What `onScreenWindowsOnly: false` returns

- **SDK header** `SCShareableContent.h` (MacOSX 27.2 SDK): `onScreenWindowsOnly` "filter only
  windows that are on screen". That is the whole description.
- **Apple's page** for `getExcludingDesktopWindows(_:onScreenWindowsOnly:completionHandler:)`
  (macOS 12.3+) says only that it retrieves "the onscreen content matching your filtering
  criteria". Neither source says what `false` adds.
- **WWDC22 "Take ScreenCaptureKit to the next level"** (session 10155, macOS 12.3/13 era) calls
  `excludingDesktopWindows(false, onScreenWindowsOnly: false)` to find a window by ID before a
  single-window capture. The talk doesn't describe what the call returns.
- **WWDC22 "Meet ScreenCaptureKit"** (session 10156) says two things:
  - with `true`, "Only windows that are on screen are returned";
  - SCWindow has "read-only properties … such as window id, frame, title, and if the window is on
    screen or minimized".

  The SDK has no minimised property, though: only `isOnScreen` and `isActive`.
- **CoreGraphics**, which reads the same window server:
  - `optionAll`: "List all windows, including both onscreen and offscreen windows".
  - `optionOnScreenOnly`: "List all windows that are currently onscreen".
  - `kCGWindowWorkspace`, which was a window's Space, is marked "No longer supported" from
    10.8 (`CGWindow.h`).
- **Apple DTS** (forum, July 2025):
  - `optionAll` returns all windows in the user session, other processes' included.
  - "you can likely get a reasonable approximation using a combination of kCGWindowIsOnscreen
    and kCGWindowBounds".
  - There is no API to reach another process's `NSWindow`.
- **OBS's macOS Screen Capture source**, which is built on ScreenCaptureKit (macOS 12.3+; help
  page updated 2023-01-22): by default it doesn't list "windows or applications that are hidden
  or in full screen", or windows with empty titles. Options turn each back on.

So with `false`, expect these to come back with `isOnScreen == false`:

- windows on other Spaces;
- minimised windows;
- windows of hidden apps;
- full-screen windows on their own Space.

These probably come back too, though no source says so either way:

- windows an app closed but kept (ordered out);
- off-screen helper windows.

No documented field tells those from a window on another Space (check 9).

### 2.2 Which fields tell the cases apart

| Case | `isOnScreen` | `windowLayer` | `frame` | Documented way to tell it |
|---|---|---|---|---|
| On the current Space | true | 0 | where it is | `isOnScreen` |
| Minimised to the Dock | false | 0 (expected) | unknown: its last frame or the Dock tile (check 9) | `kAXMinimizedAttribute` on the window's Accessibility element, if Accessibility lists it (§3.1) |
| Window of a hidden app | false | 0 | its frame | `NSRunningApplication.isHidden` (10.6+) |
| On another Space | false | 0 | its frame on its display | None. It is only "off screen and none of the other cases" |
| Full screen on its own Space | false | 0 | the display's frame (expected) | None from outside (§3.4) |
| Closed but kept (ordered out) | false | 0 | last frame | None |

What Apple documents about each field:

- `isOnScreen` (12.3+): "This value represents the macOS window server's onscreen status of the
  window."
- `windowLayer`: "The layer of the window relative to other windows."
- `frame`: "A rectangle the represents the frame of the window within a display."
- None of the three says anything about windows that aren't on screen.

`isActive` (macOS 13.1+) is documented two different ways:

- Apple's page: "A Boolean value that indicates if the window is currently streaming … even if
  offscreen."
- The SDK 27.2 header comment: "with Stage Manager, SCWindow can be offScreen and active".

Neither meaning tells another Space from the Dock, so don't use it.

### 2.3 Can `SCStream` capture a window on another Space or in the Dock?

**Display filter (what Sashwire uses).** WWDC22 10155: "If a window is moved off-screen, it will
be removed from the stream output." Today's capture therefore can't show a window on another
Space at all.

**Single-window filter, `SCContentFilter(desktopIndependentWindow:)` (12.3+).** WWDC22 10155:

- "a single window filter always includes full window content even when the source window is
  off-screen or occluded. It's display and space independent."
- For a minimised window, "the stream output is paused, and it resumes when the source window is
  no longer minimized."
- "No child, pop-up, or other windows … will be included."

So a window on another Space delivers frames, and a minimised window delivers nothing (a pause),
not blank frames. The last point means Sashwire's sheets, panels and menus in the picture
(`docs/superpowers/specs/2026-12-08-panels-in-shared-window-design.md`,
`2026-12-09-whole-menus-in-share-design.md`) would not show.

**Field reports:**

- An Apple forum post (Nov 2022, no version, no answer): windows off screen "emit completed frames
  only if there is mouse movement in the display that has the window and the stream is configured
  to capture the mouse pointer".
- WebKit bug 331092 (macOS 26.6.2, reported 2026-11-11):
  - In a `desktopIndependentWindow` capture, Safari/WKWebView video "becomes blank/dark" while the
    window is on an inactive Space, and "recovers on return".
  - The cause is that WebKit treats a window on another Space as occluded and stops drawing.
  - Other apps may also throttle drawing when their window is off the Space, so frames can be
    stale.

**Input.** Sashwire posts a press only where the window server's hit test finds the shared window
(`ServerWindow.window(at:)`). A window on another Space is under no point, so every press would be
dropped. Capturing in place is view only.

**Frame status.** None of the documented statuses means "window on another Space":

- `.idle`: "the display didn't change";
- `.blank`: "the display is blank";
- `.suspended`: "you suspended updates".

**macOS versions.** Apple's pages and the SDK headers are current (SDK 27.2, symbols from 12.3).
The WWDC22 sessions describe macOS 12.3 and 13. No Apple source covers 15 or 26 by name. The
WebKit report is the only evidence from 26.

## 3. Bringing a window onto the current Space with documented API

How each option is classified, from best to worst:

- **Documented**: the call and its effect are documented.
- **Documented call, outcome left to the Mac's settings**: the call is documented, but what
  happens depends on the person's settings and choices macOS makes.
- **Documented call, undocumented outcome**: the call is documented; what it does in this case
  isn't.
- **Undocumented** or **Private**: excluded by the owner's rule.

### 3.1 The Dock: `kAXMinimizedAttribute`

**The call.** `AXAttributeConstants.h` (SDK 27.2): "Whether a window is currently minimized to the
dock. Value: A CFBooleanRef. True means minimized. Writable? Yes." Apple's page covers macOS 10.2
and later. Setting it to false un-minimises the window.

**It needs the window's Accessibility element.**

- Accessibility has long listed minimised windows in `kAXWindowsAttribute`, even for a hidden app.
  This comes from a 2003 Apple mailing-list thread (Mac OS X 10.2). The archive page didn't load on
  2026-12-12, so this is from the search engine's extract and needs check 3.
- Whether it lists a window that was minimised on another Space, seen from the current one, is
  unknown (check 3).
- A Keyboard Maestro forum thread (Nov 2024 to Jan 2025, no version) disagrees about whether
  setting `AXMinimized` works for windows on other Spaces.

**Where the window comes back.** macOS keeps a minimised window tied to its Space:

- Clicking it in the Dock from another Space "changes the current Mac Space to whatever Space that
  window was opened in before, and then opens the window" (alvinalexander.com, 2018, no version).
  Command-clicking it opens it on the current Space, but that is a gesture, not an API.
- A macOS 26 forum post contrasts the two: a closed window "should not be attached to desktop 1
  anymore, unlike minimize" (Apple Developer Forums, Aug 2025).
- Chromium's focus code (2013) notes: "if we decide to deminiaturize a window during a space
  switch, that can switch spaces and then switch back."

What a programmatic un-minimise does for a window minimised on another Space is undocumented.
It might switch Space, come back on its own Space without a switch, or come here. Check 5 finds
out.

**It doesn't finish at once.** Since macOS 13, minimising "involves a non-blocking round-trip RPC
with the Dock" (Chromium commit, May 2023). So wait until ScreenCaptureKit reports the window on
screen; don't trust the attribute alone.

**Classification:** documented call. The outcome is documented for a window minimised on the
current Space, and undocumented for one minimised on another Space.

### 3.2 A hidden app: `NSRunningApplication.unhide()`

- `unhide()` (10.6+) "Attempts to unhide or the application" (Apple's wording), returning true if
  the app "was successfully shown". `isHidden` "Indicates whether the application is currently
  hidden", and `hide()` puts it back.
- **Side effect:** every window of the app comes back, not only the one picked. Its windows on
  other Spaces stay where they are.
- **Accessibility:** a hidden Cocoa app lists only its minimised windows (the same 2003 thread).
  Match the window after unhiding.
- **Classification:** documented.

### 3.3 Another Space

**There is no API to move another app's window between Spaces, or to read which Space it is on.**

- Apple DTS (June 2026), answering a question about CGS Space calls on the macOS 27 beta: "As far
  as I know there are no APIs that let you achieve this goal." The calls are "implementation
  details, and those are subject to change without notice".
- AeroSpace's guide: "Apple doesn't provide public API to communicate with Spaces."
- AltTab's contributing guide: "there is no API to ask the OS … 'Can you focus the window on
  Space 2?'".

**Accessibility doesn't return the window either.**

- AltTab's maintainer (Feb 2025): "AX APIs don't return other-Spaces windows, which is the whole
  point of the brute-force workaround". That workaround is a private call.
- A 2009 Apple mailing-list thread reports the same from 10.5.7. Its archive page didn't load;
  this is from the search engine's extract.
- So `kAXRaiseAction` can't be sent to the window, and `AXElements.sharedWindow` already gives
  `.notFound` for it today.

**What is left is to make the app active and let macOS decide.**

- **How to activate.** Either set `kAXFrontmostAttribute`, which `AXWindowFocus.raise` and
  `activate` already do (the SDK header names it, with no discussion), or call
  `NSRunningApplication.activate(options:)`.
  - `activate(options:)` is available from 10.6, but activation "doesn't guarantee app activation"
    under cooperative activation, from macOS 14.
  - With `activateAllWindows`, "all of the application's windows are brought forward".
  - Sashwire is a menu-bar app that is rarely active, so the Accessibility route it already uses is
    the safer one. Check 6 confirms it.
- **The setting.** Apple's guides for macOS 15, 26 and 27 describe "When switching to an
  application, switch to a Space with open windows for the application" in the same words: "If you
  use Spaces, have your desktop scroll to a space with open windows for an app when you switch to
  that app." When it is off, macOS doesn't switch.
- **Moving the window instead.** `NSWindow.CollectionBehavior.moveToActiveSpace` (10.5+): "When the
  window becomes active, move it to the active space instead of switching spaces."
  - So switching is the default, and moving is a choice the window's own app makes. Sashwire can't
    set this on another app's window.
  - No setting makes macOS move a window when its app is activated. With the setting off, expect
    nothing visible: the app is active, and its window stays where it is (check 6).
- **Which Space.** Apple says only "a space with open windows for an app". The choice is macOS's;
  it is probably where the app's most recent window is.
  - If the app also has a window on the current Space, expect no switch (check 6).
  - So this reaches the picked window only when its Space is the one macOS picks.
- **After a switch.** Once macOS switches, the window is on screen, its Accessibility element
  appears, and today's raise works.
- **Knowing a switch happened.** `NSWorkspace.activeSpaceDidChangeNotification` (10.6+) says that a
  switch happened, with no `userInfo`, so it doesn't say which Space. Asking ScreenCaptureKit
  whether the window is on screen is enough.

**Classification:** documented call, outcome left to the Mac's settings.

**The app's Window menu** is a documented call with an undocumented outcome:

- **How:** press the window's item in the app's Window menu through Accessibility
  (`kAXMenuBarAttribute`, `kAXPressAction`).
- **Why it might work:** AppKit lists an app's windows in that menu, and choosing one makes it key
  and front. By `moveToActiveSpace`'s documentation, that switches Space.
- **Why it isn't recommended:**
  - It depends on the app: not every app has that menu, or lists its windows in it.
  - It matches the window by title, and both the menu's title and the windows' titles can be
    localised or the same for two windows.
  - Whether AppKit lists windows from other Spaces there is untested.

### 3.4 Full-screen windows

- A full-screen window is on its own Space, so from outside it counts as being on another Space.
- **Showing it.** Activating its app should switch to that Space under the same setting. One Apple
  Community thread (macOS 15.4.1) has conflicting reports about this when the setting is off; only
  the search engine's summary was read.
- **Taking it out of full screen** isn't possible with documented API:
  - The `AXFullScreen` attribute isn't in the SDK. Sashwire already reads it as a string for
    `WindowFitter`; the comment in `AXElements.swift` says "the SDK has no constant for it".
  - An Apple Frameworks Engineer (July 2025), asked how to detect full screen from outside, said "I
    don't believe there is another way" besides `_AXUIElementGetWindow` and the full-screen
    attribute.
  - Pressing the window's `kAXFullScreenButtonAttribute` is documented, but needs the window's
    Accessibility element, which isn't available from another Space.
  - So never change a window's full-screen state.
- **Once on its Space**, the display filter captures it, and `WindowFitter` already leaves
  full-screen windows alone (`windowKeptSize`).

### 3.5 Excluded by the owner's rule

| Option | Why excluded |
|---|---|
| CGS/SkyLight calls (`CGSMoveWindowsToManagedSpace`, `CGSGetWindowWorkspace`, `CGSCopySpaces`) | Private API. Apple DTS: "subject to change without notice" |
| The Dock's own Accessibility tree, or a command-click in the Dock | Undocumented UI structure |
| Reading the Mission Control setting from its defaults key | Undocumented key. Infer it from the result instead |

The existing `_AXUIElementGetWindow` lookup (CAS-66) stays the only private call, and issue 40
adds none. It matches a minimised window's Accessibility element to its window number. When it is
missing, the match falls back to frame and title. Whether Accessibility's frame for a minimised
window equals ScreenCaptureKit's is part of checks 3 and 9.

## 4. Side effects, consent and putting things back

### What a person at the Mac would see

| Case | What changes on the Mac's screen |
|---|---|
| In the Dock | The window comes out of the Dock onto the screen |
| Hidden app | Every window of the app comes back |
| Another Space | The display switches Space. With "Displays have separate Spaces" off, Spaces span every display, so every display switches |
| Full screen | The display shows the app in full screen |

Anyone at the Mac sees this. `docs/SECURITY-MODEL.md` promises that the person at the Mac "can see
when anything is shared, and stop it". It doesn't promise that the screen stays as they left it.
A share already changes the screen: it resizes the window, and raises it on a press. Issue 40 adds
something new: content that was out of sight, on another Space or in the Dock, comes into view on
the physical display. That matters when others can see the Mac.

### Proposed handling

1. **Nothing changes until every check passes:** remote viewing allowed, setup finished, the
   window listed, the pane usable. A refused show changes nothing at the Mac. In `plan(_:)`,
   bringing the window here goes after `listedWindow`, before `placement`.
2. **Ask in the pane.** Enter on a tagged row shows one line under the list, in the place refusals
   use, before anything happens. For example: "Brings this window out of the Dock onto the Mac's
   screen. Enter: show. Esc: back." For another Space: "Switches the Mac's screen to another
   Space." A second Enter goes ahead.
3. **Say so at the Mac.** The share's status-menu entry adds "from the Dock", "from a hidden app"
   or "from another Space".
4. **Fail safe.** If the window isn't on screen within 2 s, refuse, and put back what was changed
   (minimise it again, or hide the app again). A Space switch can't be undone (below), so the
   other-Space refusal says the Mac may have switched.
5. **More titles in the list.** The list now carries titles of windows that aren't on screen, such
   as a minimised chat. Whoever holds the owner's SSH login is already trusted with these, but add
   a line to `docs/SECURITY-MODEL.md`.

### Putting things back

This matches issue 10's `FittedWindows`.

- **What is kept.** Extend the per-window record with what bringing the window here changed: that
  it was minimised, or that its app was hidden. Keep this from the first share of the window.
- **Who puts back, and in what order.** The window's last share puts things back:
  1. its frame (`WindowFitter.restore()`, which needs the window on screen);
  2. back to the Dock (set `kAXMinimizedAttribute` to true);
  3. hide the app (`NSRunningApplication.hide()`), only when no share of any window of that app
     remains.
- **When a step fails.** Use issue 10's tries (3, 200 ms apart), and log the window number when
  every try fails.
- **At quit and on a crash.** Quit behaves as issue 10's does: it waits up to the stop limit. A
  crash leaves the window out of the Dock, as it leaves a fitted window resized.
- **Another Space.** The window never moved; the Mac switched. There is no documented way to
  switch the Mac to a chosen Space. Making the previously frontmost app active again might switch
  back, under the same setting, but it might not, and it would surprise someone using the Mac. So
  leave the Mac where it is.
- **If the person at the Mac minimises or hides it during the share,** the share ends (§6), and
  putting back finds the window already as it was: nothing to do.

## 5. Options, ranked by reliability under the owner's rules

| Rank | Option | Cases it covers | Classification | Reliability | Picker shows |
|---|---|---|---|---|---|
| 1 | Un-minimise in place: `kAXMinimizedAttribute` = false | Minimised on the current Space | Documented | High (check 4) | `in Dock` |
| 2 | Unhide the app: `NSRunningApplication.unhide()` | Hidden apps | Documented | High; shows all the app's windows | `hidden` |
| 3 | Make the app frontmost and let macOS switch (`kAXFrontmostAttribute`, as today) | Another Space, full screen, a window minimised on another Space if check 5 shows the Mac switches | Documented call, outcome left to the Mac's settings | Partial: needs the setting on, and macOS must pick the window's Space | `other Space` |
| 4 | Show in place, view only (`desktopIndependentWindow`) | Another Space (live); Dock (paused, no frames) | Documented (WWDC22) | Frames yes; input, sheets and menus no; content may stall | `other Space · view only` |
| 5 | Press the window's item in the app's Window menu | Another Space | Documented call, undocumented outcome | Low: depends on the app, matched by title | `other Space` |
| 6 | The Dock's Accessibility tree or a command-click | Dock | Undocumented | Excluded | — |
| 7 | CGS/SkyLight Space calls | Everything | Private | Excluded | — |

Options 1 to 3 together are the recommendation. Option 4 could come later, as a preview before
"bring it here", but it means a second capture path and loses the panel and menu work.

## 6. Proposed build

### Listing

- Add `ShareableContent.all()` (`onScreenWindowsOnly: false`) for the catalog only. The reader,
  the tracker and the capture filter keep `onScreen()`.
- `CatalogWindow` gains a place: `.onScreen`, `.dock`, `.hiddenApp` or `.otherSpace`, the last
  meaning "off screen, none of the others".
  - `ScreenCaptureCatalog` sets `.hiddenApp` from `NSRunningApplication.isHidden`.
  - It sets `.dock` from `kAXMinimizedAttribute`, read only for apps that have windows off screen.
    The read runs on the Accessibility queue, with its 0.2 s timeout, so an app that doesn't answer
    leaves its windows `.otherSpace`.
- `CatalogFilter` applies the same size rules to off-screen windows, and also requires a non-empty
  title (owner question 5).
  - Off-screen windows are listed after each app's on-screen windows.
  - On-screen windows count first toward `WireLimits.maxListWindows`, so windows that aren't on
    screen never crowd them out.
- `WindowEntry` gains an optional `place`. Absent means on screen.
  - JSON decoding ignores keys it doesn't know, and a missing optional decodes as nil, so
    `protocolVersion` can stay 1.
  - `ListReplyBudget` must count the new field.
- In the CLI, `WindowRow` draws a dim tag after the title: `in Dock`, `hidden` or `other Space`.

### Showing

- **The bring-here step.** `ShareController.plan(_:)` calls a new seam that brings the window here
  (Accessibility and `NSRunningApplication` in `SashwireMac`, with a fake in tests). It then asks
  `ShareableContent.onScreen()` every 100 ms, using `PollSleeper`, until the window is on screen,
  for at most 2 s. After that, the show runs as today.
- **Putting back** follows §4.
- **During a share.** When the tracker finds no snapshot, it looks in all windows.
  - If the window still exists but isn't on screen, the share ends with a new `CaptureEnd`: "The
    window went to the Dock or another Space."
  - The CLI doesn't follow another window on that end.
  - The full listing also gives `WindowFollow` a start list that includes windows on other Spaces.

### Proposed "Done when"

- **Listing.** The picker and `sashwire list` list, after each app's on-screen windows:
  - windows minimised to the Dock, tagged `in Dock`;
  - windows of hidden apps, tagged `hidden`;
  - windows on other Spaces, full screen included, tagged `other Space`.
- **Asking.** Choosing a tagged row asks once in the pane, and says what will change on the Mac's
  screen.
- **Showing.** Going ahead does one of these:
  - un-minimises the window (`kAXMinimizedAttribute`);
  - unhides its app (`NSRunningApplication.unhide()`);
  - makes its app frontmost, so that macOS switches Space.

  It then shares the window as today, once ScreenCaptureKit reports it on screen.
- **Refusing.** If the window isn't on screen within 2 s, the show is refused with a reason. For
  another Space, the reason names the Mission Control setting. A window taken out of the Dock goes
  back, and an app that was unhidden is hidden again.
- **Checks first.** Nothing at the Mac changes before the show's checks pass: remote viewing,
  setup, the window listed, the pane's size.
- **Putting back.** When the window's last share ends, its frame is put back (issue 10). Then the
  window goes back to the Dock, or its app is hidden again, if the show changed that. The Mac is
  not switched back to an earlier Space.
- **The Mac's menu** says, for each share, whether its window came from the Dock, a hidden app or
  another Space.
- **Leaving during a share.** If the person at the Mac minimises the shared window, or it leaves
  the current Space, the share ends with a message saying so, and the CLI doesn't follow another
  window.
- **API.** The build adds no private or undocumented call. The capture, the reader and the tracker
  still use on-screen content only.
- **Tests** (Swift Testing) cover:
  - the listing: tags, order, the cap, the title rule, Sashwire's own windows left out;
  - the wire field, including that an absent one means on screen;
  - the bring-here step, for each case: success, the 2 s limit passing, Accessibility failing, and
    a refused check changing nothing;
  - putting back: one share, two shares, a share starting while putting back, a failure being
    logged;
  - the tracker's new end.
- **Docs.** The README's "Not yet" line and `docs/SECURITY-MODEL.md` are updated.
- **Hand checks.** Checks 9 to 12 pass on macOS 26.

## 7. By-hand checks on the owner's Mac

Run these on macOS 26, and on macOS 15 too if a Mac with it is at hand. Use windows that show
nothing private.

**Setup**

1. In System Settings > Desktop & Dock > Mission Control, note whether "When switching to an
   application, switch to a Space with open windows for the application" and "Displays have
   separate Spaces" are on. Turn the first one on for checks 2 to 8.
2. Prepare the windows:
   1. Make a second desktop in Mission Control.
   2. On Desktop 1, open the terminal you will type in.
   3. In TextEdit, make document A on Desktop 1 and minimise it (Cmd-M).
   4. In TextEdit, make document B, and drag it to Desktop 2.
   5. Move Notes' only window to Desktop 2, and minimise it there.
   6. On Desktop 1, open Calculator and hide it (Cmd-H).
   7. Put a Preview window in full screen.
   8. Go back to Desktop 1.

**Accessibility, without Sashwire**

These commands use System Events, which goes through Accessibility. The first one asks to let the
terminal control the computer: allow it, and remove that grant when done. Xcode's Accessibility
Inspector shows the same information without a script.

3. Run these, and note which windows each lists and the values:
   - `osascript -e 'tell application "System Events" to get name of every window of process "TextEdit"'`
   - `osascript -e 'tell application "System Events" to get value of attribute "AXMinimized" of every window of process "TextEdit"'`

   Expected: A is listed, and is minimised; B is not listed. Repeat both commands for `Notes`
   (minimised on Desktop 2) and `Calculator` (hidden), and note whether each window is listed.
4. Un-minimise A from Desktop 1, using its name from check 3:
   - `osascript -e 'tell application "System Events" to set value of attribute "AXMinimized" of window "NAME" of process "TextEdit" to false'`

   Expected: A comes out of the Dock on Desktop 1. Note roughly how long it takes to settle.
5. If check 3 listed Notes' window, do the same for it, from Desktop 1. Note which of these
   happens:
   - the Mac switches to Desktop 2;
   - the window comes back on Desktop 1;
   - it comes back on Desktop 2 and the Mac doesn't switch;
   - nothing happens.

   If check 3 didn't list it, note that: such windows are only reachable through check 6.
6. Activation with the setting on and off:
   1. Minimise A again, so that TextEdit's only window not in the Dock is B, on Desktop 2. From
      Desktop 1, run
      `osascript -e 'tell application "System Events" to set frontmost of process "TextEdit" to true'`.
      Note whether the Mac switches to Desktop 2, and which window is in front.
   2. Un-minimise A on Desktop 1, go back to Desktop 1, and run the same command. Expected: no
      switch.
   3. Turn the setting off, minimise A, and run it again from Desktop 1. Expected: no switch, and
      no TextEdit window comes into view.
7. With the setting on, from Desktop 1, run the same command for `Preview`. Note whether the Mac
   goes to Preview's full-screen Space. Repeat with the setting off.
8. Run `osascript -e 'tell application "System Events" to set visible of process "Calculator" to true'`.
   Note whether its window comes back, and whether Calculator becomes frontmost.

**With the build**

9. In an SSH session on Desktop 1, with the windows from check 2, open the `sashwire` picker.
   Note:
   - every tagged row, and its tag;
   - every row that is none of `in Dock`, `hidden` or `other Space` (windows closed but kept), and
     its app;
   - for minimised windows, whether the size shown matches the real window.
10. Show an `in Dock` row:
    1. Expected: the pane asks first; then the window comes out of the Dock, the picture appears,
       and the window is fitted to the pane.
    2. Quit with `Ctrl-]` `q`. Expected: the window goes back to its frame, then into the Dock.
    3. Repeat with the `hidden` row: Calculator should be hidden again at the end.
    4. Repeat with an `other Space` row: the Mac switches, and stays on that Space at the end.
11. During a share, at the Mac, minimise the shared window. In a second share, switch desktops at
    the Mac. Expected each time: the pane says the window went to the Dock or another Space, not
    "closed", and doesn't jump to another window.
12. With the setting off, pick an `other Space` row. Expected: a refusal within about 2 s that names
    the setting, and nothing changes on the Mac.
13. Put both settings back as noted in check 1.

## 8. Open questions for the owner

1. **Other Spaces.** That part works only when the Mac's setting is on, and macOS picks the
   Space. Build it now, or only the Dock and hidden apps?
   *Default: build both; the other-Space case refuses clearly when macOS doesn't switch.*
2. **Asking first.** Should the pane ask before the Mac's screen changes? Should the Mac also
   get a switch that turns the feature off?
   *Default: ask once per show in the pane, and note it in the Mac's menu; no extra switch.*
3. **Putting back.** At the end of a share, send a window back to the Dock and hide an app
   again; leave the Mac on the Space it switched to?
   *Default: yes to all three, after the frame is put back.*
4. **Full-screen windows.** List them as `other Space` (showing one switches the Mac into its
   full-screen Space), or leave them out?
   *Default: list them; never take a window out of full screen.*
5. **Windows closed but kept.** These can't be told from windows on another Space. List
   off-screen windows only when they have a title?
   *Default: yes; look at check 9's results before release.*
6. **macOS 15.** Is a Mac with macOS 15 available for checks 3 to 12?
   *Default: check on 26 only, and say in the README that 15 is untested for this.*

---

## Sources

All were read on 2026-12-12. Apple's documentation pages were read through their JSON form
(`https://developer.apple.com/tutorials/data/documentation/…`), because the HTML pages render only
in a browser.

**Apple SDK headers** (MacOSX 27.2 SDK in Xcode)

- ScreenCaptureKit: `SCShareableContent.h`, `SCStream.h`
- HIServices: `AXAttributeConstants.h`, `AXActionConstants.h`
- AppKit: `NSRunningApplication.h`, `NSWindow.h`, `NSWorkspace.h`
- CoreGraphics: `CGWindow.h`

**Apple documentation**

- ScreenCaptureKit:
  - https://developer.apple.com/documentation/screencapturekit/scwindow/isonscreen
  - https://developer.apple.com/documentation/screencapturekit/scwindow/isactive
  - https://developer.apple.com/documentation/screencapturekit/scwindow/frame
  - https://developer.apple.com/documentation/screencapturekit/scwindow/windowlayer
  - https://developer.apple.com/documentation/screencapturekit/scshareablecontent/getexcludingdesktopwindows(_:onscreenwindowsonly:completionhandler:)
  - https://developer.apple.com/documentation/screencapturekit/sccontentfilter/init(desktopindependentwindow:)
  - https://developer.apple.com/documentation/screencapturekit/scframestatus/idle
  - https://developer.apple.com/documentation/screencapturekit/scframestatus/blank
  - https://developer.apple.com/documentation/screencapturekit/scframestatus/suspended
- Accessibility:
  - https://developer.apple.com/documentation/applicationservices/kaxminimizedattribute
  - https://developer.apple.com/documentation/applicationservices/kaxraiseaction
- AppKit:
  - https://developer.apple.com/documentation/appkit/nsrunningapplication/activate(options:)
  - https://developer.apple.com/documentation/appkit/nsrunningapplication/activate(from:options:)
  - https://developer.apple.com/documentation/appkit/nsrunningapplication/ishidden
  - https://developer.apple.com/documentation/appkit/nsrunningapplication/unhide()
  - https://developer.apple.com/documentation/appkit/nsapplication/activationoptions/activateallwindows
  - https://developer.apple.com/documentation/appkit/passing-control-from-one-app-to-another-with-cooperative-activation
  - https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct/movetoactivespace
  - https://developer.apple.com/documentation/appkit/nswindow/isonactivespace
  - https://developer.apple.com/documentation/appkit/nsworkspace/activespacedidchangenotification
- CoreGraphics:
  - https://developer.apple.com/documentation/coregraphics/cgwindowlistoption/optionall
  - https://developer.apple.com/documentation/coregraphics/cgwindowlistoption/optiononscreenonly
  - https://developer.apple.com/documentation/coregraphics/kcgwindowisonscreen
- Desktop & Dock settings, one page for each macOS version:
  - macOS 15: https://support.apple.com/guide/mac-help/mchlp1119/15.0/mac/15.0
  - macOS 26: https://support.apple.com/guide/mac-help/mchlp1119/26/mac/26
  - macOS 27: https://support.apple.com/guide/mac-help/change-desktop-dock-settings-mchlp1119/mac

**WWDC**

- WWDC22 10155, "Take ScreenCaptureKit to the next level":
  https://developer.apple.com/videos/play/wwdc2022/10155/
- WWDC22 10156, "Meet ScreenCaptureKit":
  https://developer.apple.com/videos/play/wwdc2022/10156/

**Apple Developer Forums and mailing lists**

- No API for Space assignment (macOS 27 beta, June 2026; Apple DTS reply):
  https://developer.apple.com/forums/thread/830748
- Full-screen detection and `optionAll` (July 2025; Apple Frameworks Engineer and DTS replies):
  https://developer.apple.com/forums/thread/792917
- Window reopening and Spaces (macOS 26 and 27, Aug 2025 to Sep 2026):
  https://developer.apple.com/forums/thread/798325
- Frames from off-screen windows (Nov 2022, no answer):
  https://developer.apple.com/forums/thread/720228
- accessibility-dev: `kAXWindowsAttribute` and Spaces (2009, 10.5.7). The archive didn't load;
  quoted from the search engine's extract:
  https://lists.apple.com/archives/accessibility-dev/2009/May/msg00001.html
- accessibility-dev: hidden Cocoa apps and `kAXWindowsAttribute` (2003). Same caveat:
  https://lists.apple.com/archives/accessibility-dev/2003/Mar/msg00042.html

**Other sources**

- WebKit bug 331092, video blank in captures while the window is on another Space (macOS 26.6.2):
  https://bugs.webkit.org/show_bug.cgi?id=331092
- Chromium:
  - `focus_window_set.mm` (2013):
    https://chromium.googlesource.com/chromium/src/+/719a425c/ui/base/cocoa/focus_window_set.mm
  - "Adjust to macOS 13 window minimize semantics" (May 2023):
    https://chromium.googlesource.com/chromium/src/+/565bac2b35961528f86a2fe4f2755f918051a061
- AltTab:
  - Issue 1324 (macOS 12.2; maintainer's comment Feb 2025):
    https://github.com/lwouis/alt-tab-macos/issues/1324
  - Contributing guide:
    https://github.com/lwouis/alt-tab-macos/blob/master/docs/contributing.md
- AeroSpace guide: https://nikitabobko.github.io/AeroSpace/guide
- OBS, macOS Screen Capture source: https://obsproject.com/kb/macos-screen-capture-source
- Opening a minimised window on the current Space (2018):
  https://alvinalexander.com/mac-os-x/mac-spaces-open-minimized-window-current-space-dock
- Keyboard Maestro forum, minimise and un-minimise (Nov 2024 to Jan 2025):
  https://forum.keyboardmaestro.com/t/minimize-unminimize/38522?page=2

No code from any project was copied or adapted. Other apps' sources were read only for what
their authors say about macOS's behaviour.
