# Refuse everything until setup is finished

Date: 2026-12-03. Ticket: CAS-65. This replaces the view-only fallback in
the slice 2 design ("Input refused: keys and clicks are ignored, viewing
goes on") and widens the launch-only `setupNeeded` rule from the picker
design (Task 4b) to every request.

## Why

The owner's calls, made during slice 2 testing:

- "unless it fully works we shouldn't let the user use it"
- "if the person runs the cli tool it needs to tell them things are not
  set up properly and you need to complete setup first"

## Behaviour

- **Setup is finished** when Screen Recording and Accessibility are both
  granted, as `AppSession.missingSetup()` already decides for launches.
  Remote Login needs no check: a request only arrives over SSH.
- **Until then, every request that serves windows is refused.** That
  means the window list, `show`, the installed-app list and `launch`.
  Each gets `SessionReplies.setupNeeded`, code `.permissionMissing`, with
  this text:

  > Casement isn't set up on this Mac yet. Finish setup at the Mac first
  > (Casement menu › Set Up Casement…), then try again.

  The menu item's name comes from `MenuText.setUpTitle`. The old text
  said the setup window "is open there", which stops being true once the
  person closes it. The menu item is always there.
- **Order of refusals:** the remote viewing switch first, for `show` and
  `launch` as today, then setup.
- **The setup window comes forward** once per run of refusals, as it
  does now: each refusal notes the first missing permission (Screen
  Recording before Accessibility) through the existing throttle.
- **Input while setup is unfinished** means a permission was turned off
  during a share. The app releases everything the share holds, stops
  the share and replies `setupNeeded`. Viewing does not go on.
- **The CLI** (part 2):
  - After the first frame, a `.permissionMissing` reply opens the picker
    with the app's message in the header. There is no window to go back
    to, so Esc there quits.
  - This also covers the hint's list being refused, so the window stops
    within 3 s of a permission being turned off, even when nobody types.
  - The picker shows the message and keeps asking every 2 s. Once setup
    is finished, the list appears by itself.
  - The header notice ends at the picker's first list answer. While setup
    is unfinished that answer is a refusal, whose message is drawn
    wrapped in the rows the list leaves, after Launch…, so the menu item
    it names shows whenever the terminal has the rows (fix wave, after
    the final review). A short terminal keeps the header, the filter and
    Launch… first; the message's last row then ends with "…".
  - The launch list, refused for setup, asks again every 2 s too, and
    lists the apps once they come.
  - One-shot commands print the message and exit 1, as they do for any
    refusal.
  - The title-row refusal notice (`ShownWindow.notice`) goes, because
    nothing sends it any more.
- **Setup window:** the Accessibility step's message becomes "Casement
  needs Accessibility to type and click into windows for you. It can't
  be used until this is on." "Not now" stays as a way to close the
  window.

## Not changing

The protocol (version 1, same codes), the remote viewing switch, and
Screen Recording failing in the middle of a capture. That last one still
ends as `.internal`, and the hint's next list then gets `setupNeeded`.

## Rollout

The app part and the CLI part ship in one pull request. On its own, the
app part would leave an old CLI holding a frozen pane under a title-row
notice. The CLI part waits for CAS-64, which changes the same error
handling.

## Owner check

Replaces slice 2 check 0:

1. Before the grant, `casement`, `casement show TextEdit` and
   `casement list` each show the message.
2. The setup window comes forward once.
3. After granting Accessibility, the picker's list appears by itself.
4. With a window shown, turning Accessibility off brings the picker back
   with the message within 3 s.
