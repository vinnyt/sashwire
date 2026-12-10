# Whole menus in a share

Date: 2026-12-09. Ticket: CAS-110. Builds on CAS-89
(`2026-12-08-panels-in-shared-window-design.md`). Behaviour approved by
the owner, who chose to grow the picture over sliding the menu into it.

## Why

A shared app's right-click menus, pop-up button lists and completion
lists are its own windows, so they show in the pane, but the picture is
cropped to the shared window: a menu reaching past the window's edge is
cut off, and its hidden part can't be clicked.

## Behaviour

- While the app has menus open from the shared window (touching the
  window, its sheets or its panel, or a menu that does), the picture
  grows to the window (with its sheets, if any) and those menus,
  submenus included, and shrinks back once they all close; while one
  stays open it doesn't shrink. A menu opened elsewhere (another
  document's, the main menu at the menu bar, a status item's) neither
  grows the picture nor shows. Other windows of the app reaching past
  the window and its sheets stay out of it, other apps' windows never
  show, and where no included window lies the picture shows nothing.
  It still fits the pane.
- A menu shows within a fraction of a second.
- A click lands only on the window, its sheet or panel, or an open menu
  of the app that the picture shows. Right-press, drag onto an item,
  release: the item runs. A release never picks an item the terminal's
  pointer wasn't moved onto.
- Nothing moves on the Mac.

## Design

- **What counts** (`OpenMenus`, pure). A window of the app at a level
  from `kCGPopUpMenuWindowLevel` (101) up to, not including,
  `kCGHelpWindowLevel` (200), among the app's on-screen windows that
  the tracker reads with the shared window each time
  (`WindowSnapshot.appWindows`: ScreenCaptureKit's on-screen
  `SCShareableContent`, through `SCWindowReader` behind
  `WindowFrameReading`; tests use `FakeReader`), that overlaps, or lies
  within 4 pt of, the window, its sheets or the panel, or a menu that
  counts, transitively (`OpenMenus.counted`). The anchors are the
  panel's frames while the picture shows the Open or Save panel, else
  the window and its sheets (`CaptureTracking.menus(at:with:)`). So a
  context menu, pop-up list or completion list opened from the window
  counts, with its submenus beside it; another document's menu, the
  main menu below the menu bar and a far overlay don't. No new read and
  no new seam: the tracker already made this read for the window and
  its displays. The SDK headers name 101 as AppKit's
  `NSPopUpMenuWindowLevel`, where `NSMenu` draws context menus, pop-up
  and combo buttons' lists and submenus. They name no level for a combo
  box's list or a completion list; the range takes one drawn at 101 or
  at the overlay level (102). Tooltips (help level, 200, from the
  headers: not probed), drag images (500) and status items (25) don't
  count. A menu that counts is in the picture when the display showing
  most of it is the window's, and it reaches past the window and its
  sheets (or past the panel) by more than 1 pt. The first design read
  the window server's list of windows over the shared one, as a press
  then did; CAS-89's review 3 replaced that read with the window
  server's hit test, so this one moved here.
- **Reads** (`CaptureTracker`). A posted event asks the tracker for
  reads (`ReadRequest`, told from the event alone; `TrackerWakeup`): a
  button's press or release, of any button, for reads about 30, 100
  and 250 ms later (waits of 30, 70 and 150 ms), as menus open on a
  press and panels open or close on a release; a key's up, or a key
  typed as text (no key code: down and up at once, with no up from the
  CLI), for one at once, as a key acts on its down, and one 250 ms
  later, for a menu or completion list that comes late. Anything else
  asks nothing. This
  replaces CAS-89's immediate read after a release. A plain wake (a
  resize) between follow-ups reads at once; the follow-ups still to
  come then run from that read. While a read finds a menu that counts
  open the next comes after 100 ms, otherwise after a second. A read
  that finds one open, and a press's follow-ups, don't ask the app for
  its panel or sheet: that is as the last read found it, so the fast
  reads don't wait on an app's Accessibility while it tracks its menu.
  It is still asked once a second has passed since it last was and
  since such reads began, timed by the input's clock (`InputClock`),
  however often reads come, so a panel that comes while a menu-level
  window never closes is followed, and the read that first finds a
  menu, or a press's, never asks however long ago the last ask was.
  Each read is ScreenCaptureKit's list and the pane: up to
  ten a second while a menu is open, plus one per filter change. That
  list's cost wasn't timed (it needs the signed app; the review's
  probe of the window server's comparable list: 100 calls, mean 2 ms,
  worst 45 ms); the owner's check covers the CPU. A read that fails
  ends the share, as before, except one right after a read that found
  a menu open: that is tried again a second later, and a second
  failure in a row ends it, so the faster reads don't raise the chance
  a passing failure ends a share.
