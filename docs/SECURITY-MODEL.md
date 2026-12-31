# Security model

Sashwire.app holds two macOS permissions most programs never get:
Screen Recording and Accessibility (from macOS 27.3, System & App
Protection Override). With them it can see any window and type into any
app, or, from macOS 27.3, only into the apps the owner chose. The
`sashwire` command-line tool asks it to do both, over a local socket,
from an SSH session. This page says what that must not let anyone do,
who might try, where the trust lines run, which code holds each line and
which test pins it, and what Sashwire can't stop.

To report a problem, see [SECURITY.md](../SECURITY.md). A security
review was done in December 2026; the defences it led to are marked
"since the review" below. Paths are relative to the repository root.
Line numbers refer to this tree; update them when the cited file
changes.

## What it protects

- **The screen.** What other apps show. Only a window the owner's SSH
  session asks for is captured, only while remote viewing is allowed,
  and only a window Sashwire would list.
- **Control of the Mac.** Keys and clicks Sashwire posts go only to the
  shared window they name, and keys only while it is focused.
- **The person at the Mac.** They can see when anything is shared, and
  stop it. Showing a window in the Dock or of a hidden app brings it
  onto their screen, after the pane asks; the menu says where it came
  from, and it goes back when its last share ends.
- **The terminal at the other end.** Text from other apps, such as
  window titles and app names, can't send it escape sequences.
- **Updates.** Only a zip signed with the project's update key, holding
  an app signed by the project's team, installs. From the first release
  that signs its feed (planned as 1.0.0; below, *signed-feed releases*),
  Sashwire also reads only a feed signed with that key, so what
  Sparkle's window says about an update comes from the project.
- **The release keys.** The Developer ID identity, the notary API key,
  Sparkle's update key and the update bucket's R2 token.

