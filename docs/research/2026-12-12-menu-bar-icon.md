# Sashwire: keeping the menu bar icon clear of the notch

Research date: 2026-12-12. Scope: issue 46 (keep the menu bar icon visible
on a MacBook with a notch). No code was changed. Every source was read on
2026-12-12; keys such as [A3] point to the list at the end.

## Recommendation (short)

macOS has no documented way for an app to choose or keep its icon's place,
or to learn that the notch hides it. Apple says so itself: you can't
"predict the location of your menu bar extra" [A14], and `isVisible`
"returns true even if the status item is temporarily hidden due to
insufficient space in the menu bar" [A3]. Under the owner's rule (no
private API, no undocumented behaviour that could break on an update):

1. **Tell people, always.** The setup window's Ready step and the README
   say where the icon is and what to do when it isn't there: make room,
   then hold ⌘ and drag the icon right, toward the clock [U1–U3]. On
   macOS 26, also check System Settings › Menu Bar › Allow in the Menu
   Bar [U4].
2. **Make that text reachable while the icon is hidden.** Opening
   Sashwire again while it runs brings its window forward
   (`applicationShouldHandleReopen(_:hasVisibleWindows:)` [A19]). That is
   the first step of issue 37, which should come back for the rest:
   seeing shares and stopping them without the menu.
3. **Pin only what is documented.** Set `autosaveName` to one fixed name,
   today's automatic one, `Item-0`, so a place someone chose can't be lost
   to a naming change. Keep `behavior` empty, so ⌘-dragging can't remove
   the icon. Don't write the `NSStatusItem Preferred Position …` default,
   and don't guess visibility from occlusion, window frames or the window
   list.

Also correct the README's security claim "Always visible": the notch can
hide the icon, macOS 26 lets people turn it off, and the app can't tell
either.

---

## 1. What the app does today

- `StatusMenu.install()` (`Sources/SashwireMac/StatusMenu.swift`) makes
  the item with `NSStatusBar.system.statusItem(withLength:
  NSStatusItem.variableLength)` and sets its `menu`. The button's image is
  an SF Symbol from `MenuText.symbolName`: `circle`, or
  `circle.inset.filled` while something is shared. Nothing sets
  `autosaveName`, `behavior` or `isVisible`, and nothing calls
  `removeStatusItem`. Quitting goes through `NSApplication.terminate`.
- `AppDelegate.claimed(_:)` calls `menu.install()` after the socket claim,
  so the item appears a moment after launch, later than any menu bar app
  already running.
- The bundle is `LSUIElement`: no Dock icon and no app menus. While no
  window is open, the status item is the only way in. Apple's advice to
  offer a Dock menu as well [A14] doesn't apply.
- History. `git log -S autosaveName --all` finds no commit.
  `statusItem(withLength:` arrived with the first commit, "chore: publish
  Sashwire's source" (2026-12-09), and is the same in v1.0.0, v1.1.0 and
  main. `APP_ID` in `scripts/build_app.py` is `org.vinnyt.sashwire` in all
  three. Before this repository's history starts, pre-release builds
  0.1.0 to 0.2.1 used `org.vinnyt.casement`; the rename came in 0.3.0
  (2026-12-05). So between 0.3.0 and 1.1.0 neither the item's name nor
  the bundle ID (which names the defaults domain) changed. The 1.0.0
  update did not hide the icon by renaming anything.
- On the owner's notched MacBook Pro (macOS 26.6.2, 25G83, Sashwire 1.1.0
  running), a read-only `defaults read org.vinnyt.sashwire` shows no
  `NSStatusItem …` key at all [L1]. Other apps' domains on the same Mac
  hold 15 `NSStatusItem Preferred Position …` keys: 9 end in `Item-0`
  (apps that set no name) and 6 in names the apps chose. So Sashwire's
  icon has no saved place, and every launch, each update's relaunch
  included, places it as a new item.

The likely cause of the 1.0.0 report: Sparkle relaunched Sashwire after
the other menu bar apps were running. macOS placed it as a new item at the
left end, nearest the notch, and the full menu bar hid it. That rests on
undocumented ordering (section 3). The by-hand checks in section 7 test it.

