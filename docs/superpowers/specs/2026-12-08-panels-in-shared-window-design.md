# Panels and sheets in a shared window

Date: 2026-12-08, revised 2026-12-09 after reviews 1 to 4 and the
owner's choice of picture for panels. Ticket: CAS-89. Short design;
behaviour approved by the owner.

## Why

Shared TextEdit, macOS 26: ⌘O opens an Open panel owned by TextEdit
itself, so the app-filtered capture already has its pixels, but the
picture is cropped to the document window and cuts the panel off. Clicks
and keys never reach the panel, nor an Export as PDF sheet: input passes
only when the shared window is the app's focused window, so focus on a
panel or sheet drops it silently, and the raise that follows brings the
document window up over the panel.

## Behaviour

The owner's rule, as given: "Other windows of the same app are never
shown or take input", and other apps never take input. Where this
design still falls short of it is listed under Known limits.

- While the shared app's **Open or Save panel** has the app's focus, the
  picture keeps the document window's size. The document is shown dimmed
  and lightly blurred as a backdrop, with the panel drawn centred on top.
  A panel larger than the window grows the picture to fit it. The
  panel's menus, pop-up lists and completion lists show on it, whole
  (CAS-110 grows the picture for one reaching past the panel). A click
  or scroll on the panel or one of its
  menus goes there; one anywhere else is dropped silently. Keys go to
  the panel. Nothing moves on the Mac. When the panel closes, the
  picture is the window again.
- A **sheet of the shared window** (Export as PDF, Save), and a sheet on
  that sheet or on the panel (Save As over an existing name: "Replace?"),
  widens the picture to cover the window and the sheets. Another window
  of the app reaching past the window and its sheets is left out. A
  click or scroll goes to the window, a sheet, a popover of them or
  any menu of the app, where the window server would send it; anywhere
  else it is dropped.
- **Other windows of the app** (another document, an inspector, the
  Fonts panel, an About panel, an alert for another document) and
  **other apps' windows** take no click, scroll or key.
- Out of scope: windows of other processes (Print, Share, Quick Look).

## Approaches for the panel's picture

1. **Union crop.** Crop to the window and the panel together. The first
   build did this. The panel can sit far from the window, so the picture
   grows, the document shrinks in it, and the bounding box takes in
   other windows of the app and empty corners that need leaving out.
2. **Panel alone.** Simple, but the picture jumps to the panel's size
   and the document's context is lost.
3. **Dim and centre.** Keep the document's size, show the document as a
   dimmed, blurred backdrop, and draw the panel centred on it at the
   picture's scale.

The owner chose 3 for Open and Save panels. Sheets keep the union crop:
a sheet hangs from its window, so the union stays close to the window.

## Design

- **What counts** (`PanelMatching`, pure, in SashwireAppCore). Only the
  app's focused window can join the picture. It is
  - an Open or Save panel: role `AXWindow` and `AXIdentifier`
    `open-panel` or `save-panel`; or
  - a sheet: role `AXSheet` whose `AXParent` is the shared window, or a
    sheet or panel that matches, up to 3 windows in a chain.

  The window must also be one of the app's on-screen windows in the
  window server's list, by number where Accessibility gives one
  (`_AXUIElementGetWindow`, as for the shared window), else frame within
  1 pt, and the display showing most of it must be the one showing most
  of the shared window. The match carries each window's frame and
  number.
- **The identifier.** The SDK headers name none for the panels. A probe
  in a scratch app read `accessibilityIdentifier` `open-panel` and
  `save-panel`, role `AXWindow`, subrole `AXStandardWindow` (not
  `AXDialog`). Both strings are in AppKit, next to `NSOpenPanel.m` and
  the open and save panel service. Not checked: the panel a sandboxed
  app shows from that service, read across processes, which is
  TextEdit's case; the owner's check confirms it.
- **The focus decision** (`PanelMatching.focus`, pure, over the
  `FocusReads` seam). It reads the frontmost app, the shared window and
  the focused window, then the focused window's frame and title once. If
  that is the shared window it stops there. Only a window that isn't
  reads its role and identifier, then its parents for a sheet, and only
  a candidate reads the window list and the displays. It answers a
  `FocusReport`: the state, and the matched panel or sheets. A press's
  checks run on one serial queue, the tracker's reads on another, so a
  slow app answering the tracker never holds up a press's check.