It does not protect the SSH connection itself; that is SSH's job. And it
can't fully protect the Mac from a program that already runs as the
owner (see [Known limits](#known-limits)).

## Who it defends against

**Another local user.** Wants the owner's windows, or to type into them.
The socket is in the owner's home, in a folder only the owner can open,
and the app checks the peer's user ID before anything else. Root is out
of scope: root can do all of this without Sashwire.

**A program of the owner's, outside SSH.** For example a program the
owner ran that has no Screen Recording or Accessibility of its own, and
wants to borrow Sashwire's. The app serves only Sashwire's own CLI,
signed with the project's Developer ID and running under the system's
SSH server. It refuses a CLI that runs without the hardened runtime, and
one signed with any of three entitlements that let code into it despite
the runtime: `get-task-allow` (a debugger), `disable-library-validation`
and `allow-dyld-environment-variables` (another library, as through
`DYLD_INSERT_LIBRARIES`) (since the review). Nothing checks that the
CLI is notarized. What is left: such a program can give itself SSH and
then use the real CLI, and it can edit Sashwire's settings (Known limits
1 and 4).

**Anyone who can SSH in as the owner.** This is who Sashwire serves.
Whoever holds the owner's SSH login may share any listed window, type
into it, and open apps from the standard folders. Sashwire keeps the
person at the Mac informed and gives them a switch that refuses showing,
launching and input. The signs are the menu bar icon, when it's visible
(the notch or a full menu bar can hide it, and from macOS 26 it can be
turned off), and macOS's own screen-recording indicator, which can't be
turned off but is out of view whenever the menu bar is hidden (in full
screen, or with the menu bar set to hide automatically). Those are
signals and a setting, not a wall: see Known limits 4, 5 and 7.

**The remote terminal, and apps on the Mac.** The terminal, or anything
that can write to it, may send crafted replies to crash or confuse the
CLI. An app on the Mac may put escape sequences in a window title to
drive the terminal. The CLI's input parser is bounded and strict, and
every string from another app is cleaned before it is printed.

**A malicious update host.** Whoever controls the update site, its DNS,
the site's repository, or the update bucket the site serves `/updates/`
from (which the release's R2 token can write). Wants to install their
own code. Every build
carries the update key's public half, and Sparkle checks the zip's
signature with it, checks that the new app is signed by the same team,
and refuses a downgrade. A signed-feed release also reads only a feed
signed with that key, and checks a zip's signature before unpacking it,
so the host can't put its own release notes or links in Sparkle's window
(since the review). What is left: the host can withhold updates, and
earlier copies (0.4.0) don't check the feed's signature, so the host can
still put its own text in their Sparkle window until they update (Known
limit 13). Releases publish to the bucket with a token that reaches only
that bucket, and no longer push to the site's repository, whose every
push runs Workers Builds with a build token all of the Cloudflare
account's Workers share (CAS-101).
No release uses the site's deploy key; RELEASING says how it and its
secret are deleted.

**An outside contributor.** Sends a pull request. Wants their code to
run with the owner's rights or to reach the release keys. Main takes
only signed, reviewed, checked commits; a release runs only from a `v*`
tag that only the admin may push, on a commit on main; the keys live
only in the `release` environment and reach the runner in the `release`
job, on a machine of its own, after the `build` job has ended. Every
job runs on GitHub's runners, a new machine for each, never on a
machine of the owner's, and CI runs pull requests with read-only access
and no secret. What is left: the keys meet GitHub's machines, so
releases trust GitHub (Known limit 16).

## Trust boundaries

```
  remote terminal
        |  (1) bytes both ways, untrusted in both directions
        v
  SSH session:  sshd (root) -> sshd-session -> shell -> sashwire (CLI)
                                                          |
                                (2) Unix socket, each end checks the other
                                                          v
  other apps  <-- (3) capture, input, titles -->  Sashwire.app  <-- (4) menu --> person at the Mac
                                                          ^
                                (5) HTTPS, EdDSA-signed feed and zip
                                                          |
                                                    update site
  (6) GitHub: pull requests -> CI;  v* tag on main -> build job -> release job + keys -> update site
```

1. **Terminal and CLI.** Every byte the terminal sends is parsed by a
   bounded parser. Every string the CLI prints that came from another
   app is cleaned first.
2. **CLI and app.** The app trusts a connection only after checking the
   peer's user, code signature, hardened runtime and SSH ancestry. The
   CLI trusts the app only after checking the user and code signature of
   the process that sent its hello.
3. **App and other apps.** Window titles and app names are untrusted
   text. Input goes only to a window the session shares, the one it
   names.
4. **App and the person at the Mac.** The menu shows what is shared and
   holds the off switch.
5. **App and update site.** The site is trusted for nothing but
   availability: what installs must carry the update key's signature,
   and for signed-feed releases so must the feed that offers it.
6. **Repository and release keys.** Pull requests can't reach the keys;
   only an admin's tag on main can start a release.

## Defences

Each row names the code that holds the line and the test that pins it.
Test names are `Suite.test` (Swift, under `Tests/`) or `file::test`
(Python, under `scripts/`). A dash means no test pins it directly.

### 1. Terminal and CLI

| Defence | Code | Test |
|---|---|---|
| Titles, app names and server messages are stripped of C0, C1, DEL, bidi controls and kitty's image placeholder, then cut to their cells, before they are printed | `Sources/SashwireCore/Text/TextSanitizer.swift:53-73`, `Sources/SashwireCore/Text/TerminalText.swift:12` | `TextSanitizerTests.csiInert`, `.osc52Inert`, `.c1Removed`, `.bidiRemoved`, `.imagePlaceholderRemoved`, `.everyScalar`; `TerminalTextTests.hostileFitted` |
| Every place the CLI prints such text goes through it | `Sources/SashwireCLI/ListText.swift`, `PickerText.swift`, `CLIFailure.swift`, `LaunchFlow.swift`, `WindowTitle.swift` | `ListTextTests.hostileTitles`, `.hostileAppNames`; `PickerTextTests.hostileTextStaysInRow`; `CLIFailureTests.longServerMessage`, `.longAppName` |
| The input parser holds at most 256 bytes of an open sequence; Ctrl-C, CAN and SUB end one; OSC and DCS are skipped without buffering | `Sources/SashwireCore/Terminal/TerminalInputParser.swift:26`, `:233-248`, `:274` | `TerminalInputParserTests.oversizeCSIDiscarded`, `.oversizeAPCDiscarded`, `.abortBytesEndSequences`, `.parameterFloodBounded`, `.randomBytesStayBounded`, `.mutatedFixturesNeverTrap` |
| Terminal replies are parsed strictly; a reply out of range is dropped | `Sources/SashwireCore/Terminal/TerminalInputParser+Replies.swift` | `TerminalInputParserTests.malformedRepliesDiscarded`, `.cellSizeBounds`, `.numbersHaveNineDigits` |
| A paste is typed as text, at most 4096 characters | `Sources/SashwireCLI/InputForwarder.swift:105` | `InputForwarderTests.PasteAndScroll.pasteCapped` |
| From a paste's end until no input has arrived for 50 ms, and any read while guarding restarts that, the only keys that pass are text (Shift allowed), releases without Cmd, Ctrl or Option, and, when the window reads, Return and Tab without Shift. When the picker, the help or the probe reads, Return and Tab are dropped too. Every other key and all mouse input is dropped; pastes, focus changes and the terminal's replies pass. The probe, the help, the picker and the window all read behind it | `Sources/SashwireCore/Terminal/PasteGuard.swift:54`, `:58-69`, `:90-98`, `:137-169`; `Sources/SashwireCLI/ShowFlow+InputReads.swift:41`, `:51-53`, `:83`, `:109-112`; `Sources/SashwireCLI/ShowFlow+Detection.swift:74-75` | `PasteGuardTests.dropped`, `.typable`, `.returnAndTab`, `.releases`, `.paddedRest`; `PasteGuardFuzzTests.injectedInput`; `ShowFlowInputTests.AfterPaste`; `PasteGuardReadersTests` |
| The CLI reads one environment variable, `SSH_CONNECTION`, as a display label. The menu shows it only when the session's own connection can't be read, marked `(unverified)` (since the review) | `Sources/sashwire/main.swift:10`, `:30`; `Sources/SashwireCore/Wire/ClientInfo.swift:31-47`; `Sources/SashwireAppCore/MenuText.swift` (`shownClient(_:)`) | `ClientInfoTests`; `MenuTextTests.reportedLoopbackNotMarked`, `.reportedMarked` |

### 2. CLI and app

| Defence | Code | Test |
|---|---|---|
| No network listener: a Unix socket only | `Sources/SashwirePOSIX/UnixListener.swift:81-94` | - |
| The socket's folder is opened without following links, must be the owner's, and is set to 0700 | `Sources/SashwirePOSIX/SocketDirectory.swift:64-89` | `SocketDirectoryTests.tightensLooseMode`, `.refusesSymlinkDirectory`, `.refusesForeignOwner` |
| The socket is set to 0600 without following links, and checked again (owner, mode, same file) before `listen` | `Sources/SashwirePOSIX/UnixListener.swift:311-354`; `Sources/SashwirePOSIX/SocketFile.swift:42-68` | `UnixListenerTests.refusesSymlinkSocket`, `.refusesSymlinkPlantedBeforeBind`, `.refusesForeignSocket`; `SocketFileTests.setUpCheckRefusesLooseMode`, `.setUpCheckRefusesReplacedSocket` |
| A leftover socket is removed only when nothing answers on it | `Sources/SashwirePOSIX/UnixListener.swift:249-284` | `UnixListenerTests.removesStaleSocket`, `.reportsLiveListener` |
| The home folder comes from the user database, not `HOME` | `Sources/SashwirePOSIX/SocketLocation.swift:44-46` | `SocketLocationTests.userHomeIgnoresHomeVariable` |
| The peer is named by its audit token, whose effective user must equal `getpeereid`'s | `Sources/SashwirePOSIX/PeerCredentials.swift:44-73` | `PeerCredentialsTests.tokenOfAnotherUserThrows`, `.pidComesFromToken` |
| The token is read as soon as `accept` returns, before anything is read from the connection | `Sources/SashwireMac/UnixSocketBinder.swift:86-105` | - |
| The verdict checks the user, then the signature, then the hardened runtime, then the ancestry | `Sources/SashwireCore/Security/PeerPolicy.swift` (`evaluate(_:)`) | `PeerPolicyTests.uidCheckedFirst`, `.signatureCheckedBeforeAncestry`, `.runtimeCheckedBetween`, `.deniesOtherUser` |
| The signature is checked through the audit token against the CLI's identifier and a Developer ID Application certificate of the team (the leaf's field 1.2.840.113635.100.6.1.13), so the team's Apple Development builds fail; the requirement also refuses the entitlements `get-task-allow`, `disable-library-validation` and `allow-dyld-environment-variables` (since the review) | `Sources/SashwireCodeSign/CodeSignature.swift` (`check(auditToken:requirement:)`, `guest(auditToken:)`); `Sources/SashwireCore/Security/CodeRequirements.swift` (`cli`) | `PeerPolicyTests.deniesUnsigned`, `.deniesWrongTeam`, `.deniesWrongIdentifier`, `.deniesBrokenSignature`, `.requirementsExact`; `CodeSignatureTests.peerIdentityIsThePeers`, `.ownProcessFailsCLIRequirement`, `.plainPeerPassesRefusals`, `.entitledPeerFailsRefusals`; `SigningInformationTests.statusMapsToSignature`; `MacPeerVerifierTests.readsUserSignatureAndAncestors`; `test_build_app.py::test_requirements`, `::test_requirements_match_swift` |
| The CLI must run with the hardened runtime and without `get-task-allow`, as the kernel reports them for the running process (its status word, read by audit token after the signature check), not as its file says; a word that can't be read counts as not hardened (since the review) | `Sources/SashwireCodeSign/CodeSignature.swift` (`runtime(auditToken:)`, `PeerRuntime(information:)`); `Sources/SashwireAppCore/PeerFactsGatherer.swift`; `Sources/SashwireMac/MacPeerVerifier.swift`; `Sources/SashwireCore/Security/PeerPolicy.swift` (`evaluate(_:)`) | `PeerPolicyTests.deniesNotHardened`; `CodeSignatureTests.peerRuntimeIsTheKernels`, `.runtimeOfGoneProcessThrows`; `SigningInformationTests.statusMapsToRuntime`; `PeerFactsGathererTests.walksThenChecks`, `.runtimeFailureThrows`; `MacPeerVerifierTests.readsRuntime` |
| An ancestor must be the SSH server: `/usr/libexec/sshd-session` or `/usr/sbin/sshd`, by path, running as root | `Sources/SashwireCore/Security/PeerPolicy.swift:148-154`, `:240-246` | `PeerPolicyTests.sshServerExact`, `.deniesOutsideSSH`, `.deniesFakeSSHAncestor`, `.allowsSSHDSessionAlone` |
| The ancestor walk reads each path between two reads of the process, stops at a parent that started after its child, and reads every child again after the walk | `Sources/SashwirePOSIX/ProcessAncestry.swift:79-87`, `:104-127`, `:150-162`, `:181-193` | `ProcessAncestryTests.walkRejectsReparentedAncestor`, `.walkRechecksDeepestFirst`, `.walkRejectsWrongProcess`, `.walkCapsDepth`, `.walkStopsOnCycle`, `.lookupRejectsEntryChangedAroundPath` |
| The CLI checks the app: same user, Sashwire.app's signature from a Developer ID certificate of the team (since the review), but not its runtime or entitlements (Known limit 15). It reads the app's end as the connection is made, before any `await`, and again once the app's hello is in; both readings must pass and name one process, and the CLI sends nothing before then (found and fixed after the review; Known limit 3) | `Sources/SashwireCore/Security/ServerPolicy.swift` (`evaluate(connected:answered:)`); `Sources/SashwireCLI/Connector.swift` (`verified`); `Sources/SashwireCLI/Seams.swift` (`ConnectedServer`); `Sources/sashwire/Adapters.swift` (`SocketTransport`, `SocketPeer`); `Sources/SashwireCore/Security/CodeRequirements.swift` (`app`) | `ServerPolicyTests.distrustsOtherUser`, `.distrustsOthers`; `ServerPolicyAnsweredTests.distrustsOtherWriter`, `.distrustsImpostorWriter`, `.judgesConnected`; `ConnectorTests.untrustedServerRefused`, `.untrustedAfterLaunch`; `ConnectorCheckTests.readsAsMade`, `.readsAgainAfterHello`, `.judgesReadingAtConnect`, `.otherWriterRefused`, `.closedBeforeCheck`; `ShowFlowEntryTests.Connecting.otherWriterGetsNothing`; `PeerLastUserTests.childWriterNamed` |
| The app points its standard input, output and error at `/dev/null` as `main` starts, before anything in it can log, so its log lines don't mark a socket its launcher left there. Defence in depth only: code that runs before `main` can still write, only descriptors 0 to 2 are covered, and a program can start an older signed copy (0.4.0) that doesn't do this. The CLI's second reading is what stops the attack; a CLI without the second reading stays open to it whichever app runs, but the installed CLI is a link into the app, so it updates with the app | `Sources/SashwireAppCore/AppLaunch.swift`; `Sources/SashwireApp/main.swift`; `Sources/SashwireMac/SystemDescriptorCalls.swift` | `AppLaunchTests.silencedBeforeStart`, `.nullAmongStandard`, `.openFailureStops`, `.duplicateFailureStops` |
| The app doesn't serve when another program holds the socket path | `Sources/SashwireAppCore/AppServer.swift:172-183` | `AppServerTests.anotherSashwireRunning`, `UnixListenerTests.refusesForeignSocket` |
| A refused peer gets only the hello and the reason. It is held open, unread, so the CLI can still check who sent them, until it hangs up or 5 seconds have passed; at most 8 are held at once, and any more are closed at once | `Sources/SashwireAppCore/AppSession.swift:102-108` (`run`), `:140-169` (`refuse`, `holdThenClose`); `Sources/SashwireAppCore/HeldRefusals.swift`; `Sources/SashwirePOSIX/FileDescriptorStream.swift` (`waitForEndOfInput`) | `AppSessionTests.sendsHelloFirst`, `.deniedPeerGetsReason`, `.unverifiablePeerDenied`; `AppSessionTests.Holding.refusedPeerHeld`, `.refusedPeerCancelled`, `.hangUpEndsHold`, `.ninthClosedAtOnce`, `.placeGivenBack`, `.cancelledPlaceGivenBack`; `HeldRefusalsTests`; `UnixSocketHangUpTests`; `MessageSocketTests.hangUpLeavesMessage` |
| Each message's header is checked (length, type, size limit, hello first and once) before its body is read; a decoder that failed drops all later input | `Sources/SashwireCore/Wire/WireDecoder.swift:38-52`, `:97-137` | `FramingTests.zeroLength`, `.unknownType`, `.oversizeControlRejectedEarly`, `.handshakeRequired`, `.unexpectedHandshake`, `.poisoned`, `.failedDecoderDropsInput` |
| Limits: 1 MiB control messages, 64 MiB frames, 8192-pixel sides, 1024 rectangles, 4096-byte strings, 4096 list entries | `Sources/SashwireCore/Wire/WireLimits.swift:5-37` | `ControlMessageTests.countLimitsEnforced`, `.longStringRejected`; `FrameMessageTests.overMaxDimension`, `.tooManyRects`, `.rectOutsideFrame`, `.pixelCountMismatch` |
| Reads are bounds-checked without overflow; frame sizes are bounded before they are multiplied | `Sources/SashwireCore/Wire/ByteReader.swift:40-54`; `Sources/SashwireCore/Wire/Frame.swift:131-141`, `:162-192` | `ByteReaderTests.bytesPastEndThrows`, `.negativeCountThrows`; `FrameMessageTests.truncatedBody` |
| Mouse positions must be finite | `Sources/SashwireCore/Wire/InputEvent.swift` | `ControlMessageTests.nonFiniteMouseRejected`, `.hugeCoordinateMalformed` |
| A message type only the app sends ends the session | `Sources/SashwireAppCore/AppSession.swift:236-237` (`handle(_:)`) | - |
| Request ids are only echoed: the app puts the id a request came with in its answer or refusal, and never makes one or acts on its value. `raise` gets no answer and posts nothing: it raises a window only if the session shares it, remote viewing is allowed and setup is finished, and is otherwise ignored | `Sources/SashwireAppCore/AppSession.swift:212-258` (`handle(_:)`, `follow(_:)`); `Sources/SashwireAppCore/ShareController.swift:106-115` (`raise(_:)`); `Sources/SashwireAppCore/LaunchRunner.swift` (`run(_:answering:)`); `Sources/SashwireAppCore/WindowLister.swift` (`WindowList.answer(_:)`); `Sources/SashwireCore/Wire/RequestKeys.swift` (`RequestID`) | `AppSessionTests.answersEcho`; `AppSessionTests.Keys.launchNamesRequest`, `.busyLaunchNamesItsRequest`, `.menuNamesRequestOrWindow`; `AppSessionTests.Raise.raisesSharedWindow`, `.unsharedIgnored`, `.viewingOffIgnored`, `.setupUnfinishedIgnored`; `InputInjectorTests.Raise.focusedOnlyChecked`, `.raisesUntilFocused`, `.deadlineGivesUp`, `.stoppedDoesNothing`, `.reportStaysQuiet` |

### 3. App and other apps

| Defence | Code | Test |
|---|---|---|
| Only a window Sashwire would list can be shared: normal layer, not Sashwire's own, at least 40 points a side, and on screen, or in the Dock or of a hidden app with a title that isn't blank. With chosen apps, one off screen is listed and brought back only if its app is chosen, and no other app is asked about its windows | `Sources/SashwireAppCore/SharePlanner.swift:79-108` (`listedWindow(_:)`); `Sources/SashwireAppCore/CatalogFilter.swift:118-126` (`window(_:in:excludingBundleID:)`), `:132-160` (`isCandidate`, `candidate`, `isListedPlace(_:)`); `Sources/SashwireAppCore/CatalogPlaces.swift` | `AppSessionTests.Show.showFilteredWindowRefused`, `.showUnknownWindow`; `CatalogFilterTests.windowLookupUsesSameRules`; `CatalogFilterPlaceTests.*`; `CatalogPlacesTests.*`; `AppSessionTests.Places.otherAppsWindowNotListed`; `AppSessionTests.BringHere.otherAppsWindowNotBrought` |
| A window in the Dock or of a hidden app is brought onto the screen only after every check of the show passed, and only when the show says the person agreed in the pane's ask (`bringHere`); a show without it is refused before anything changes. The agreement isn't tied to a place: the ask shows the row's place as last listed, and a list that arrives during the ask updates its text. A minimised window of a hidden app is tagged hidden, so its ask says every window of the app shows. It is waited for at most 2 s. One that doesn't come is sent back and the show refused. When its last share ends, after its frame is put back, it goes back to the Dock. Its app is hidden again once no share of any of its windows remains. Three tries; the window number is logged if all fail. At quit, sending it back shares the app's 2-second stop limit with putting its frame back before it, so quitting can leave it out too. A crash leaves it out | `Sources/SashwireAppCore/WindowBringer.swift`; `Sources/SashwireAppCore/BroughtWindows.swift`; `Sources/SashwireAppCore/SessionState.swift` (`ActiveShare.stop`) | `WindowBringerTests.*`; `BroughtWindowsTests.*`; `AppSessionTests.BringHere.refusedCheckChangesNothing`, `.unagreedShowRefused`, `.frameThenDock`; `WindowPickerAskTests.askFollowsPlace` |
| The capture size the CLI asks for is clamped to 8192 pixels a side | `Sources/SashwireAppCore/SharePlanner.swift:66-77` (`usableSize(of:)`) | `AppSessionTests.Show.hugePaneClamped` |
| Input goes only to the share it names, and only while remote viewing is allowed | `Sources/SashwireAppCore/ShareController.swift:71-98` (`input(_:)`) | `AppSessionTests.Input.otherWindowDropped`, `.noShareDropped`, `.viewingOffRefusesInput`; `AppSessionTests.Shares.inputGoesToItsShare` |
| With chosen apps (macOS 27.3 and later), input for any other app, or for an Open or Save panel, is refused, and the owner's choice is read again at every event. Input for a chosen app is sent to that app alone, not through the Mac's input stream | `Sources/SashwireAppCore/ShareController.swift:71-98` (`input(_:)`); `Sources/SashwireAppCore/InputRouter.swift:26-76`; `Sources/SashwireMac/CGEventPoster.swift` | `AppSessionTests.Control.otherAppViewOnly`, `.panelRefused`, `.allowedMeanwhile`; `InputInjectorTests.Route.keyToApp`, `.moveNamesWindow`, `.systemPanelRefused` |
| Before each key press the shared window must be focused, checked every 20 ms for at most 300 ms; otherwise the press is dropped. A `raise` takes the same steps, within the same 300 ms, and posts nothing | `Sources/SashwireAppCore/InputInjector+Timing.swift`; `Sources/SashwireAppCore/FocusCheck.swift` (`steps`); `Sources/SashwireAppCore/InputInjector.swift:199-206` (`raise()`), `:354-399` (`focusRefusal(taking:by:)`, `take(_:)`); `Sources/SashwireAppCore/WindowMatching.swift` | `InputInjectorTests.postsWhenFocused`, `.givesUpAfterTenChecks`, `.focusDeadlineDrops`, `.lateFocusDropped`, `.unfocusedRepeatDropped`; `InputInjectorTests.Raise.raisesUntilFocused`, `.deadlineGivesUp`; `WindowMatchingNumberTests.otherNumberNotFocused` |
| A click outside the shared window is dropped; a release or drag is held to its edge | `Sources/SashwireAppCore/InputState.swift:224-240` | `InputStateTests.Mouse.downOutsideDropped`, `.moveOutsideDropped`, `.scrollOutsideDropped`, `.upClampsToEdge`, `.dragClamps` |
| Lock Screen, Log Out and Force Quit shortcuts are never posted | `Sources/SashwireAppCore/InputState.swift:53-61`, `:200` | `InputStateTests.blockedShortcuts`, `.blockedRepeatDropped` |
| Modifier keys' own codes are never posted, so a posted key can't leave a modifier held | `Sources/SashwireAppCore/InputState.swift:66`, `:160-176` | `InputStateTests.modifierKeyCodesDropped` |
| Typed text loses control characters and is cut to 20 UTF-16 units a key; a text-only key drops Cmd and Ctrl | `Sources/SashwireAppCore/InputState.swift:188-216` | `InputStateTests.controlTextStripped`, `.longTextCut`, `.shortcutKeyTypesNoText` |
| Held keys and buttons are released when a share stops, the switch turns off or the session ends | `Sources/SashwireAppCore/InputState.swift:133-143` | `InputStateTests.releaseAllUpsEverything`; `InputInjectorTests.Stop.stopReleasesHeld`; `AppSessionTests.InputRelease.viewingOffReleasesHeld`, `.sessionEndReleasesInput` |
| Only the shared window is resized: the one Accessibility finds for the shared window's number. It is made its pane's size, no larger than the part of its display the menu bar and the Dock leave free unless its app's minimum size is larger, and moved, never resized, only as far as it must to stay in that part. A window whose size can't be set or isn't known, or one in full screen, is left alone. Only one share of a window resizes it: the first, or a later one once it is the window's only share left. Once a window's last share stops, it is put back where it was, at its size from before the first share resized it, tried three times and logged by number if all fail. Once its share starts stopping, no resize starts; one already under way finishes its write but doesn't move the window in. Putting it back needs Accessibility still on and the window's app to answer; at quit, it must also finish within the app's 2-second stop limit. A crash leaves the window as resized, and so does a dropped connection until the Mac's SSH server notices, which can take minutes. A window that is gone is left alone | `Sources/SashwireMac/AXElements.swift` (`sharedWindow(_:)`, `sizedFrame(of:)`, `write(_:_:to:)`, `AXWindowResizer`); `Sources/SashwireAppCore/WindowFitter.swift:111-250`; `Sources/SashwireAppCore/FittedWindows.swift`; `Sources/SashwireAppCore/PaneFit.swift`; `Sources/SashwireAppCore/SessionState.swift:56-67` | `WindowFitterTests.fixedSize`, `.fullScreen`, `.unknownSizingAskedAgain`, `.restores`, `.restoresAfterHandMove`, `.closedWindow`, `.endedDuringRead`, `.endedBeforeMoveIn`, `.nothingAfterRestore`; `WindowFitterSharingTests.secondDoesNotFit`, `.lastShareRestores`, `.firstStopsLast`, `.joinsDuringRestore`, `.remainingShareTakesOver`; `WindowFitterRestoreTests.triedAgain`, `.everyTryFails`, `.cancelledCallerWaits`, `.goneNotTriedAgain`; `PaneFitTests.largerThanDisplay`; `SessionStateTests.noFitWhileStopping`; `AppSessionTests.Fit.hideRestores`, `.stopAllRestores`, `.disconnectRestores`, `.quitRestores`, `.switchLeavesFirst`, `.twoSessions`, `.secondTakesOver`; `AppSessionTests.Shares.stopAllKeysEach`, `.teardownRestoresEvery`, `.teardownWhileStarting` |
| An app is opened only if a fresh scan of five folders found it, matched by folder, file name and bundle ID | `Sources/SashwireAppCore/LaunchRunner.swift:49-73` (`run(_:answering:)`); `Sources/SashwireAppCore/InstalledAppList.swift:37-47` (`bundle(for:in:excludingBundleID:)`); `Sources/SashwireMac/FolderAppScanner.swift:81-95` | `AppSessionTests.Launch.unknownBundle`; `InstalledAppListTests.findsBundle` |

### 4. App and the person at the Mac

| Defence | Code | Test |
|---|---|---|
| The menu lists each share with its app, title and SSH client, and where its window came from, cleaned like terminal text | `Sources/SashwireAppCore/MenuText.swift` (`shareLine(_:)`, `shownClient(_:)`) | `MenuTextTests.shareLine`, `.hostileText`, `.originNote` |
| The SSH client's address comes from the session, not the CLI, so the CLI can't forge it (Known limits 2 and 12 give what still can): the one TCP connection on local port 22 held by the owner's SSH server process just below the nearest root one in the checked ancestry, read while its PID still names the process walked. Only launchd, as root, accepts on port 22 while Remote Login has it, and while the session process holds a socket on port 22 with no other end the client isn't verified. An address that is loopback or one of the Mac's own is marked `(via this Mac)`, which any SSH user can get by relaying through the Mac, so it proves nothing about who is there (Known limit 12). When the client can't be read, the peer isn't refused: the menu shows the CLI's label marked `(unverified)`, never `(via this Mac)` (found by the review: the forged address is fixed, the relay is not) | `Sources/SashwireCore/Security/PeerPolicy.swift` (`sessionProcess(of:among:)`); `Sources/SashwireCore/Security/SessionClient.swift`; `Sources/SashwireAppCore/PeerFactsGatherer.swift`; `Sources/SashwirePOSIX/ProcessSockets.swift` (`tcpSockets(of:among:)`); `Sources/SashwirePOSIX/InterfaceAddresses.swift`; `Sources/SashwireMac/MacPeerVerifier.swift`; `Sources/SashwireAppCore/MenuText.swift` (`shownClient(_:)`) | `PeerPolicyTests.sessionProcessUnderRoot`, `.userStartedServerSkipped`, `.nearestRootServer`; `SessionClientTests.clientOfSSHConnection`, `.forwardsIgnored`, `.ambiguous`, `.listeningOnSSHPort`, `.loopbackIsViaThisMac`, `.ownAddressIsViaThisMac`; `PeerFactsGathererTests.clientFromSession`, `.noSessionProcess`, `.socketsUnreadable`, `.noSSHConnection`; `ProcessSocketsTests.notWalkedNotRead`, `.reusedPIDThrows`, `.otherUserRefused`; `ProcessSocketsKernelTests.ipv4Ends`, `.ipv6Ends`, `.mappedEnds`, `.listGrows`, `.socketReadFails`; `InterfaceAddressesTests.linkLocalConnectionIsOwn`; `MenuTextTests.viaThisMacMarked`, `.reportedLoopbackNotMarked`; `AppSessionTests.Show.showLabelledWithVerifiedClient`; `MacPeerVerifierTests.noClientOutsideSSH` |
| Turning remote viewing off stops every share and refuses showing, launching and input | `Sources/SashwireAppCore/SharingSwitch.swift` (`set(_:)`); `Sources/SashwireAppCore/AppSession.swift:300-303` (`launch(_:_:)`); `Sources/SashwireAppCore/ShareController.swift:77` (`input(_:)`), `:176` (`startSharing(_:)`); `Sources/SashwireAppCore/SharePlanner.swift:47` (`plan(_:)`) | `SharingSwitchTests.turnOff`; `AppSessionTests.Show.remoteViewingOff`; `AppSessionTests.Launch.viewingOffFirst` |
| The switch is read from the defaults once, at launch, and kept in memory: only the menu changes it, and sessions read it, not the defaults. A stored value that isn't a Bool (or 0 or 1) reads as off; nothing stored reads as on | `Sources/SashwireAppCore/SharingSwitch.swift` (`init(store:registry:)`, `RemoteViewing(stored:)`); `Sources/SashwireApp/AppDelegate.swift` (`dependencies(registry:)`) | `SharingSwitchTests.ignoresStoreChanges`, `.storedNotBool`, `.storedNothing`; `AppSessionTests.Show.storeFlipsBehindSwitch` |
| Nothing is served until setup at the Mac is finished | `Sources/SashwireAppCore/AppSession.swift:262-270` (`gated(_:_:)`), `:275-280` (`list(_:)`) | `AppSessionTests.Setup.refusedUntilFinished` |
| Logs hold fixed text and numbers: never keys, titles, app names or pixels. The CLI's timing line is logged at debug level, which macOS doesn't keep on disk, and holds no count of inputs, key presses or round trips; it can still hint at typing to someone watching live (Known limit 17) | `Sources/SashwireMac/OSLogSessionLog.swift:18-20`; `Sources/sashwire/Adapters.swift` (`OSLogTimingLog`); `Sources/SashwireCLI/ShowTimings.swift` (`TimingSummary.line`) | `AppSessionTests.neverLogsTitles`; `AppSessionTests.Input.neverLogsInput`; `SessionEventTests.descriptions`; `ShowTimingLogTests.noTitles`; `ShowTimingsTests.noInputCounts` |
| Install Command-Line Tool runs fixed commands with the helper's path quoted for the shell and AppleScript, and replaces only a link to a Sashwire.app helper | `Sources/SashwireAppCore/ToolInstall.swift:155-186`, `:228-265` | `ToolInstallTests.plan`, `.commandsExact`, `.pathsQuoted` |

### 5. App and update site

| Defence | Code | Test |
|---|---|---|
| Every build carries the update key's public half; only a release build has a feed, and installs only after asking | `scripts/sparkle_bundle.py:51-63` | `test_sparkle_bundle.py::test_only_a_release_feed_adds_the_feed`; `test_build_app.py::test_dev_build_never_checks_for_updates` |
| A release build reads only a feed signed with the update key (`SURequireSignedFeed`) and checks a zip's signature before unpacking it (`SUVerifyUpdateBeforeExtraction`); the release refuses a bundle without both (since the review) | `scripts/sparkle_bundle.py` `info_keys`; `scripts/release.py` `FEED_KEYS` | `test_sparkle_bundle.py::test_a_release_reads_only_a_signed_feed`; `test_build_app.py::test_release_build_updates_itself_from_the_feed`; `test_release.py::test_a_bundle_without_the_feed_stops_before_ditto` |
| The release signs the feed with the update key once its content is final, and refuses to publish one whose signature block is missing or doesn't count every byte before it; each release writes the feed afresh, so no old signature stays | `scripts/release_sign.py` `sign_feed`, `check_feed_signature`; `scripts/release.py` `_release` | `test_release.py::test_publishes_the_stapled_zip_and_its_feed`, `::test_a_feed_not_signed_over_all_of_it_stops_before_publishing`, `::test_the_last_feeds_signature_is_replaced`; `test_release_sign.py::CheckFeedSignatureTests` |
| Before anything is published, the release verifies the zip's and the feed's signatures, with CryptoKit's Ed25519, against the key installed copies hold: the `SUPublicEDKey` in the newest published zip (the version the bucket's feed lists), downloaded into a private temporary folder just before publishing and removed once read. The new app must carry that key, or name it as `PREVIOUS_PUBLIC_KEY` in the release that changes keys; a `PREVIOUS_PUBLIC_KEY` left set afterwards, a missing published key, or a published zip with other than one app, or an Info.plist over 1 MiB (refused unread), stops the release | `scripts/verify_sparkle.swift`; `scripts/release_sign.py` `verify_signatures`; `scripts/release_site.py` `Bucket.published_key`; `scripts/release.py` `_installed_key` | `test_verify_sparkle.py::Rfc8032Tests`, `::SignUpdateTests` (run where xcrun and `sign_update` are, as in `scripts/test.sh`); `test_release.py::InstalledKeyTests`, `::test_signatures_that_dont_verify_with_the_published_key_stop_before_publishing` |
| Once the feed is in the bucket, the release waits up to 10 minutes for the feed's URL to serve that feed byte for byte, and fails loudly if it doesn't; in CI, in a step of its own once the keys are gone, with no credential | `scripts/release_site.py` `wait_until_live`; `.github/workflows/release.yml` (Live feed) | `test_release.py::LiveFeedTests`; `test_release_workflow.py::test_the_live_feed_is_awaited_once_the_keys_are_gone` |
| Sparkle 2.11.0, pinned exactly, checks the zip's EdDSA signature and that the new app is signed by the same team, and refuses a downgrade; in a release build it checks the feed's signature too | `Package.swift` (Sparkle `exact: "2.11.0"`) | - (Sparkle's own) |
| An update installs only while no CLI is connected | `Sources/SashwireAppCore/UpdateGate.swift:49-62` | `UpdateGateTests.busyInstallWaitsForZero`; `AppSessionTests.StopAll.stopsShareBeforeInstall` |
| A release is notarized and stapled, and Gatekeeper must accept it, before it is signed for Sparkle and published | `scripts/release_sign.py:103-117` | `test_release.py::test_gatekeeper_without_notarized_developer_id_stops_before_sign_update`; `test_release_sign.py::test_then_staples_zips_again_and_asks_gatekeeper` |
| The feed never goes back to an older version: the release reads the bucket's feed before building and again just before publishing, and replaces it only while it still has the ETag that recheck read (`If-Match`, which R2 checks atomically with the write); a feed read without a strong ETag stops the release | `scripts/release_site.py` `Bucket.check`, `Bucket.publish` | `test_release.py::test_refuses_a_version_not_newer_than_the_feeds_before_building`, `::test_a_newer_version_released_meanwhile_is_refused`, `::test_a_feed_changed_since_the_recheck_is_kept`, `::test_without_a_feed_the_feed_is_put_only_while_there_is_none`, `::test_a_feed_with_a_weak_etag_fails` |
| A published zip is never replaced: the release refuses when the bucket holds one of its version, and puts it with `If-None-Match: *`, which R2 checks atomically with the write. Each put carries its file's `Content-MD5`, so R2 refuses damaged bytes. The feed goes last, once the zip read back matches the one put byte for byte, so it never names a zip the bucket lacks. `--smoke-test` tries these requests and conditions, `If-Match` with the object's ETag and with another included, on a scratch name only | `scripts/release_site.py` `Bucket.check`, `Bucket.publish`, `Bucket.smoke_test` | `test_release.py::test_refuses_a_version_already_in_the_bucket`, `::test_publishes_the_zip_and_then_the_feed_each_with_its_type`, `::test_every_put_carries_its_contents_md5`, `::test_a_zip_put_meanwhile_is_kept_and_nothing_else_is_put`, `::test_a_zip_the_bucket_holds_with_other_bytes_stops_before_the_feed`, `::SmokeTestTests` |

### 6. Repository and release keys

| Defence | Code | Test |
|---|---|---|
| A release runs only from a `v*` tag on main; only the admin may push `v*` tags; the `release` environment admits only `v*` tags | `.github/workflows/release.yml:8-10`, `:63-68`, `:116`; rulesets "Protect main" and "Protect release tags" | `test_release_workflow.py::test_runs_only_on_v_tags_one_at_a_time` |
| SwiftPM builds in the `build` job, which has no environment, no secret and read-only access; only the `release` job, in the `release` environment, gets keys. So no key is on the runner while SwiftPM runs, and `release` runs no SwiftPM and builds nothing, so no package code (CAS-105). Each job runs on a new machine of GitHub's, discarded when the job ends, so nothing `build` leaves (files, caches, processes) reaches `release`; only the archive it uploads does. `build`'s plugins, sandboxed as they are, can still write the per-user temporary and cache folders of `build`'s machine, so `build`, and every tool `release.py` runs, skip xcrun's lookup cache (`xcrun_nocache: "1"` in `build`'s `env`, `xcrun --no-cache` and `release.py`'s `NO_XCRUN_CACHE`, for xcrun and the tools it stands in for, such as `/usr/bin/python3` and `/usr/bin/git`); each lookup then runs `xcodebuild -find`, which reads Xcode's per-user caches (Known limit 16). `verify_sparkle.swift` runs with a new module cache in the release's work folder rather than the per-user one, removed once both signatures verify; from the Mac, the work folder is in `~/.sashwire-release-work`, in the home folder, which plugins can't write. Before any key, `release` fetches Sparkle's `sign_update` with `/usr/bin/curl`, over HTTPS only, from the archive SwiftPM fetches for `Package.resolved`'s Sparkle (a test checks the pinned version is that one), into a new folder only its user may read in its temporary folder. It refuses the archive unless its SHA-256 is the pinned one, before unpacking anything, and the tool unless `codesign` finds its signature intact and `sign_update`'s own (its pinned code directory hashes: Sparkle signs it ad hoc, with no team ID); `release.py` checks that signature again in its preflight and just before each use, and refuses a link or a file in `.build`, `.build` resolved too. `release` builds nothing: it signs the archive `build` uploaded only once its SHA-256 matches the one `build` recorded and its top level holds two regular files and a folder, no link, checked before any key is written. That shows the archive is unchanged from `build`'s hash to that check, not that the build was sound. No action runs while a key is on the runner; keys go into a temporary keychain and private files, created after `umask 077`, and are removed even after a failure (CAS-102) | `.github/workflows/release.yml:34-110`, `:147-196`, `:216-291`, `:318-325`, `:327-338`; `scripts/sparkle_tools.py` `fetch`, `check_tool`; `scripts/release.py` `NO_XCRUN_CACHE`, `_preflight`, `_release`, `verifier`, `main`; `scripts/release_sign.py` `XCRUN` | `test_release_workflow.py::test_the_build_job_holds_no_key`, `::test_only_the_release_job_holds_secrets`, `::test_the_build_uploads_only_what_prebuilt_takes`, `::test_the_build_is_checked_before_any_key_is_written`, `BuiltAppStepTests`, `::test_the_release_job_builds_nothing`, `::test_the_release_job_runs_no_swift_package_code`, `::test_sparkle_tools_are_fetched_and_checked_before_any_key`, `::test_no_action_runs_while_a_key_is_on_the_runner`, `::test_secret_files_are_private_and_written_after_the_build`, `::test_every_key_file_is_written_after_umask_077`, `::test_the_write_check_catches_every_way_to_write_a_file`, `::test_cleanup_always_runs_and_removes_every_secret`, `::test_only_the_build_job_skips_xcruns_cache`, `::test_the_release_works_in_the_jobs_own_temporary_folder`, `RunnerTests`, `MacFallbackTests`; `test_sparkle_tools.py::PinTests`, `FetchTests`, `CheckToolTests`, `SwiftPMCopyTests`, `SparklePackageTests`; `test_release.py::test_refuses_a_sign_update_signed_otherwise_before_building`, `::test_refuses_a_link_to_sign_update_before_building`, `::test_refuses_swiftpms_sign_update`, `::test_sign_update_is_checked_after_the_build_before_each_use`, `::test_a_sign_update_changed_during_the_build_is_never_run`, `::test_every_xcrun_call_skips_its_cache`, `::test_the_verifier_gets_a_new_module_cache_of_its_own`, `::test_the_module_cache_is_removed_once_verified`, `::test_a_module_cache_made_meanwhile_is_refused`, `::test_refuses_sign_update_in_a_linked_swiftpm_folder`, `::test_the_work_folder_is_made_after_the_build`, `::test_runs_nothing_from_swiftpms_folder`, `::test_takes_no_tool_from_swiftpms_folder` |
| The update bucket's R2 token (Object Read & Write, that bucket only) reaches the release only as a curl config file only the runner's user can read, written only once each value is lowercase hex of R2's lengths, which nothing that would corrupt the config is. Only curl reads it (`--config`, after `--disable`, over HTTPS only): never on a command line, in an environment or in the script, and no failure shows it. The release refuses a config others may read. Nothing reaches the site's repository (CAS-101) | `.github/workflows/release.yml` (Key files, Release, Clean up); `scripts/release_site.py` `Bucket._request`, `_check_auth` | `test_release_workflow.py::test_the_bucket_token_goes_only_into_curls_config`, `::test_the_bucket_token_is_checked_as_hex_before_it_is_written`, `::test_nothing_reaches_the_site_repository`; `test_release.py::test_the_token_is_never_read_and_reaches_curl_only_as_its_configs_path`, `::test_a_failed_request_never_shows_the_token`, `::test_refuses_a_token_file_others_may_use_before_any_request` |
| Every job of every workflow runs on GitHub's own runners, a new machine for each job: `ci.yml`'s `test` and `release.yml`'s `build` and `release` on `xcode-27`, `github-release` on `ubuntu-24.04`. So a pull request's code, a fork's included, never runs on a machine of the owner's; CI has read-only access and no secret. No line of any workflow, comments included, names `self-hosted` or `sashwire-release`, in any case; every job asks for one of those two images; and the tests fail on a `runs-on` they can't read | `.github/workflows/ci.yml:12-13`, `:19-28`; `.github/workflows/release.yml:37`, `:115`, `:363` | `test_release_workflow.py::RunnerTests` (`::test_no_workflow_names_a_self_hosted_runner`, `::test_every_job_runs_on_githubs_images`, `::test_labels_refuses_a_runs_on_it_cant_read`), `CIWorkflowTests::test_runs_on_githubs_xcode_27_image` |
| Actions are pinned to commit SHAs; checkout keeps no credentials; only `github-release` may write, and it holds no key and runs on a machine of its own, so no action there meets the keys. `build` and `release` each start on a new machine with the tag's checkout, select Xcode 27.2 themselves (`xcode-select`, as CI does) and stop on any other; only Clean up runs after a failure. `release.py`'s git reads no global or system config and runs no hook or fsmonitor. What the keys still meet, GitHub's machine and image, is Known limit 16 | `.github/workflows/ci.yml:35-37`; `.github/workflows/release.yml:13-14`, `:56-61`, `:70-84`, `:124-145`, `:329-330`, `:355-370`; `scripts/release.py` (`GIT`) | `test_release_workflow.py::test_only_pinned_actions_and_checkout_without_credentials`, `::test_only_github_release_may_write_and_it_holds_no_key`, `::test_github_release_runs_on_githubs_runner_one_at_a_time`, `::test_each_mac_job_starts_with_the_checkout`, `::test_each_mac_job_selects_xcode_27_2_as_ci_does`, `::test_only_clean_up_runs_after_a_failure`; `test_release.py::test_git_reads_no_global_config_and_runs_no_hook_or_fsmonitor` |
| Dependabot proposes a new Sparkle or action release only a week after it is published | `.github/dependabot.yml` | `test_release_workflow.py::test_waits_a_week_before_proposing_a_new_release` |
| Release tools run with a scrubbed environment, which adds only the runner's `RUNNER_TRACKING_ID` to what they need (and, for `release.py`'s tools, `xcrun_nocache=1`), and never print it. A lint refuses a workflow script line that runs a command printing the environment or every variable (`env`, `printenv`, `set`/`export`/`declare`/`typeset`/`readonly` listings, `set -x`, `shopt -so xtrace`, `ps` with environments), in any position on the line, behind wrappers such as `command`, `sudo -u root` (or `-uroot`), `timeout 5` or `sh -c` (named by path too), in a `trap` string, or found with `which`; and a shell run with `-x` or `-o xtrace`, its options read as bash reads them. Every script runs in bash, which no step overrides. It reads each line alone and ignores quoting, except that a quoted `#`, `<` or `>` is text: a check on the scripts as written, not a proof | `scripts/build_app.py:97-101`, `:193-218`; `scripts/test_release_workflow.py` `prints_environment` | `test_build_app.py::test_subprocess_env_is_scrubbed`, `::test_the_runner_adds_only_the_variables_given`, `::test_failed_tool_output_never_shows_the_environment`; `test_release_workflow.py::test_no_step_prints_the_environment`, `::test_the_environment_check_catches_every_way_to_print_it`, `::test_every_script_runs_in_bash` |
| Both programs are signed with the hardened runtime and no entitlements, so library validation is on; Sparkle is signed inside out | `scripts/build_app.py:94-95`, `:308-329`; `scripts/sparkle_bundle.py` `sign` | `test_build_app.py::test_sign_commands_exact`, `::test_dev_signing_flags`; `test_sparkle_bundle.py::test_signs_nested_code_inside_out_then_the_framework` |
| Key files and secrets are blocked at commit and in CI (gitleaks over the full history) | `.githooks/pre-commit`; `.gitleaks.toml`; `.github/workflows/ci.yml:40-53` | `test_pre_commit_hook.py::test_secret_is_blocked_by_gitleaks`, `::test_key_file_is_blocked_even_when_force_added`; `test_gitleaks_rules.py` |