## 2. What Apple documents

| Topic | What Apple says | macOS | Source |
|---|---|---|---|
| Making an item | `statusItem(withLength:)` "Returns a newly created status item that has been allotted a specified space within the status bar." Nothing on where. | all | [A9] |
| Placement | Menu bar extras sit at the trailing end, "Space permitting". "If there are too many menu bar extras, the system may hide some to avoid crowding app menus." "You can't be sure which other menu bar extras people have chosen to display or predict the location of your menu bar extra." | HIG, latest change 2025-06-09 | [A14] |
| No guarantee | "Status items are not guaranteed to be available at all times. For this reason, do not rely on them being available." | all | [A8] |
| `autosaveName` | "A unique name for saving and restoring information about a status item." "If you do not provide an autosave name for a status item, the system automatically chooses a unique name. Setting this property to nil resets it to the automatically chosen name." "Applications with multiple status items should set an autosave name after creating each item." It doesn't say which information; position isn't named. | 10.12+ | [A2] |
| `isVisible` | Setting it shows or hides the item; it "may also change if the user removes the item manually", observable with KVO. "The status item's visiblity persists and restores automatically based on the value of autosaveName." "This property returns true even if the status item is temporarily hidden due to insufficient space in the menu bar. The default value is true." | 10.12+ | [A3] |
| `behavior` | `removalAllowed`: "Status items with this behavior allow interactive removal from the menu bar. Upon removal, the item's isVisible property changes to false." `terminationOnRemoval`: "quits the application if the user removes it from the menu bar", and implies `removalAllowed`. With neither set (Sashwire today), removal isn't offered. | 10.12+ | [A4], [A5], [A6] |
| ⌘-drag | "To rearrange status menus, press and hold the Command key while you drag an icon." "To quickly remove a status menu, press and hold the Command key while you drag the icon out of the menu bar." The same text in the guides for 15, 26 and 27. | 15, 26, 27 | [U1], [U2], [U3] |
| Allow in the Menu Bar | System Settings › Menu Bar: "Some applications provide menu bar items for extra functionality." Each app: "Select to show in the menu bar." macOS 15's settings page has no such section. | 26, 27 | [U4], [U5], [U6] |
| Reading that setting | DTS, asked whether an app can read its "Allow in the menu bar" state: the answer "is 'No.'" DTS suggests `removalAllowed` with KVO instead. FB18341478 asks Apple for an API. | 26 (Jun 2025) | [F1] |
| Background visibility | "macOS 26 beta has a new requirement that programs running in the background must be visible to the user somehow. Normally a status menu item would be sufficient to meet that requirement." | 26 | [F2] |
| Notch geometry | `safeAreaInsets`: "On some Macs, the insets reflect the portion of the screen covered by the camera housing." `auxiliaryTopLeftArea` / `auxiliaryTopRightArea`: "The unobscured portion of the top-left [top-right] corner of the screen", in global screen coordinates; nil when the top isn't obscured. | 12.0+ | [A10], [A11], [A12] |
| Button position | The button "is internally created and displayed in the status item"; it "also allows screen position measurement (such as for use with popovers)". | 10.10+ | [A7], [A15] |
| Occlusion | `occlusionState`: "When the value of this property is visible, at least part of the window is visible; otherwise, the window is fully occluded." The 10.9 notes: windows "ordered off screen" count as occluded, and an app "will not become occluded while the status item is visible". Neither says what a status item that macOS hides for lack of room reports. | 10.9+ | [A13], [A15] |
| Relaunch, app update, macOS update | Only visibility is documented to persist, by `autosaveName`. Nothing on position. The macOS 26 and 27 release notes have no status-item entry about place [A16], [A17]. macOS 27 adds `expandedInterfaceDelegate` and `expandedInterfaceSession` [A18], nothing about place. | | |
| Scale to fit below built-in camera | A per-app Get Info setting for apps whose "menu bar items or windows" fall behind the camera housing. It concerns an app's own menus and windows; it does nothing for an `LSUIElement` app's status item. | | [U7] |