- **The window's picture.** The crop covers the window, its sheets and
  the menus that count, cut to the window's display, fitted to the
  pane. While a menu that counts stays open it covers the crop before
  too, so it grows as submenus open but doesn't shrink under a
  dragging pointer, until all close. Every other window of the app
  reaching past the window and its sheets by more than 1 pt is left
  out (`exceptingWindows`), at any level but the menus that count:
  another document, an always-on-top window, a tooltip, and a window
  lying within a menu's frame, which would show through its corners.
  One lying wholly within the window or a sheet stays. CAS-89's order
  holds: a filter that hides windows goes on before the crop grows,
  one that shows them after it shrinks.
- **The panel's picture** (CAS-89's dim and centre). The panel's menus
  already show, cut at the panel's edge. Now a menu that counts
  reaching past the panel grows the captured part to the panel and the
  menu (held while one stays open), and that is centred as a whole on
  the canvas, which grows if it must. So the panel shifts by half the
  overhang while the menu is open, and the part the two don't cover
  shows black over the backdrop, as the panel's rounded corners do.
  Besides the windows below the main menu's level that aren't the
  panel's (CAS-89), any reaching past the panel is left out, but the
  menus that count.
- **Which mapping a frame has.** Input maps onto the last picture sent
  (CAS-89). Menus change the crop often, so the window's picture now
  learns the new configuration before the capture changes, as the
  panel's did, and a frame of the new one is never sent as the old
  one's. Until a frame of the new one comes, a window frame of the
  output size of a configuration applied since the last frame of its
  own (the latest of that size; up to four kept), and not the new
  one's, is in flight from before and keeps that one's mapping
  (`SharePicture`). Frames come in order, so one of an earlier
  configuration ends those before it. A frame of the new one's size may
  be its or an earlier one's of that size: it maps by the new one, and
  ends only those up to the latest of that size, so a menu opening and
  closing before a frame of the grown picture came leaves that frame
  its mapping. Leaving the panel picture keeps
  CAS-89's order: the window's picture follows after the capture.