## Known limits

1. **SSH to this Mac.** A program running as the owner can give itself
   SSH without a password, with a key in `~/.ssh/authorized_keys` or a
   command in `~/.zshrc` or `~/.ssh/rc`, then run
   `ssh localhost …/sashwire show <app>`. Both checks pass. The menu bar
   entry shows the session when it's visible: the notch or a full menu
   bar can hide it, and from macOS 26 it can be turned off (README, Can't
   see the icon?). So does macOS's screen-recording indicator, which
   can't be turned off but is out of view whenever the menu bar is
   hidden (in full screen, or with the menu bar set to hide
   automatically). The entry's client is marked `(via this Mac)`, unless
   the program relays through another host it can reach, such as
   `ssh -A laptop ssh mac …` with the owner's agent; then it shows that
   host, perhaps the owner's own laptop.
2. **A debugger forging an ancestor.** When a debugger detaches
   (`PT_DETACH`), macOS hands the process back to its first parent by
   plain PID, which may name another process by then. A program of the
   owner's that may debug other processes can forge a parent link.
   Planned: compare unique process IDs (`p_puniqueid` with `p_uniqueid`),
   `Sources/SashwirePOSIX/ProcessAncestry.swift:142-149`.
3. **When the peer's identity is read.** macOS reports the process that
   last used the peer's end of the socket when the token is read, even
   by a write that failed. The app reads it as soon as `accept` returns,
   one thread hop later, before it reads anything from the connection.
   The user check keeps other users out whatever the timing. The CLI
   reads the app's end as the connection is made and again once the
   app's hello is in, and both must name the same Sashwire.app process.
   It used to read only the first (found and fixed after the review):
   a program of the owner's could listen on a socket of its own,
   start the real app with that socket as standard error and
   `OS_ACTIVITY_DT_MODE=YES`, so that the app's log lines marked it,
   move the socket to the real path, and get the CLI's hello, client
   label, keys and pastes. What is left is the time between the CLI's
   connect and its first reading. A program of the owner's can stretch
   it: stop the CLI with `SIGSTOP`, or slow it with `setpriority`
   (`PRIO_DARWIN_BG`) on a busy CPU. In that time a child of the
   program accepts the connection, hands it to the program, writes the
   hello and `exec`s the real app; both readings then name the real
   app, and the program, which kept the connection, reads what the CLI
   sends. A pause of 300 ms is enough. Each try the program loses shows
   the SSH user that the program on the socket isn't Sashwire.app. A
   program that can do this can already hook every SSH session as the
   owner, through `~/.ssh/rc` or the shell's startup files, and run its
   own code in place of `sashwire` (Known limit 1). The app's own check
   at start also reads a live listener once: a program marked by a real
   copy of the app, as above, can make a starting Sashwire.app quit as
   if another copy were running (`AppServer.refusal`). That only stops
   the app.