- **Sheets: the picture.** The tracker reads the match with each
  snapshot, about once a second. `CaptureGeometry` widens the crop to the
  window and the sheets, cut to the window's display. While it is
  widened, the capture leaves out every other window of the app below
  the main menu's level (24) that reaches outside the window's and the
  sheets' frames by more than 1 pt: `SCContentFilter` with
  `exceptingWindows`, applied with `updateContentFilter`. One lying
  wholly inside them stays, as did menus, pop-ups and tooltips; since
  CAS-110 one at any level reaching past them is left out, but the
  menus from the window, which widen the crop instead. A filter
  that hides windows goes on before the crop widens; one that shows
  them again after the crop narrows, so no frame shows them. Exclusion
  over blacking out pixels: it fits the tracker's config and apply
  path, costs nothing per frame, and needs no mask kept in step with
  frames in flight.
- **Panels: the picture.** The owner's calls, as built:
  1. Backdrop: the window's last frame, scaled to fill the picture,
     blurred (Gaussian, σ 8 px) and dimmed (30% kept in linear light)
     once, with Core Image (`CoreImageBackdrops` behind `BackdropMaking`;
     its context is made with the first backdrop). It is kept while the
     panel is up, and made again only if the picture changes size.
  2. Panel pixels: the app's capture, cropped to the panel's windows,
     with every other window of the app below the main menu's level left
     out by number (`exceptingWindows`), and since CAS-110 any above it
     reaching past the panel, but the menus from the panel. The panel's
     windows are found in ScreenCaptureKit's list by the numbers
     Accessibility gave, else by frame. The panel's menus, pop-up lists
     and completion lists (menu level and above) appear at once; one
     reaching past the panel's frame widens the crop to hold it
     (CAS-110), and the backdrop beyond the crop maps no press. A window
     gone by the time the filter is applied is simply not left out: the
     filter never comes up empty.
  3. Picture: the window's size, grown on either side to fit the panel
     at 1:1; fitted to the pane as before. The panel is captured at the
     picture's scale and drawn centred (`SharePicture`):

     ```
     ┌──────────── document's size ────────────┐
     │  dimmed, blurred document               │
     │        ┌───── panel ─────┐              │
     │        │ (left, top)     │              │
     │        └─────────────────┘              │
     └─────────────────────────────────────────┘
     ```

  4. Input: a press on the panel's place in the picture maps to the
     panel's real position: its frame's origin plus the offset, through
     the same point-to-pixel scale. Anywhere else maps nowhere and is
     dropped before any focus check. While the panel has the app's
     focus, the document isn't raised over it.
  5. macOS calls stay behind seams (`CaptureStream`, `BackdropMaking`,
     `FocusReads`, `WindowFocusing`). The geometry, the drawing and the
     click mapping are pure AppCore code.

  The picture switches to the panel before the capture changes, and back
  to the window after it, so no frame of the change is sent. Frames not
  of the panel's size are dropped meanwhile. Input follows the pictures
  sent, not the capture: each carries its configuration, and the
  injector maps input by the last one sent. The terminal shows it a
  moment later, so a click on the document's picture before the panel's
  first picture is sent still maps onto the document, but one made in
  the moment after maps by the panel's (Known limits).
