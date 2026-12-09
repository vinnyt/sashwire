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

- While the app has one or more menus open, the picture widens to the
  window (with its sheets, if any) and the open menus, submenus
  included, and shrinks back when they close. Other windows of the app
  stay out of it, other apps' windows never show, and where no included
  window lies the picture shows nothing. It still fits the pane.
- A menu shows within a fraction of a second.
- A click lands only on the window, its sheet or panel, or an open menu
  of the app. Right-press, drag onto an item, release: the item runs.
- Nothing moves on the Mac.

## Design

- **What counts** (`OpenMenus`, pure). A window of the app at a level
  from `kCGPopUpMenuWindowLevel` (101) up to, not including,
  `kCGHelpWindowLevel` (200), among the app's on-screen windows that
  the tracker reads with the shared window each time
  (`WindowSnapshot.appWindows`: ScreenCaptureKit's on-screen
  `SCShareableContent`, through `SCWindowReader` behind
  `WindowFrameReading`; tests use `FakeReader`). No new read and no new
  seam: the tracker already made this read for the window and its
  displays. The SDK headers name 101 as AppKit's
  `NSPopUpMenuWindowLevel`, where `NSMenu` draws context menus, pop-up
  and combo buttons' lists and submenus. They name no level for a combo
  box's list or a completion list; the range takes one drawn at 101 or
  at the overlay level (102). Tooltips (help level, 200), drag images
  (500) and status items (25) don't count. A menu counts for the
  picture when the display showing most of it is the window's, and it
  reaches past the window and its sheets (or past the panel) by more
  than 1 pt. The first design read the window server's list of windows
  over the shared one, as a press then did; CAS-89's review 3 replaced
  that read with the window server's hit test, so this one moved here.
- **Reads** (`CaptureTracker`). A posted button press or release, of any
  button, asks for reads about 30, 100 and 250 ms later (waits of 30,
  70 and 150 ms): menus open on a press, and close or open a panel on a
  release (`TrackerWakeup.posted`). This replaces CAS-89's immediate
  read after a release; a posted key up still wakes the tracker at
  once, as a key acts on its down. A plain wake (a key up, a resize)
  between follow-ups reads at once and leaves the follow-ups to come.
  While a read finds a menu open the next comes after 100 ms, otherwise
  after a second. While a menu stays open from one read to the next, a
  read doesn't ask the app for its panel or sheet: that is as the last
  read found it, the app tracking its menu, so the fast reads never
  wait for an app's Accessibility. Each still reads ScreenCaptureKit's
  list and the pane; how long that list takes wasn't timed here, and
  the owner's check covers how soon a menu shows.
- **The window's picture.** The crop covers the window, its sheets and
  the menus that count, cut to the window's display, fitted to the pane.
  Every other window of the app below the main menu's level reaching
  past them is left out (`exceptingWindows`), as for a sheet. CAS-89's
  order holds: a filter that hides windows goes on before the crop
  grows, one that shows them after it shrinks.
- **The panel's picture** (CAS-89's dim and centre). The panel's menus
  already show, cut at the panel's edge. Now a menu reaching past the
  panel grows the captured part to the panel and the menu, and that is
  centred as a whole on the canvas, which grows if it must. So the
  panel shifts by half the overhang while the menu is open, and the
  part the two don't cover shows black over the backdrop, as the
  panel's rounded corners do.
- **Which mapping a frame has.** Input maps onto the last picture sent
  (CAS-89). Menus change the crop often, so the window's picture now
  learns the new configuration before the capture changes, as the
  panel's did, and a frame of the new one is never sent as the old
  one's. Until a frame of the new one comes, a window frame of the old
  one's output size, and not the new one's, is in flight from before
  and keeps the old mapping (`SharePicture`). Leaving the panel picture
  keeps CAS-89's order: the window's picture follows after the capture.