4. **The off switch stops `sashwire`, not a shell.** The app reads the
   switch from Sashwire's defaults once, at launch, and keeps it in
   memory: only the menu changes it, and a stored value that isn't a
   Bool (or 0 or 1) reads as off. So turning it off stops `sashwire`
   sessions, the running ones and new ones. But any program of the
   owner's, including one in an SSH session, can write the defaults,
   and nothing stored reads as on, so that a fresh install works.
   Someone with a shell as the owner can change the stored value, quit
   the app and start it again; a CLI starts it if it isn't running. The
   person at the Mac may notice, if the icon is visible at all (the
   notch or a full menu bar can hide it, and from macOS 26 it can be
   turned off): it is gone for about a second, and the menu shows the
   switch on when opened. A changed value also takes effect at any later
   ordinary launch (at login, after a restart, or when Sparkle or setup
   relaunches the app), with nothing unusual to see (found by the
   review).
5. **Clicks land on whatever is on top.** The capture shows the shared
   window alone. A window of another app above it, such as a floating
   panel, takes the click, and the remote viewer can't see it. Releases
   and drags are posted without a focus check.
6. **Focus can change after the check.** If the person at the Mac clicks
   another window between the check and the key, the key lands there.
7. **Only three shortcuts are blocked.** Lock Screen, Log Out and Force
   Quit, by US key position; on another layout they may get through.
   Other system shortcuts, such as Spotlight and Mission Control, work.
   An SSH user can open System Settings and click through what it allows
   without an admin password.