- **Input.** A press or scroll is decided as in CAS-89, unchanged here:
  the window server's hit test, the frame, Accessibility's walk for
  another window of the app (a menu of the app passes), the hit read
  again, all within the event's 300 ms deadline. A drag or release on
  the part of the window its press landed on is posted there, asking
  nothing. One off it (`StrayEvent`) is decided the same way at its own
  point, by the same code (`InputInjector.pressArea(at:)`, called from
  `landing` for a press and `stray` for a drag or release), and posted
  at its point when a press there may land now (`StrayLanding.onto`): a
  menu that opened on the press, the window, a sheet or the panel. A
  drag that nothing may take there is kept on the pressed part, at its
  nearest point, so a drag-and-drop never drops onto another app or
  the desktop, but only where a second hit test finds a press there
  would land on the pressed part (`.kept`): where a menu covers that
  point, the drag is dropped, so it never highlights an item the
  terminal's pointer isn't over. A release that nothing may take, and
  a drag or release whose point moves while it is decided (the
  picture's mapping changed) or whose decision ends past its deadline
  (300 ms from when the injector takes it up), is left unmoved
  (`.unmoved`): a drag is dropped, and a release goes up where the
  pointer last went (its last posted point; the press's if none),
  unless the button's last posted drag went onto another part, such as
  a menu's item, or a menu lies where the pointer went: then it goes up
  at the press point. For the second the release asks the window
  server once, without Accessibility, what lies at the pointer
  (`InputInjector.prepareRelease(of:)`); one of the app's windows at the
  pop-up menu level or above is a menu (`ScreenWindow.isMenu(of:)`).
  A drag over a menu lying on the pressed window is on the pressed
  part, posted without a hit test, so only that read tells. So a drag
  across a menu's items and off it, where the drags couldn't follow,
  releases without picking the last item reached (owner steps 9 and
  18), and a drag selecting text, kept on the window, still ends where
  it was kept. A press on one of the app's menus (its hit test found
  one: `PressPart.isMenu`), such as on an item of a menu a click opened,
  is held as on a Mac, where such a press dragged off the menu and
  released outside picks nothing: its drags that nothing may take are
  dropped, never kept on the menu, and its release left unmoved, marked,
  forced or with no drag since the mapping changed goes up beside the
  menu, where no menu lies, not at the press, which would pick the item
  pressed (`MenuEscape`). The points tried are the pointer, then 1 pt
  outside each of the menu's edges, level with the pointer, and its
  corners, nearest the pointer first, on any display; the window
  server's hit test, asking no app, takes the first on the shared
  window, or the panel or a sheet the last focus check matched with
  it, else the first on none of the app's menus (nothing, another of
  its windows, or another app's: the up still goes to the app that
  took the down), else the pointer (step 22). The CLI clamps
  a drag or release past the picture's edge to it, and marks it
  (`MouseEvent.isPastEdge`); no other part may take a marked point. A
  marked drag on the pressed part is posted there,
  and one off it is kept or dropped, as above, so text selection past
  the edge goes on; a marked release is left unmoved, on the pressed
  part too, so a release beside a menu at the picture's edge picks
  nothing (step 19). The mark is an optional JSON key, `"edge":"past"`,
  sent only when set: an unmarked event's bytes are as before, an app
  that predates the key ignores it (`JSONDecoder` skips unknown keys),
  and an event from a CLI that predates it decodes unmarked, so the
  protocol keeps version 1, whose handshake the CLI and the app still
  check. Buttons the injector releases itself (`stop`, `releaseHeld`:
  the share ends, or input is refused) follow the same rule, ignoring a
  mapping change: beside the menu if pressed on one, at the press after
  a drag onto a menu or with a menu at the pointer, else at the pointer
  (step 20). As they first ask the window server, waiting for the main
  actor, an event whose landing is being decided when the injector
  stops is dropped (`.stopped`) once the decision ends, and the stop
  releases its button. A
  release whose press was posted always goes up, so each posted down
  has its up; a share stopped or input released meanwhile has posted
  the up already (`releaseAll`), and the late release then posts
  nothing. When the picture's mapping changes while a button is held
  (`InputInjector.noteFrame`: another crop, size, picture or windows
  left out), the button's release goes up where the pointer last went,
  or, pressed on a menu, is left unmoved and goes up beside it, unless
  a drag comes first (`InputState.noteRemap()`): a press near
  the window's edge opens a menu, the picture grows, and the terminal's
  pointer, unmoved, now maps onto one of its items, which a release
  there would pick. A drag after the change maps as the picture shows
  now. This also lets a drag go from the window into its sheet and
  back, which CAS-89 stopped at the edge.

## Known limits

- A combo box or completion list drawn below the pop-up menu level
  shows where it lies inside the picture and takes clicks, but doesn't
  grow it.
- A window of the app at a menu's level that isn't a menu (an overlay,
  or one drawn fully transparent: ScreenCaptureKit gives no alpha)
  counts as one when it touches the window, and grows the picture.
