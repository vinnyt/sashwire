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

- **What counts** (`OpenMenus`, pure). A window of the app in the window
  server's list of the windows over the shared one (`stack(over:)`, the
  read a press makes: about 0.5 ms, no Accessibility), at a level from
  `kCGPopUpMenuWindowLevel` (101) up to below `kCGHelpWindowLevel` (200),
  not drawn fully transparent. The SDK headers name 101 as AppKit's
  `NSPopUpMenuWindowLevel`, where `NSMenu` draws context menus, pop-up
  and combo buttons' lists and submenus. They name no level for a combo
  box's list or a completion list; the range takes one drawn at 101 or
  at the overlay level (102). Tooltips (help level, 200), drag images
  (500) and status items (25) don't count. A menu counts for the picture
  when the display showing most of it is the window's, and it reaches
  past the window and its sheets (or past the panel) by more than 1 pt.
- **Reads** (`CaptureTracker`). The tracker reads the list with each
  snapshot. A posted button press or release, of any button, asks for
  reads about 30, 100 and 250 ms later (waits of 30, 70 and 150 ms):
  menus open on a press, and close or open a panel on a release. While
  a read finds a menu open the next comes after 100 ms, otherwise after
  a second. While a menu stays open from one read to the next, a read
  takes only the list and the pane: the window, the displays, the app's
  windows and the panel or sheet are as the last full read found them.
  The app is tracking its menu, so they don't change meanwhile, and the
  fast reads never wait for ScreenCaptureKit or an app's Accessibility.
  This replaces CAS-89's immediate read after a release.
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
  (CAS-89). Menus change the crop often, so between window pictures the
  picture now learns the new configuration before the capture changes,
  and each window frame is sent with the configuration whose output size
  it has: the new one, else the one before. A frame still in flight from
  the old crop keeps the old mapping; a new one gets the new. Changes to
  and from the panel picture keep CAS-89's order.
- **Input.** A press or scroll is checked as in CAS-89: its topmost
  window must be the shared window, a matched sheet or panel, or a menu
  of the app. A drag or release on the part of the window its press
  landed on is posted there, reading nothing. One off it reads the list,
  once, and is posted at its point when the topmost window there may
  take a press now (a menu that opened after the press, the window, a
  sheet); otherwise it is kept on the pressed part, as before.

## Known limits

- A combo box or completion list drawn below the pop-up menu level
  shows where it lies inside the picture and takes clicks, but doesn't
  grow it.
- While a menu stays open, a window the app moves, opens or closes, or a
  panel or sheet taking the focus, is followed once the menu closes.
- The app's main menu opened at the Mac also widens the picture, up to
  the menu bar.
- A closing menu fades for a moment; the picture shrinks once it's gone.
- A menu reaching onto another display is cut at the window's display's
  edge; one mostly on another display doesn't widen the picture.

## Tests

A menu past the window's bottom-right widens the picture, and closing it
returns the window's; a submenu widens it further; pop-up and overlay
levels count, help, status and drag levels don't; another app's menu
never counts; another window of the app reaching past is left out; a
menu inside the window changes nothing; a panel's menu past the panel
grows the composite. A posted press or release wakes the tracker for
reads at 30, 100 and 250 ms; the 100 ms rate runs only while a menu is
open; a fast read reads neither the window nor the panel. A click on a
menu item past the window posts at its point; one in an uncovered corner
is dropped; right-press, drag into the menu, release posts the release
at the item. Window frames of the old and new crop keep their mappings.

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