8. **A paste is typed.** Return in a paste types Return, so a paste of
   several lines into a shell on the Mac runs each line.
9. **Posted keys are ordinary events.** A program with Input Monitoring
   sees them as it sees typed keys.
10. **Titles with remote viewing off.** `sashwire list` still lists
    windows, with their titles, and installed apps. The list also
    carries titles of windows that aren't on screen, such as a minimised
    chat.
11. **Opening apps.** Any app in `/Applications`, `/System/Applications`,
    their `Utilities` folders, and `~/Applications`, which an SSH session
    can write. Putting an app there and opening it gives no more than
    `open` over SSH. Opened apps don't get Sashwire's permissions.
12. **The client address is the last hop, and `(via this Mac)` proves
    nothing.** The menu shows where the session's connection to this Mac
    comes from. A session through a jump host shows the jump host. Any
    SSH user can relay through this Mac itself and show as
    `(via this Mac)`: with `ssh -J owner@mac owner@localhost` (macOS
    allows TCP forwarding by default), with `ssh -L 2222:localhost:22`
    then `ssh -p 2222 localhost`, or through any local tunnel. The mark
    says where the connection came from, not who is at the Mac. The
    address also relies on launchd holding port 22 for Remote Login. If
    Remote Login is moved to another port, a session may listen on
    `*:22` itself (`ssh -R '*:22:…'`, where `GatewayPorts` allows it)
    and accept a connection from an address of its choosing. While it
    holds that listener its client isn't verified, but one that cancels
    the forward after accepting isn't caught. When the connection can't
    be read, for example when the SSH server listens on another port or
    a macOS update changes its processes, the menu shows the address in
    the CLI's `SSH_CONNECTION`, which the SSH user sets, marked
    `(unverified)`. The session's process is found by the ancestry walk,
    so Known limit 2 applies to it too. (Found by the review: the
    forged address is fixed; the relay is not.)