- A menu opened at the Mac that touches the window counts though it
  isn't the window's: another document's context menu overlapping the
  shared window, or the main menu when the window's top edge is just
  below the menu bar. It grows the picture, shows and takes clicks.
- Tooltips are taken to be at the help level (200), from the SDK
  headers, not probed; one drawn lower would grow the picture.
- A closing menu fades for a moment; the picture shrinks once it's gone.
- A menu reaching onto another display is cut at the window's display's
  edge; one mostly on another display doesn't widen the picture.
- While a menu is open ScreenCaptureKit's list is read ten times a
  second; its cost wasn't timed.
- A drag off its press's part asks the window server on each event
  (twice where nothing may take it), and over a menu Accessibility too;
  a release left unmoved asks it once more, at the pointer, or, pressed
  on a menu, once at the pointer plus eight beside the menu. An app slow
  to answer slows the drag, each event at most its 300 ms deadline,
  after which the drag is dropped and a release goes up where the
  pointer last went, or at the press after a drag onto a menu or with a
  menu there.
- A release where nothing may take it, past the picture's edge, or
  decided late, after a drag reached a menu or with a menu where the
  pointer went, goes up at the press point: it picks nothing, even when
  the release was meant for the item the drags last reached (release on
  it, inside the picture, decided in time, to pick it). Where a pop-up
  button's list opens over the press point, the item there, normally
  the one already chosen, is picked again.
- A release with no drag since the mapping changed goes up where the
  pointer last went, asking nothing, unless pressed on a menu: after a
  drag onto an item and a change (a submenu grew the picture), that
  item runs.
- A press on a menu's item dragged where nothing may take it leaves the
  item it last reached highlighted at the Mac until the release, which
  picks nothing. With the app's menus at every point tried beside the
  menu, its release goes up where the pointer last went, which may be
  the item pressed. The points tried aren't limited to the display: one
  off every display hits nothing, and is taken when no point lies on
  the shared window.
- A window of the app at a menu's level that isn't a menu (a completion
  list, an overlay) is taken as a menu when pressed on: its drags that
  nothing may take, past the edge too, are dropped, and its release
  left unmoved goes up beside it.
- A reader that fails every other read while a menu is open never ends
  the share: each failure follows a read that found a menu open, and
  is retried. The picture then follows a second late.
- A window at a menu's level that never closes and touches the window
  (a persistent overlay) keeps the crop from shrinking while it shows,
  and if the window moves meanwhile the crop keeps covering its old
  places too.
- Configurations are told apart by output size: a frame in flight of
  an earlier one of the same size as a later one, as the crop moves
  without changing size, is mapped with the later one, and one from
  more than four changes back with the current one.

## Tests