- **Input.** A press or scroll is decided as in CAS-89, unchanged here:
  the window server's hit test, the frame, Accessibility's walk for
  another window of the app (a menu of the app passes), the hit read
  again, all within the event's 300 ms deadline. A drag or release on
  the part of the window its press landed on is posted there, asking
  nothing. One off it is decided the same way at its own point, by the
  same code (`InputInjector.pressArea(at:)`, called from `landing` for
  a press and `strayArea` for a drag or release), and posted at its
  point when a press there may land now: a menu that opened on the
  press, the window, a sheet or the panel. Otherwise it is kept on the
  pressed part, as before, so a drag-and-drop never drops onto another
  app or the desktop: when nothing there may take a press, when the
  picture's mapping moves its point while it is decided, or when the
  decision ends past its deadline (300 ms from when the injector takes
  it up, where a press's first focus check starts). It is never
  dropped. A release whose press was posted always goes
  up, so each posted down has its up; a share stopped or input
  released meanwhile has posted the up already (`releaseAll`), and the
  late release then posts nothing. This also lets a drag go from the
  window into its sheet and back, which CAS-89 stopped at the edge.

## Known limits

- A combo box or completion list drawn below the pop-up menu level
  shows where it lies inside the picture and takes clicks, but doesn't
  grow it.
- A window of the app at a menu's level that isn't a menu (an overlay,
  or one drawn fully transparent: ScreenCaptureKit gives no alpha)
  counts as one and grows the picture.
- While a menu stays open, a panel or sheet taking the focus is followed
  once the menu closes.
- The app's main menu opened at the Mac also widens the picture, up to
  the menu bar.
- A closing menu fades for a moment; the picture shrinks once it's gone.
- A menu reaching onto another display is cut at the window's display's
  edge; one mostly on another display doesn't widen the picture.
- A drag off its press's part asks the window server on each event, and
  over a menu Accessibility too: an app slow to answer slows the drag,
  each event at most its 300 ms deadline, after which it is kept on the
  pressed part. A release decided that late doesn't pick the item;
  click it instead.
- A release over the picture's empty part is kept on the part of the
  window it was pressed on, at the nearest point. With a submenu open
  beside its menu, that point can lie on the menu, and the item there
  runs. Release on the menu, or press Esc, to be sure.
- Two configurations with the same output size can't be told apart: a
  frame in flight of the old one, as the crop moves without changing
  size, is mapped with the new one.

## Tests

`OpenMenusTests` (pop-up and overlay levels count; help, status and
drag levels and the main menu's don't). The tracking suites: a menu past
the window's bottom-right widens the picture, and closing it returns
the window's; a submenu widens it further; another window of the app
reaching past is left out; a menu inside the window or on another
display changes nothing; a panel's menu past the panel grows the
composite. The tracker suites: a menu found among the app's windows
widens the picture and its closing narrows it; reads every 100 ms only
while a menu is open; no panel read while one stays open; reads at 30,
100 and 250 ms after a posted press, never slower than 100 ms with a
menu open; a plain wake between them reads at once and keeps them.
`TrackerWakeupTests`: a posted button press or release asks for those
reads, a key up for one at once, anything else for none. The injector:
press the Where pop-up in Export as PDF, drag to its item below the
sheet's edge, release: the drag and release post at the item (CAS-89
review 3, Minor 1); right-press, drag onto a context menu item past the
window, release: the same. A release past the window where no window
may take it stays on the window; a drag or release whose decision ends
past its deadline is kept, never dropped; a drag on its press's part
asks nothing, one off it asks the window server once and Accessibility
for the menu. The session: an open menu widens the picture and a click
on it past the window lands; one in an uncovered corner is dropped;
window frames of the old and new crop keep their mappings while the
capture changes. `SharePictureTests` (frames told by size; whether a
panel shows).

## Owner check

1. Share a small TextEdit window. Right-click near its bottom-right
   corner: the whole menu shows in the pane within a moment; click an
   item in the part past the window's edge: it runs.
2. Hover a submenu (Font, Spelling): it shows and works.
3. Right-press, drag onto an item, release: it runs.
4. A pop-up button (Format › Font › Show Fonts; a Save panel's format
   pop-up): the whole list shows and works. Type in a Save panel's name
   field until it offers completions: the list shows whole.
5. After the menu closes, the picture is the window's size again.
6. ⌘O, then the Open panel's location pop-up: the list shows whole; the
   panel shifts while it is open and returns when it closes.
7. Click in the pane's black area beside an open menu: nothing happens.
8. Export as PDF: press the Where pop-up and drag to an item below the
   sheet's edge, then release: that item is chosen.
9. Right-press in the window, drag off the menu into the pane's black
   area, release: the menu closes and nothing runs.