13. **Updates can be held back.** Sparkle keeps its settings, such as
    automatic checks and skipped versions, in Sashwire's defaults. A
    program of the owner's can also keep a connection open, which
    postpones an install. The update site, or whoever holds the
    release's R2 token, which can write the update bucket, can withhold
    updates: serve no feed, an older signed release (which Sparkle won't
    install over a newer one), or, to signed-feed copies, a feed whose
    signature fails or is missing, which stops their update checks. The
    token can't install code: the feed and the zips are signed.
    After 20 days of failed checks Sparkle falls back
    (`SUSignedFeedFailureExpirationInterval` at its default): it installs
    a zip signed with the update key again, but shows none of the feed's
    release notes or links. Earlier copies (0.4.0) don't check the
    feed's signature, so for them the site can still put its own text in
    Sparkle's window until they update. Workers Builds' account token,
    shared by every Worker in the Cloudflare account, stays reachable by
    whoever can push to the site's repository: that's only the owner's
    GitHub account, as releases no longer push there (CAS-101).
14. **Connections aren't limited.** A program of the owner's can make the
    app check many peers at once. The app holds up to 8 refused peers
    open, each for up to 5 seconds, and closes any more at once. Each
    held refusal counts as a connected CLI for `UpdateGate`, postponing
    an install (Known limit 13), until it ends.