`OpenMenusTests`: pop-up and overlay levels count, help, status, drag
and main-menu levels don't; a menu far from the window doesn't count; a
submenu chain beside a menu that counts does, up to 4 pt away and not
5; a pop-up touching a sheet counts; the main menu below the menu bar
doesn't. The tracking suites (`CaptureTrackingMenusTests`): a menu past
the window's bottom-right widens the picture, and closing it returns the
window's; a submenu widens it further; another window of the app
reaching past is left out, at the main menu's, status, help and drag
levels too, and one lying inside a menu's frame; another document's
menu neither grows nor shows, alone or beside the window's, in the
window's picture and in the panel's; the main menu changes nothing;
while a menu stays open the window's and the panel's pictures keep
their size; a menu inside the window or on another display changes
nothing; a panel's menu past the panel grows the composite. CAS-89's
other-windows suite now leaves out main-menu-level, status and tooltip
windows reaching past the sheet, and keeps a tooltip inside it. The
tracker suites: a menu widens the picture and its closing narrows it;
reads every 100 ms only while a menu that counts is open (a far
menu-level window leaves them a second apart); the panel or sheet still
read once a second while a menu stays open (`panelReadWhileOpen`); not
asked by the read that first finds a menu, nor by a press's follow-ups,
but by a release's; reads at 30, 100 and 250 ms after a posted press,
never slower than 100 ms with a menu open, and a plain wake between them
reads at once; a key up reads at once and 250 ms later; a read failing
after one found a menu open is tried again a second later, and a second
failure ends the capture. `TrackerWakeupTests`: a button's press or
release and a key's up ask for their reads, a key down, move, drag or
scroll for none (`ReadRequest(posted:)`, so `posted` can only wake the
tracker through a request); a request wakes it once, a later one
replaces it, a plain signal carries none. The injector
(`InputInjectorTests` menus): press the Where pop-up in Export as PDF,
drag to its item below the sheet's edge, release: the drag and release
post at the item (CAS-89 review 3, Minor 1); right-press, drag onto a
context menu item past the window, release: the same; a drag on its
press's part asks nothing, one off it asks the window server and
Accessibility for the menu; a drag past the window where no window may
take it is kept on the window's edge and released there; one whose kept
point a menu covers is dropped; a release over another app's or a
left-out window goes up where the pointer last went; a drag decided past
its deadline is dropped and its release goes up unmoved; the review's
fixture (right-press at (970, 540), the picture grows, release without
moving) goes up at the press point, and a drag after the growth maps
anew; stop or a refusal's release during a release's decision posts
exactly one up; a mapping change during it leaves the release where the
pointer last went; after a drag reached a menu's item and the next was
dropped where nothing may take it, the release goes up at the press
point, not on the item (`releaseOffMenuAfterItem`, owner step 9), while
after a later drag kept on the window it goes up where that was kept
(`releaseAfterKeptDrag`). Review 2: a release left unmoved, or decided
late, after a drag over a menu lying on the window goes up at the press,
asking no Accessibility (`releaseAfterDragOverMenu`,
`lateReleaseAfterDragOverMenu`); stop and releaseHeld release a button
dragged onto a menu, or with a menu at the pointer, at its press, and
one off any menu where the pointer went (`forcedRelease…`); a drag and
release marked past a menu at the picture's edge are dropped and go up
at the press (`pastMenuEdge`); a selection dragged past the edge is kept
and released at the kept point, without a hit test where it maps
(`selectionPastEdge`); a marked release on the window where a menu lies
over it goes up at the press (`pastEdgeOverMenu`). The CLI
(`InputForwarderPointerTests`): drags and releases past the edge are
marked, a drag back inside isn't, and a release sent where the button
last was carries that drag's mark. The wire (`MouseEdgeTests`): a marked
event round-trips; an unmarked one has no edge key; a body without the
key decodes unmarked; an older app's fields decode from a marked one.
The tracker: the panel is read once a second while a menu stays open
and key ups come every 50 ms (`panelReadWhileWoken`); a key typed as
text asks for a key up's reads. Review 3, with the review's scenario
(`gapRig`: press (1050, 600) on the open context menu, drag to the gap
at (1200, 350)): the drag is dropped, and the release there
(`menuPressReleasedOff`), past the edge (`menuPressReleasedPastEdge`)
or by stop and releaseHeld (`menuPressForcedRelease`) goes up on the
document beside the menu, not on an item; with nothing of the app
beside it, on the first point under no menu (`menuPressNothingBeside`);
with another document of the app at the first point tried, on the
shared window further round (`menuPressPrefersShared`); after the
picture shrank under the held item, a release past the edge, or one
after a drag dropped in the gap, beside the menu, not at the press
(`menuPressAfterRemap`);
with menus all around, at the pointer (`menuPressSurrounded`); released
on its item, there (`menuPressReleasedOn`). A release decided while
stop waits for a window read is dropped and stop posts its up
(`releaseDuringStop`). With the clock moving by each sleep, the read
that first finds a menu a second after the last ask doesn't ask
(`noPanelReadOnMenu`), nor a press's reads two seconds after it
(`followUpPanelReads`). The session: an open menu widens the picture
and a click on it past the window lands; one in an uncovered corner is
dropped; window frames of the old and new crop keep their mappings while
the capture changes. `SharePictureTests`: frames told by size, after two
quick changes too, and after a change and back before a frame came
(`changedBackInFlight`); whether a panel shows.