- **Input: where a press may land** (`FocusReport.pressArea`). Once the
  focus check passes, a button press or scroll asks the window server
  which window it would land on:
  `NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`, "the
  frontmost window that would be hit by a mouse-down" there, then that
  window's number, frame, owner and level. This hit test passes through
  windows that let presses through and a fixed-size window's
  transparent corners; a resizable window's corners and a band about
  4 pt outside its edges are its resize area and give that window.
  Probed on this Mac: the Dock's bar gives the Dock's full-display
  window, a status item Control Center's, the rest of the Dock's and the
  screenshot tool's full-display windows are passed through, 2 pt inside
  a fixed-size window's rounded corner gives the window beneath, and the
  pointer's spot the window under the pointer (review 4 probed the
  resize areas). The press goes on only if that window is:
  - the shared window, unless the picture shows the panel (only a
    backdrop there);
  - the panel or a sheet matched with it, by number, else by frame,
    resize area included; or
  - another window of the app that the picture shows (not left out by
    the capture's filter) and whose frame holds the point (outside it,
    the press would resize that window), where Accessibility's hit test
    (`AXUIElementCopyElementAtPosition` on the system-wide element)
    finds an element of the shared app (`AXUIElementGetPid`) that,
    walked up its parents (`ElementHit`, at most 24), is in a menu
    (`AXMenu`) in a window at the pop-up menu level (101,
    `kCGPopUpMenuWindowLevel`) or above, or whose window or sheet is one
    of the above by number. A popover's parent is the view it points
    from (probed: `AXButton` → `AXPopover` → `AXButton` → `AXWindow`),
    so a popover of the window, a sheet or the panel takes the press;
    another document, the Fonts panel or an always-on-top window of the
    app doesn't. Any menu of the app takes it (probed: `AXMenuItem` →
    `AXMenu`); AppKit draws menus at 101. Web content reports an element
    with ARIA role "menu" as `AXMenu` too, so one in a window below 101,
    such as another Safari window, takes no press (CAS-110 review 1,
    Minor 7). The window server is then asked again, and must give the
    same window: a popover can close while the app answers.

  Another app's window takes no press, at any level: the visible Dock,
  a status item, a banner, another app's menu (101).

  Why the window server answers first, not Accessibility alone (review
  3's fix B): Accessibility's hit test finds the same window, then asks
  its app. Alone it would message the app on every press, walk up to
  24 parents, take no press in an app with little
  Accessibility (a game), and could refuse content another process
  draws inside the app's window, such as a sandboxed app's Open panel
  (the open and save panel service draws it) or web content, if its
  elements answer as that process (not checked here). The window
  server's answer needs no app, so Accessibility is asked only for the
  app's other windows.

  Cost: a press on the shared window, a sheet or the panel makes one
  window server hit, on the main actor as AppKit asks, and reads one
  window list entry: about 0.1 ms here, unless the main actor is held
  (a password prompt holds it), and no message to the app. A
  press on another window of the app adds Accessibility's hit test and
  the walk: a role and a parent per element, then the window's frame,
  title and number, each waiting at most `messagingTimeout` (0.2 s); an
  app that doesn't answer drops the press. The press's 300 ms deadline,
  counted from its first focus check, covers the hit test too: a press
  whose hit ends past it is dropped, never posted past its deadline.
  Keys, moves, and drags and releases on the window their press landed
  on ask nothing; one off it is decided as a press (CAS-110).

  A button's drags and release are kept on the window it was pressed on
  (to the frame's last whole point; for a sheet or panel, inside a
  26 pt arc at its corners, about macOS 26's, as nothing reports the
  radius), so a drag can't drop onto another app or the desktop; since
  CAS-110, one off it goes where a press may land now, such as onto a
  menu the press opened, if decided within its deadline; otherwise a
  drag is kept only where a press would land on the pressed part, and
  a release goes up where the pointer last went, or at the press after
  a drag onto a menu. Keys aren't
  hit-tested. A matched panel or sheet focused in an app that
  isn't frontmost is the state `panelBehind`: the injector then only
  makes the app frontmost (`activate`) instead of raising the shared
  window over the panel. A posted button release or key up wakes the
  tracker: a button acts on its release and a key (⌘O, Esc, Return) on
  its down, so a panel or sheet opened or closed is followed at once
  when the app has acted by the read. Since CAS-110 a posted button
  press or release has it read about 30, 100 and 250 ms later instead;
  a key up still wakes it at once, and has it read again 250 ms later.

## Deviation from the first plan

Sheets are found as the focused `AXSheet` whose parent chain reaches the
shared window, not by listing the shared window's children each second:
one read instead of listing every window and its children. So a sheet,
like a panel, joins the picture while it has the app's focus.

## Known limits

Against "never shown":

- In the plain picture, another window of the app lying over the shared
  window shows, as before CAS-89: the capture is the app's windows,
  cropped to the window. In a widened picture, so does one lying wholly
  inside the window's and the sheets' frames. Neither takes a press.
- A window the app opens over a widened crop or over the panel's place
  shows until the tracker's next read, up to about a second.
- In the panel picture, a window of the app at the menu's level or above
  that isn't a menu, such as an always-on-top or picture-in-picture
  window, shows over the panel (since CAS-110, only where it lies
  wholly within it). It takes no press.
- The backdrop is the window's last frame. When the tracker finds the
  panel up to a second late, that frame can hold the panel, so a
  blurred ghost of it shows in the backdrop.
- Windows are captured as rectangles: where nothing of the app lies
  behind, their rounded corners show black. A resizable window's corner
  (the document's, the Open panel's) is its resize area: a click there
  does nothing, and a drag from it inward shrinks the window (drags are
  kept on the window, or since CAS-110 go only where a press may land,
  so it can't grow into the picture's empty part). So does a press
  within about 4 pt outside the document's or a sheet's edge in the
  widened picture. A fixed-size window's corner passes the press
  through, and it is dropped.

Against "never take input":

- The hit is read before the press is posted, within its 300 ms
  deadline: a window that appears over the point in between takes the
  press. The focus check likewise runs before a key is posted.
- Any menu of the app (a window at the pop-up menu level) takes
  presses, one opened for another document included, if the picture
  shows it: since CAS-110, one that doesn't touch the shared window,
  its sheets or the panel is left out of the picture and takes none.
- In a sandboxed app's Open panel, the location pop-up and a right-click
  open menus the open and save panel service draws: they don't show and
  take no press, but take keys (letters, arrows, Return) until Esc or a
  click on the panel closes them.
- Pointer moves aren't checked: a move over the visible Dock or over
  another app's window covering the shared window gives it hover
  effects (the Dock's magnification, a tooltip).
- A drag's release on the window it was pressed on isn't hit-tested: a
  drag-and-drop released where another app's floating window covers
  the pressed window drops onto it.
- Input maps by the last picture sent, which the terminal shows a moment
  later: a click made in that moment on the previous picture maps by the
  new one, as across a panel opening or closing.

Presses dropped though the picture shows something there:

- A child window of the app that Accessibility doesn't report inside a
  popover or menu of the shared window, the panel or a sheet, such as a
  completion list some apps draw as a window of its own, takes no press.
- A popover or menu of an app whose Accessibility doesn't answer within
  0.2 s, or whose hit test runs past the press's 300 ms deadline, takes
  no press; nor does a popover on a macOS without
  `_AXUIElementGetWindow`, which gives no window numbers.
- Where another app's window (the Dock's bar, a Stickies note) or a
  window left out of the picture covers the document or the panel on
  the Mac, the pane shows the document or panel, but a press there is
  dropped.
- A press within about 4 pt outside the edge of a window of the app or
  of another app lying over the document (the Fonts panel, another
  document) is dropped, though the pane shows the document there: the
  band is that window's resize area.
- A menu in another window of the app below the pop-up menu level,
  such as an ARIA menu in a popover's web content, or a menu an app
  draws as a window of its own at a lower level, takes no press.
- A popover of the panel, or of a sheet reaching past the widened crop,
  is left out of the picture from the tracker's next read, and from
  then takes no press.
- A drag stays on the window it was pressed on, unless it goes where a
  press may land (CAS-110): from the document into its sheet, or into a
  pop-up menu reaching past the sheet, it goes on; onto anything else it
  stops at the edge, or, where a menu covers the edge, where it was. A
  drag into the outer part of a corner less round than 26 pt is pulled
  in slightly.

Matching:

- A panel or sheet joins the picture, and leaves it, up to about a second
  late, unless the reads a posted button release, key up or key typed
  as text brings (CAS-110) come after the app acted. A press's reads,
  and reads while a menu is open, don't ask for the panel or sheet
  until a second has passed since such reads began and since it was
  last asked for.
- An app that gives its panel its own Accessibility identifier, or a
  macOS that changes AppKit's, isn't matched: its panel stays out and
  the press is dropped.
- A chain of more than 3 sheets and panels isn't matched.

## Tests

`PanelMatchingTests` and `PanelMatchingFocusTests` (what counts, by
number or frame, and the reads a decision makes); `FocusReportTests`
(where a press lands: each case in the list above, other apps at levels
0 to 1000, a menu found below the pop-up menu level, a press in a resize
band outside a window's frame, and that Accessibility is asked only for
the app's other windows holding the point); `ElementHitTests` (the walk,
its 24-element bound, another app's element reading nothing); the
injector's panel suites (drags kept on the pressed window; one window
server read per press or scroll, two where Accessibility is asked, none
for keys, one per release off the pressed window and two per drag there
that nothing may take (CAS-110); a
press dropped when the window there changes while Accessibility is
asked, or when its focus check and hit test end past the deadline
counted from the first check); the capture and tracker suites (the
widened crop, what the filters leave out, the panel centred on the
window's size, the backdrop made once); `ShareGeometryTests` (the
panel's place, the windows left out followed with each picture); and the
session suites (input mapped by the picture sent, frames during a
capture change, the tracker woken by a posted key up, and by a posted
press or release for reads soon after: CAS-110). Not unit-tested: the
macOS adapters (`ServerWindow`, `AXWindowFocus`), which the probes and
the owner's check cover.

## Owner check

1. Before merge, at the Mac: Accessibility Inspector on TextEdit's Open
   panel shows Role `AXWindow` and Identifier `open-panel`.
2. Share TextEdit. Click, double-click, drag-select past the bottom
   edge, scroll; click the title bar and the toolbar. With Finder
   frontmost, click the document in the pane: TextEdit comes forward
   and the first click lands.
3. Right-click the document in the pane: the context menu shows, and
   an item works.
4. A Stickies note with Float on Top over the document: click it in the
   pane. Nothing happens, and Stickies doesn't come forward.
5. Each of these, then a click on its spot in the pane: nothing happens.
   The document's bottom under the visible Dock, on a Dock icon's spot;
   `osascript -e 'display notification "x"'` with the document under
   the top right, on the banner; Control Center open over the document,
   under it.
6. Click a black corner of the document picture: nothing happens. Drag
   from it inward: the document shrinks.
7. Share Calendar, open an event's popover, click inside it: the click
   lands.
8. With a second display above the main one, or offset from it
   vertically (only y is flipped): click and drag in the document, and
   in the Open panel.
9. ⌘O: the panel shows centred over the dimmed, blurred document. Click
   a file in it, scroll its list, type to search, then Esc: the picture
   is the document again at once.
10. With the panel up, click the dimmed area, then a black corner of the
    panel: nothing happens on the Mac. Drag from the corner inward: the
    panel shrinks.
11. With the panel up, click its location pop-up, then right-click a
    file: each menu shows whole in the pane (CAS-110 grows the picture
    if it reaches past the panel), and choosing an item works. If a menu
    doesn't show, note it (it may be the panel service's), press Esc
    before typing, and note whether letters or Return choose items in
    the hidden menu.
12. Drag the Open panel at the Mac: the pane re-centres it within about
    a second, and a click on a file still lands on it.
13. With the panel up, click Finder at the Mac, then a file in the pane:
    TextEdit comes forward and the document isn't raised over the panel.
14. Open a second TextEdit document at the Mac, overlapping the shared
    one and the area below it. Before ⌘O it shows in the pane where it
    overlaps (as before CAS-89). Click on it there: the shared document
    comes forward over it and takes the click. Bring the second one
    forward again, then ⌘O, then Export as PDF: it never shows in the
    pane outside the document, and a click where it would be does
    nothing.
15. ⌘T opens the Fonts panel: place it partly over the document and
    partly outside. Click and drag within 3 pt outside the Fonts panel's
    edge, over the document: nothing happens; the Fonts panel neither
    resizes nor comes forward. Export as PDF, then click in the pane
    where the Fonts panel floats: nothing reaches it. Cancel, ⌘O, and
    the same.
16. Export as PDF: click the name field and type; drag across the sheet
    past its edge into the picture's empty part: the drag stops at the
    sheet's edge (over the document or a menu it goes on: CAS-110).
    Press on the Where pop-up, drag to an item below the sheet's edge,
    release: that item is chosen (CAS-110).
17. TextEdit › About TextEdit at the Mac: a key typed in the pane brings
    the document forward and goes to it, and a click where the About
    panel lies over the document does nothing.
18. Save As over an existing throwaway file: the "Replace?" alert shows
    on the Save sheet or panel, and a click on Replace works.