15. **Any Developer ID build passes.** The app takes any CLI signed
    with the team's Developer ID certificate that runs with the hardened
    runtime and has none of the entitlements `get-task-allow`,
    `disable-library-validation` and `allow-dyld-environment-variables`.
    That includes older releases and dev builds, which `build_app.py`
    signs with the same identity and no entitlements; the hello's
    protocol version keeps out ones that speak another version. Apple
    Development builds, builds without the hardened runtime and builds
    with any of those three entitlements are refused (since the
    review). Nothing checks that the CLI is notarized, and no other
    entitlement is checked. The CLI checks the app's certificate but not
    its runtime or entitlements: a Developer ID app that lets code in
    would lend its own Screen Recording and Accessibility to that code
    directly, which no check by the CLI can stop.
16. **Releases run on GitHub's machines.** `build` and `release` run on
    GitHub's `xcode-27` image, `github-release` on `ubuntu-24.04`, each
    on a new virtual machine that GitHub discards when the job ends; no
    job of any workflow runs on a machine of the owner's. The keys are
    secrets of the `release` environment: GitHub holds them, and gives
    them only to the `release` job of a run for a `v*` tag, which only the
    admin may push. There they meet a fresh macOS machine, where the
    job's user is an administrator with sudo and no password. So the
    release trusts GitHub: how it keeps the secrets, its images and the
    tools on them, and its runner. A fork's pull request gets no secret:
    a fork's runs get none, and CI runs pull requests with read-only
    access.
    What the split gives: SwiftPM compiles and runs the packages'
    manifests and plugins only in `build`, which holds no key, and
    `build`'s machine is gone before `release` starts, so nothing it
    leaves (in the home, temporary or cache folders, a process, a
    `~/.gitconfig`) reaches `release`. Only the archive it uploads does,
    checked against the SHA-256 `build` recorded. That shows the archive
    unchanged from `build`'s hash, not that the build was sound: package
    code in `build` decides what is built, and `release` signs and
    notarizes it.
    Within `build`, SwiftPM sandboxes plugins, but they may still write
    the user's temporary folder (`$TMPDIR`, where xcrun keeps the lookup
    cache that names the tool it runs) and its per-user cache folder
    (Clang's module cache, and `com.apple.DeveloperTools`, which holds
    Xcode's plug-in caches and cached specifications). So `build` skips
    xcrun's cache (`xcrun_nocache`, for `/usr/bin/python3`, `git`,
    `strip` and swift's own lookups), and each lookup runs `xcodebuild
    -find` (and `-version`) instead, which reads those Xcode caches:
    `xcodebuild`'s library validation keeps them from loading code into
    it, and whether they can change what it finds is untested. Swift and
    Apple's other tools may read per-user caches not named here. All of
    that can change only what `build` builds, which package code decides
    anyway.
    `release` runs no SwiftPM and builds nothing, on a machine where no
    package code ran. Before the keys it runs the pinned checkout and
    download actions and the tag's scripts, which fetch Sparkle's
    `sign_update` from Sparkle's archive, checked by SHA-256 and code
    signature (CAS-105). While the keys are on the runner, only the tag's
    scripts, the image's tools they run and `sign_update` run, and no
    action; a tool on GitHub's image that misbehaves then could read
    them.
    A public repository's artifacts can be downloaded by anyone who can
    read it: `build`'s holds the unsigned app, `release`'s the zip and
    feed it published, and neither holds a key.
    `release.py`'s work folder is in the job's temporary folder and goes
    with its machine, so a release that fails from `upload zip` on can't
    be finished by hand from it: if the bucket holds the zip but the
    feed doesn't list it, the next version goes out instead
    (RELEASING.md, Reading a failure).
17. **The timing line hints at typing, live.** Anyone streaming the
    Mac's debug log while a session runs, for example with
    `log stream --level debug`, sees a summary every 5 seconds: when
    typing happened, and roughly how much, since each key that shows on
    screen usually draws a frame (frames drawn). It holds no count of
    inputs, key presses or round trips (since the review). Nothing is
    written to disk unless someone turns on debug persistence for the
    subsystem `org.vinnyt.sashwire.cli`.
18. **A lost update key strands signed-feed copies.** A leaked key can
    be changed with the usual zips: one release carries the new public
    key, with its zip and feed signed with the old one, which installed
    copies check them with; later releases sign with the new key
    (RELEASING.md, If something is lost or leaked). Until a copy
    installs that release, the leaked key still signs updates it
    accepts. A signed-feed copy that hasn't installed it when the next
    release ships can't update itself again, since that release's feed
    and zip are signed with the new key; so the release that changes
    keys stays the newest for at least 20 days. A lost key can sign
    nothing installed copies accept. Past Sparkle's 20-day fallback,
    signed-feed copies take a new key only from a disk image (dmg)
    signed with the team's Developer ID
    (`SUVerifyUpdateBeforeExtraction`), which the release can't make
    yet; until it can, their users must download a release by hand.
    Earlier copies take a new key from a zip whose app the team signed.
19. **A paste's end is the terminal's to guard** (CAS-98). Sashwire
    types everything between the terminal's paste markers (`ESC[200~`
    and `ESC[201~`) as text. If the pasted text holds the end marker
    itself, the paste ends there and the rest is read as input.
    Keeping the marker out is the terminal's job, and as of
    7 December 2026 (read from each one's source): Ghostty 1.3.0 and
    later turns ESC in a paste into a space, and Kitty removes the
    marker and asks before pasting control codes. Ghostty 1.2.3 and
    earlier only asks first; WezTerm removes the marker once, so a
    nested one can survive; iTerm2 wasn't checked. In those, paste only
    text you trust.

    Sashwire's paste guard (CAS-99) is a second layer. From a paste's
    end until no input has arrived for 50 ms, the only keys that pass
    are text, releases without Cmd, Ctrl or Option, and, when the window
    reads, Return and Tab without Shift, which a paste types there
    anyway (Known limit 8). When the picker, the help or the probe
    reads, Return and Tab are dropped too, as Return chooses in the
    picker. Every other key is dropped, the prefix and Esc among them,
    and so is the mouse. Any input arriving keeps the guard up, so bytes
    the parser makes nothing of, such as an OSC string, can't push a key
    past it while they keep coming. But a large paste arrives in bursts
    about one round trip apart, as TCP ramps up after the link sat idle:
    on a link with a round trip of about 50 ms or more, input placed
    right after a gap between bursts gets through, and so does all of a
    rest that comes after 50 ms with no input, whatever held it back.
    Text in the rest is always typed, and, in the window, Return and
    Tab. Text right after a paste's end can also answer the picker's
    same-window question, which only moves or shows the window the
    person chose there; a paste itself never answers it. So the guard
    narrows what a forged end can do; the terminal's filter is the
    defence. The guard has costs a person can notice.
    Input that keeps arriving from the paste's end on, such as a drag or
    a held arrow, is dropped until it pauses for 50 ms. In the picker or
    the help, so is a Return within 50 ms of the latest input, which can
    be the person's own key releases after Cmd-V. A mouse button let go
    while guarding stays down on the Mac: the next click's down is
    ignored and its up lands at that click, so a drag begun before the
    paste ends where the person next clicks. A key held with Cmd, Ctrl
    or Option and let go while guarding stays down until it is pressed
    again. A focus loss the terminal reports lets both go.