## 3. What Apple does not document

None of this may be relied on. It explains what people see.

- **Where a new item goes.** Issue 46 reports that macOS puts newer icons
  nearest the notch; a third-party PR says "a new item lands leftmost"
  [O11]. When room runs out, items "are dropped from the left of the
  status area first" [O6]. "Status items never appear on the left side of
  the notch", and "Any items that can not fit on the right side of the
  notch will be hidden by macOS" [O4]. On macOS 15 and 26 there's "no
  notification to the user, no overflow section" [O1]; see also [O2],
  [O3].
- **The saved place.** AppKit keeps a number per item in the app's own
  defaults under `NSStatusItem Preferred Position <autosaveName>`,
  apparently measured from the right edge, so smaller is further right
  [O6], [O7], [O11]. `NSStatusItem Visible <autosaveName>` sits beside it.
  Automatic names look like `Item-0`, `Item-1` in creation order [O7],
  [L1]. One PR says the automatic name changes each launch [O11]; the nine
  `Item-0` keys on the owner's Mac [L1] argue against that. Writing this
  key, to seed a place right of the notch or to restore one, is private
  behaviour and **not allowed**. It is also fragile: on macOS 26 and 27,
  AppKit is reported to delete the key itself when an item is removed
  with `removeStatusItem` [O8], [O9].
- **When the key is written.** Sashwire has none while it runs [L1].
  Presumably it's written when someone ⌘-drags the item. Unverified; see
  section 7, step 4.
- **Relaunches and app updates.** With a saved place under the same
  bundle ID and name, the item comes back there [O9]; deleting the key
  resets it [O6]. An update that keeps the bundle ID keeps the domain, and
  so the place. Without a saved place, each relaunch makes a new item
  (section 1).
- **macOS updates.** I found no Apple statement, and no reliable report
  either way.