## Owner check

1. Share a small TextEdit window. Right-click near its bottom-right
   corner: the whole menu shows in the pane within a moment; click an
   item in the part past the window's edge: it runs.
2. Hover a submenu (Font, Spelling): it shows and works.
3. Right-press, drag onto an item, release: it runs.
4. Format › Text › Show Ruler, then each of the ruler's pop-ups: the
   whole list shows and works. Type the start of a word and press
   Option-Esc: the completion list shows whole. (Show Fonts opens the
   Fonts panel, another window, not a list.)
5. After the menu closes, the picture is the window's size again.
6. ⌘O, then the Open panel's location pop-up: the list shows whole; the
   panel shifts while it is open and returns when it closes. TextEdit
   is sandboxed: its panel's menus are drawn by the panel service and
   may not show (CAS-89's step 11 caveat). If so, note it, press Esc,
   and repeat in a non-sandboxed app's Open panel (Xcode: ⌘O, its
   location pop-up).
7. Click in the pane's black area beside an open menu: nothing happens.
8. Export as PDF: press the Where pop-up and drag to an item below the
   sheet's edge, then release: that item is chosen (same caveat as 6).
9. Right-press in the window, drag over the menu's items, then off it
   into the pane's black area (also into the gap beside a submenu),
   release: nothing runs; the menu closes, or stays open with nothing
   chosen (press Esc).
10. Right-press near the window's bottom-right corner and hold until the
    whole menu shows (the picture grows), then release without moving:
    nothing runs, and the menu stays open (press Esc).
11. At the Mac, open a second document away from the shared one and
    right-click in it: the pane neither grows nor shows that menu.
12. Hover a toolbar button or ruler control until its tooltip shows:
    the picture's size doesn't change.
13. A combo box's list (a text field with a ▾ button): the whole list
    shows and works, or, if it shows only within the picture, note it
    (known limit).
14. With a second display beside the main one, move the window near
    the edge toward it and right-click so the menu reaches onto the
    other display: the menu is cut at the display's edge, and works.
15. Right-press, drag onto a submenu's parent (Font), then into the
    submenu, and release on an item: it runs.
16. Hold a menu open for 10 s: note Sashwire's and replayd's CPU in
    Activity Monitor, then again with no menu open.
17. With Full Keyboard Access on (System Settings › Keyboard ›
    Keyboard navigation), Tab to a pop-up button and press Space: its
    list shows whole within about a quarter of a second.
18. Size the shared window so a right-click in it opens the menu over
    the window, the menu's right edge at the window's right edge, while
    Font's submenu reaches past it. Right-press, drag onto an item, then
    quickly straight into the pane's black gap beside Font, release:
    nothing runs. Only with the edges meeting and a quick drag does this
    tell the fix apart; otherwise it is a smoke check, and the unit test
    `releaseAfterDragOverMenu` carries the fix.
19. Right-click near the window's right edge so the menu reaches past
    it and forms the picture's right edge. Drag over its items, then
    past the picture's right edge beside the menu, release: nothing
    runs. Then select text by dragging past the picture's bottom or
    right edge: the selection extends (the document scrolls) and ends
    where it was when released.
20. Right-press, drag onto a menu item and hold the button; in the
    terminal press Ctrl-] then q (or end the CLI from another SSH
    session): nothing runs (the menu closes, or stays open with nothing
    chosen: press Esc).
21. Open a second TextEdit document beside or below the shared one.
    Right-click near the shared window's corner facing it, so the
    grown picture covers part of the second document: that part shows
    black, and a click there does nothing.
22. Right-click quickly (press and release) near the window's right edge
    so the menu reaches past it, and stays open.
    Press an item, drag into the pane's black area beside the menu,
    release: nothing runs. Again, dragging past the picture's edge
    instead, and again holding the item while you press Ctrl-] then q:
    nothing runs.