- **macOS 26 internals.** Control Center now hosts third-party items in
  the window server (layer 25 windows). A third-party investigation on
  26.6.2 (25G83, the owner's build) found an item that AppKit had made but
  Control Center never showed, with Allow in the Menu Bar on. It saw "a
  transient offscreen button frame", and found the window record present
  even while its pixels came and went. It closed on 2026-12-04 without a
  cause [O10].
- **macOS 27.** It adds an overflow control: a double arrow "appears when
  the notch or menu system is covering menu bar items. Click it and the
  hidden menu bar items appear to the left of the notch temporarily, so
  you can interact with them" [O5]. Apple's macOS 27 user guide pages on
  the menu bar don't mention it [U3], [U5]. Sashwire doesn't support 27
  yet (README).
- **Spacing.** The global defaults `NSStatusItemSpacing` and
  `NSStatusItemSelectionPadding` fit more items in [O3]. They're
  undocumented, global and the user's own business; they don't belong in
  the README.

## 4. Can the app tell that its icon is hidden?

Not with any documented meaning.

| Signal | API since | What Apple documents | When the notch hides the item | Verdict |
|---|---|---|---|---|
| `isVisible` | 10.12 | Intent, and user removal | "returns true even if the status item is temporarily hidden due to insufficient space" [A3] | Can't tell (documented) |
| `isVisible` KVO with `removalAllowed` | 10.12 | Flips to false when someone removes the item [A5] | Doesn't change; it reports removal, not lack of room | Not for this |
| Allow in the Menu Bar | 26 | No API (DTS) [F1] | n/a | Can't tell |
| Button window frame against `auxiliaryTopRightArea` (or `safeAreaInsets.top > 0`) | button 10.10; auxiliary areas and insets 12.0 | Where the notch is [A10]–[A12]; the button's position is measurable [A15] | Undocumented where AppKit keeps a hidden item's window. macOS 26 draws items through Control Center, and the frame has been seen offscreen for a while [O10] | Undocumented meaning: not allowed |
| `occlusionState` of the button's window | 10.9 | Visible if any part is visible [A13] | Tailscale uses it on 26, with false alarms when the lid closes or displays change [O1]. Reported broken on macOS 27 betas 2 to 5 (FB23349447) [F3]; I found no report of a fix | Undocumented meaning that has already broken on an update: not allowed |
| Window list (`CGWindowList…`) | old | Window info | On 26 the windows belong to Control Center; telling which is Sashwire's means matching undocumented layers and names [O10] | Not allowed |

## 5. Options, ranked

Ranked by reliability under the owner's rules.

| Rank | Option | Documented? | Reliability | Allowed? |
|---|---|---|---|---|
| 1 | **Say it, always.** Setup window (Ready step) and README: where the icon is, and if it isn't visible, make room, then ⌘-drag it toward the clock; on macOS 26, check Allow in the Menu Bar. | Yes [U1]–[U4] | High: depends on no macOS internals, only on people reading it. Can't say "hidden right now". A hidden icon can't be dragged, so the text must say to make room first. | Yes |
| 2 | **Reopen brings the window forward** (first step of issue 37), so the text in option 1 is reachable when the icon is hidden, including after an update. Issue 37 adds shares and Stop. | Yes [A19] | High: a reopen event doesn't depend on the menu bar. | Yes |
| 3 | **Pin `autosaveName` to `Item-0`.** Protects a place someone chose against a change in automatic naming (a second item, a rewrite). It doesn't choose a place. Using today's automatic name means nobody's saved place resets; if the guess were wrong, the cost would be one reset, as with any other name. | Yes [A2] (that it keeps position is not) | Medium: small and safe. | Yes |
| 4 | **Keep `behavior` empty** (no `removalAllowed`, no `terminationOnRemoval`), so ⌘-dragging can't remove the icon that shows sharing. Allow in the Menu Bar can still turn it off on 26. | Yes [A4]–[A6] | High; already so today, just add a test. | Yes |
| 5 | **Detect "hidden" and say so** in the setup window or a notification, by occlusion or by frame against the notch areas. | APIs yes; their meaning here no | Low: false alarms [O1]; broken on 27 betas [F3]; macOS 26 hosts items elsewhere [O10]. If it broke towards "visible" it would fall silent; towards "hidden" it would nag. | No |
| 6 | **Write `NSStatusItem Preferred Position <name>`** to seed a place right of the notch, or to restore one. | No (private) | Low: AppKit deletes it on removal [O8], [O9]; format and units are guesses [O7]. | No |
| 7 | **Count on launch order** (create the item early, or start before other apps at login), or change spacing defaults. | No | Low. | No |

## 6. Recommendation and proposed "Done when"

Build options 1 to 4. Leave 5 to 7 out; revisit 5 only if Apple documents
a signal (FB18341478 asks for one). Bring issue 37 back for the rest of
the menu's job.

Proposed setup text (Ready step, wording to taste): "Sashwire's icon, a
circle, is usually in the menu bar near the clock. If you can't see it,
the menu bar is full: hide another icon (System Settings › Menu Bar), then
hold ⌘ and drag Sashwire's icon right, toward the clock. On macOS 26,
check that Sashwire is on under Allow in the Menu Bar."

Done when:

- After a fresh install, the setup window's Ready step says where the
  icon is and how to make it visible (make room, ⌘-drag toward the clock;
  Allow in the Menu Bar on macOS 26). After an update, opening Sashwire
  again while it runs (Finder, Spotlight, `open -a Sashwire`) brings the
  setup window forward with the same text. Tests cover the text and the
  reopen.
- `StatusMenu` makes its item through a protocol we own. The AppKit
  adapter sets `autosaveName` to the constant `Item-0` right after
  creating the item, and leaves `behavior` empty. Tests with a fake check
  the name, the empty behavior, and that nothing else about the item's
  place is set.
- No code reads or writes `NSStatusItem …` defaults, calls
  `removeStatusItem`, or uses occlusion, window frames or the window list
  to judge whether the icon shows.
- README: "The menu" says where the icon is and what to do if it isn't
  visible, including reopening Sashwire. The security list's "Always
  visible" says the icon can be hidden by the notch or turned off in
  System Settings, and what to do.
- `scripts/test.sh` passes, with no warnings and the coverage gate met.
- The owner's checks in section 7 pass on macOS 26.

## 7. By-hand checks for the owner

On the notched MacBook, macOS 26, Sashwire running. Only the owner does
these; agents never touch the menu bar or System Settings.

1. Look for Sashwire's circle right of the notch. Then open System
   Settings › Menu Bar and find Sashwire under Allow in the Menu Bar: is it
   listed, and on?
2. If it's on but the icon isn't visible, make room: turn one or two other
   apps off in that list until the circle appears.
3. Hold ⌘ and drag the circle right, next to the clock and Control Center.
   Turn the other apps back on. Sashwire should stay visible.
4. In Terminal (read only, never write it):
   `defaults read org.vinnyt.sashwire "NSStatusItem Preferred Position Item-0"`.
   Before step 3 there was no such key. Note whether there is one now.
5. Quit Sashwire from its menu, open it again, and check that the circle
   comes back in the same place and the key from step 4 is still there.
6. With Sashwire running, open it again from Finder, then from Spotlight.
   The setup window comes to the front without focus, so it may not be
   key: Esc and typing may do nothing until you click it. Check that this
   is acceptable.
7. At the next update (1.1.1), check the place and the key, as in step 5,
   after Sparkle relaunches it.
8. Later, on macOS 27: check that the place survives the macOS update,
   whether the double-arrow overflow control appears, and whether
   Sashwire's icon can be ⌘-dragged out of it. Report back so the README
   can mention it.

---

## Sources (all read 2026-12-12)

Apple developer documentation:

- [A2] `NSStatusItem.autosaveName`: https://developer.apple.com/documentation/appkit/nsstatusitem/autosavename-swift.property
- [A3] `NSStatusItem.isVisible`: https://developer.apple.com/documentation/appkit/nsstatusitem/isvisible
- [A4] `NSStatusItem.Behavior`: https://developer.apple.com/documentation/appkit/nsstatusitem/behavior-swift.struct
- [A5] `removalAllowed`: https://developer.apple.com/documentation/appkit/nsstatusitem/behavior-swift.struct/removalallowed
- [A6] `terminationOnRemoval`: https://developer.apple.com/documentation/appkit/nsstatusitem/behavior-swift.struct/terminationonremoval
- [A7] `NSStatusItem.button`: https://developer.apple.com/documentation/appkit/nsstatusitem/button
- [A8] `NSStatusBar`: https://developer.apple.com/documentation/appkit/nsstatusbar
- [A9] `statusItem(withLength:)`: https://developer.apple.com/documentation/appkit/nsstatusbar/statusitem(withlength:)
- [A10] `NSScreen.safeAreaInsets`: https://developer.apple.com/documentation/appkit/nsscreen/safeareainsets
- [A11] `NSScreen.auxiliaryTopLeftArea`: https://developer.apple.com/documentation/appkit/nsscreen/auxiliarytopleftarea-uglc
- [A12] `NSScreen.auxiliaryTopRightArea`: https://developer.apple.com/documentation/appkit/nsscreen/auxiliarytoprightarea-gr2n
- [A13] `NSWindow.occlusionState`: https://developer.apple.com/documentation/appkit/nswindow/occlusionstate-swift.property
- [A14] Human Interface Guidelines, The menu bar: https://developer.apple.com/design/human-interface-guidelines/the-menu-bar
- [A15] AppKit Release Notes, macOS 10.12 and earlier (10.10 "NSStatusItem appearance and Dark Menu support"; 10.9 occlusion notes): https://developer.apple.com/library/archive/releasenotes/AppKit/RN-AppKitOlderNotes/index.html
- [A16] macOS Tahoe 26 Release Notes: https://developer.apple.com/documentation/macos-release-notes/macos-26-release-notes
- [A17] macOS 27 Golden Gate Release Notes: https://developer.apple.com/documentation/macos-release-notes/macos-27-release-notes
- [A18] `NSStatusItem.expandedInterfaceDelegate` (macOS 27.0): https://developer.apple.com/documentation/appkit/nsstatusitem/expandedinterfacedelegate
- [A19] `applicationShouldHandleReopen(_:hasVisibleWindows:)`: https://developer.apple.com/documentation/appkit/nsapplicationdelegate/applicationshouldhandlereopen(_:hasvisiblewindows:)

Apple user guides and support:

- [U1] What's in the menu bar on Mac? (macOS 15): https://support.apple.com/guide/mac-help/mchlp1446/15.0/mac/15.0
- [U2] Same, macOS 26: https://support.apple.com/guide/mac-help/mchlp1446/26/mac/26
- [U3] Same, macOS 27: https://support.apple.com/guide/mac-help/mchlp1446/27/mac/27
- [U4] Change Menu Bar settings on Mac (macOS 26): https://support.apple.com/guide/mac-help/mchlad96d366/26/mac/26
- [U5] Same, macOS 27: https://support.apple.com/guide/mac-help/mchlad96d366/27/mac/27
- [U6] Change Control Center settings on Mac (macOS 15): https://support.apple.com/guide/mac-help/mchlad96d366/15.0/mac/15.0
- [U7] Appear below the camera area (Scale to fit): https://support.apple.com/102125

Apple Developer Forums:

- [F1] Can I determine if the user disallowed my menubar item? (DTS, June 2025): https://developer.apple.com/forums/thread/788101
- [F2] macOS26: MenuBarExtra item not showing (DTS, July and August 2025): https://developer.apple.com/forums/thread/794920
- [F3] Various menu bar NSStatusItem issues with macOS 27 (June to November 2026): https://developer.apple.com/forums/thread/836113

Other sources (descriptions only; no code read or used):

- [O1] Tailscale, macOS notch escape (2026-03-27): https://tailscale.com/blog/macos-notch-escape
- [O2] Michael Tsai, Mac menu bar icons and the notch (2023-12-08, updated 2024): https://mjtsai.com/blog/2023/12/08/mac-menu-bar-icons-and-the-notch
- [O3] Jesse Squires, MacBook notch and menu bar fixes (2023-12-16, updated 2024-05-29): https://www.jessesquires.com/blog/2023/12/16/macbook-notch-and-menu-bar-fixes/
- [O4] Bjango, iStat Menus 7 help, hidden items: https://bjango.com/help/istatmenus7/hiddenitems/
- [O5] MacStories, macOS 27 review, page 3 (about 2026-09-12): https://www.macstories.net/stories/macos-27-the-macstories-review/3/
- [O6] Punchcard, Rearranging menu bar icons on a Mac (2026-08-23): https://punchcard.everydaymactools.com/blog/rearranging-menu-bar-icons-on-a-mac-and-why-some-refuse-to-move.html
- [O7] Dozer issue 69, preferred position keys (2019 to 2021): https://github.com/Mortennn/Dozer/issues/69
- [O8] quotabar pull request, removal clears the saved position on macOS 26 (2026-10-07): https://github.com/majiayu000/quotabar/pull/210
- [O9] CodexBar pull request, saved positions across removal, macOS 26 and 27 (2026-09-17): https://github.com/steipete/CodexBar/pull/3723
- [O10] CodexBar issue 3377, item never hosted by Control Center on 26.6.2 (2026-09-02 to 2026-12-04): https://github.com/steipete/CodexBar/issues/3377
- [O11] fused-render pull request, autosave name and the leftmost slot (2026-10-13; partly withdrawn by a later PR): https://github.com/fusedio/fused-render/pull/1609

Local evidence:

- [L1] Read-only checks on the owner's notched MacBook Pro, macOS 26.6.2
  (25G83), Sashwire 1.1.0 running, 2026-12-12: `defaults read
  org.vinnyt.sashwire` (no `NSStatusItem …` keys) and `defaults find
  "NSStatusItem Preferred Position"` (15 keys in other apps' domains, 9 of
  them `Item-0`). Nothing was written.
