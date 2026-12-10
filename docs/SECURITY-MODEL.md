# Security model

Sashwire.app holds two macOS permissions most programs never get:
Screen Recording and Accessibility. With them it can see any window and
type into any app. The `sashwire` command-line tool asks it to do both,
over a local socket, from an SSH session. This page says what that must
not let anyone do, who might try, where the trust lines run, which code
holds each line and which test pins it, and what Sashwire can't stop.

To report a problem, see [SECURITY.md](../SECURITY.md). A security
review was done in December 2026; the defences it led to are marked
"since the review" below. Paths are relative to the repository root.
Line numbers refer to this tree; update them when the cited file
changes.

## What it protects

- **The screen.** What other apps show. Only a window the owner's SSH
  session asks for is captured, only while remote viewing is allowed,
  and only a window Sashwire would list.
- **Control of the Mac.** Keys and clicks Sashwire posts go to the
  shared window only, and keys only while that window is focused.
- **The person at the Mac.** They can see when anything is shared, and
  stop it.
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
person at the Mac informed (the menu bar icon and macOS's own
screen-recording indicator) and gives them a switch that refuses
showing, launching and input. Those are signals and a setting, not a
wall: see Known limits 4, 5 and 7.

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
job, after the `build` job has ended. CI runs pull requests on GitHub's
runners, never on the owner's Mac (since the review), with read-only
access and no secret. What is left: a fork's pull request can change a
workflow to ask for a release runner, which GitHub's approval setting,
the owner and `serve`'s checks keep off (Known limit 16).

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
   text. Input goes to one window, the shared one.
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
| A paste is typed as text, at most 4096 characters | `Sources/SashwireCLI/InputForwarder.swift:102` | `InputForwarderTests.PasteAndScroll.pasteCapped` |
| From a paste's end until no input has arrived for 50 ms, and any read while guarding restarts that, the only keys that pass are text (Shift allowed), releases without Cmd, Ctrl or Option, and, when the window reads, Return and Tab without Shift. When the picker, the help or the probe reads, Return and Tab are dropped too. Every other key and all mouse input is dropped; pastes, focus changes and the terminal's replies pass. The probe, the help, the picker and the window all read behind it | `Sources/SashwireCore/Terminal/PasteGuard.swift:54`, `:58-69`, `:90-98`, `:137-169`; `Sources/SashwireCLI/ShowFlow+Input.swift:46`, `:54-56`, `:84`; `Sources/SashwireCLI/ShowFlow+Detection.swift:74-75` | `PasteGuardTests.dropped`, `.typable`, `.returnAndTab`, `.releases`, `.paddedRest`; `PasteGuardFuzzTests.injectedInput`; `ShowFlowInputTests.AfterPaste`; `PasteGuardReadersTests` |
| The CLI reads one environment variable, `SSH_CONNECTION`, as a display label. The menu shows it only when the session's own connection can't be read, marked `(unverified)` (since the review) | `Sources/sashwire/main.swift:9`, `:18`; `Sources/SashwireCore/Wire/ClientInfo.swift:31-47`; `Sources/SashwireAppCore/MenuText.swift` (`shownClient(_:)`) | `ClientInfoTests`; `MenuTextTests.reportedLoopbackNotMarked`, `.reportedMarked` |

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
| A refused peer gets only the hello and the reason. It is held open, unread, so the CLI can still check who sent them, until it hangs up or 5 seconds have passed; at most 8 are held at once, and any more are closed at once | `Sources/SashwireAppCore/AppSession.swift:89-95` (`run`), `:127-156` (`refuse`, `holdThenClose`); `Sources/SashwireAppCore/HeldRefusals.swift`; `Sources/SashwirePOSIX/FileDescriptorStream.swift` (`waitForEndOfInput`) | `AppSessionTests.sendsHelloFirst`, `.deniedPeerGetsReason`, `.unverifiablePeerDenied`; `AppSessionTests.Holding.refusedPeerHeld`, `.refusedPeerCancelled`, `.hangUpEndsHold`, `.ninthClosedAtOnce`, `.placeGivenBack`, `.cancelledPlaceGivenBack`; `HeldRefusalsTests`; `UnixSocketHangUpTests`; `MessageSocketTests.hangUpLeavesMessage` |
| Each message's header is checked (length, type, size limit, hello first and once) before its body is read; a decoder that failed drops all later input | `Sources/SashwireCore/Wire/WireDecoder.swift:38-52`, `:97-137` | `FramingTests.zeroLength`, `.unknownType`, `.oversizeControlRejectedEarly`, `.handshakeRequired`, `.unexpectedHandshake`, `.poisoned`, `.failedDecoderDropsInput` |
| Limits: 1 MiB control messages, 64 MiB frames, 8192-pixel sides, 1024 rectangles, 4096-byte strings, 4096 list entries | `Sources/SashwireCore/Wire/WireLimits.swift:5-37` | `ControlMessageTests.countLimitsEnforced`, `.longStringRejected`; `FrameMessageTests.overMaxDimension`, `.tooManyRects`, `.rectOutsideFrame`, `.pixelCountMismatch` |
| Reads are bounds-checked without overflow; frame sizes are bounded before they are multiplied | `Sources/SashwireCore/Wire/ByteReader.swift:40-54`; `Sources/SashwireCore/Wire/Frame.swift:131-141`, `:162-192` | `ByteReaderTests.bytesPastEndThrows`, `.negativeCountThrows`; `FrameMessageTests.truncatedBody` |
| Mouse positions must be finite | `Sources/SashwireCore/Wire/InputEvent.swift` | `ControlMessageTests.nonFiniteMouseRejected`, `.hugeCoordinateMalformed` |
| A message type only the app sends ends the session | `Sources/SashwireAppCore/AppSession.swift:221-222` | - |

### 3. App and other apps

| Defence | Code | Test |
|---|---|---|
| Only a window Sashwire would list can be shared: normal layer, on screen, not Sashwire's own, at least 40 points a side | `Sources/SashwireAppCore/ShareController.swift:94-105`; `Sources/SashwireAppCore/CatalogFilter.swift:116-124` | `AppSessionTests.Show.showFilteredWindowRefused`, `.showUnknownWindow`; `CatalogFilterTests.windowLookupUsesSameRules` |
| The capture size the CLI asks for is clamped to 8192 pixels a side | `Sources/SashwireAppCore/ShareController.swift:352-360` | `AppSessionTests.Show.hugePaneClamped` |
| Input goes only to the share it names, and only while remote viewing is allowed | `Sources/SashwireAppCore/ShareController.swift:73-89` | `AppSessionTests.Input.otherWindowDropped`, `.noShareDropped`, `.viewingOffRefusesInput` |
| Before each key press the shared window must be focused, checked every 20 ms for at most 300 ms; otherwise the press is dropped | `Sources/SashwireAppCore/InputInjector.swift:59-62`, `:174-231`; `Sources/SashwireAppCore/WindowMatching.swift` | `InputInjectorTests.postsWhenFocused`, `.givesUpAfterTenChecks`, `.focusDeadlineDrops`, `.lateFocusDropped`, `.unfocusedRepeatDropped`; `WindowMatchingNumberTests.otherNumberNotFocused` |
| A click outside the shared window is dropped; a release or drag is held to its edge | `Sources/SashwireAppCore/InputState.swift:224-240` | `InputStateTests.Mouse.downOutsideDropped`, `.moveOutsideDropped`, `.scrollOutsideDropped`, `.upClampsToEdge`, `.dragClamps` |
| Lock Screen, Log Out and Force Quit shortcuts are never posted | `Sources/SashwireAppCore/InputState.swift:53-61`, `:200` | `InputStateTests.blockedShortcuts`, `.blockedRepeatDropped` |
| Modifier keys' own codes are never posted, so a posted key can't leave a modifier held | `Sources/SashwireAppCore/InputState.swift:66`, `:160-176` | `InputStateTests.modifierKeyCodesDropped` |
| Typed text loses control characters and is cut to 20 UTF-16 units a key; a text-only key drops Cmd and Ctrl | `Sources/SashwireAppCore/InputState.swift:188-216` | `InputStateTests.controlTextStripped`, `.longTextCut`, `.shortcutKeyTypesNoText` |
| Held keys and buttons are released when a share stops, the switch turns off or the session ends | `Sources/SashwireAppCore/InputState.swift:133-143` | `InputStateTests.releaseAllUpsEverything`; `InputInjectorTests.Stop.stopReleasesHeld`; `AppSessionTests.InputRelease.viewingOffReleasesHeld`, `.sessionEndReleasesInput` |
| An app is opened only if a fresh scan of five folders found it, matched by folder, file name and bundle ID | `Sources/SashwireAppCore/LaunchRunner.swift:49-73`; `Sources/SashwireAppCore/InstalledAppList.swift:36-46`; `Sources/SashwireMac/FolderAppScanner.swift:81-95` | `AppSessionTests.Launch.unknownBundle`; `InstalledAppListTests.findsBundle` |

### 4. App and the person at the Mac

| Defence | Code | Test |
|---|---|---|
| The menu lists each share with its app, title and SSH client, cleaned like terminal text | `Sources/SashwireAppCore/MenuText.swift` (`shareLine(_:)`, `shownClient(_:)`) | `MenuTextTests.shareLine`, `.hostileText` |
| The SSH client's address comes from the session, not the CLI, so the CLI can't forge it (Known limits 2 and 12 give what still can): the one TCP connection on local port 22 held by the owner's SSH server process just below the nearest root one in the checked ancestry, read while its PID still names the process walked. Only launchd, as root, accepts on port 22 while Remote Login has it, and while the session process holds a socket on port 22 with no other end the client isn't verified. An address that is loopback or one of the Mac's own is marked `(via this Mac)`, which any SSH user can get by relaying through the Mac, so it proves nothing about who is there (Known limit 12). When the client can't be read, the peer isn't refused: the menu shows the CLI's label marked `(unverified)`, never `(via this Mac)` (found by the review: the forged address is fixed, the relay is not) | `Sources/SashwireCore/Security/PeerPolicy.swift` (`sessionProcess(of:among:)`); `Sources/SashwireCore/Security/SessionClient.swift`; `Sources/SashwireAppCore/PeerFactsGatherer.swift`; `Sources/SashwirePOSIX/ProcessSockets.swift` (`tcpSockets(of:among:)`); `Sources/SashwirePOSIX/InterfaceAddresses.swift`; `Sources/SashwireMac/MacPeerVerifier.swift`; `Sources/SashwireAppCore/MenuText.swift` (`shownClient(_:)`) | `PeerPolicyTests.sessionProcessUnderRoot`, `.userStartedServerSkipped`, `.nearestRootServer`; `SessionClientTests.clientOfSSHConnection`, `.forwardsIgnored`, `.ambiguous`, `.listeningOnSSHPort`, `.loopbackIsViaThisMac`, `.ownAddressIsViaThisMac`; `PeerFactsGathererTests.clientFromSession`, `.noSessionProcess`, `.socketsUnreadable`, `.noSSHConnection`; `ProcessSocketsTests.notWalkedNotRead`, `.reusedPIDThrows`, `.otherUserRefused`; `ProcessSocketsKernelTests.ipv4Ends`, `.ipv6Ends`, `.mappedEnds`, `.listGrows`, `.socketReadFails`; `InterfaceAddressesTests.linkLocalConnectionIsOwn`; `MenuTextTests.viaThisMacMarked`, `.reportedLoopbackNotMarked`; `AppSessionTests.Show.showLabelledWithVerifiedClient`; `MacPeerVerifierTests.noClientOutsideSSH` |
| Turning remote viewing off stops every share and refuses showing, launching and input | `Sources/SashwireAppCore/SharingSwitch.swift` (`set(_:)`); `Sources/SashwireAppCore/AppSession.swift:259-262`; `Sources/SashwireAppCore/ShareController.swift:79`, `:96`, `:201` | `SharingSwitchTests.turnOff`; `AppSessionTests.Show.remoteViewingOff`; `AppSessionTests.Launch.viewingOffFirst` |
| The switch is read from the defaults once, at launch, and kept in memory: only the menu changes it, and sessions read it, not the defaults. A stored value that isn't a Bool (or 0 or 1) reads as off; nothing stored reads as on | `Sources/SashwireAppCore/SharingSwitch.swift` (`init(store:registry:)`, `RemoteViewing(stored:)`); `Sources/SashwireApp/AppDelegate.swift` (`dependencies(registry:)`) | `SharingSwitchTests.ignoresStoreChanges`, `.storedNotBool`, `.storedNothing`; `AppSessionTests.Show.storeFlipsBehindSwitch` |
| Nothing is served until setup at the Mac is finished | `Sources/SashwireAppCore/AppSession.swift:226-230` | `AppSessionTests.Setup.refusedUntilFinished` |
| Logs hold fixed text and numbers: never keys, titles, app names or pixels. The CLI's timing line is logged at debug level, which macOS doesn't keep on disk, and holds no count of inputs, key presses or round trips; it can still hint at typing to someone watching live (Known limit 17) | `Sources/SashwireMac/OSLogSessionLog.swift:18-20`; `Sources/sashwire/Adapters.swift` (`OSLogTimingLog`); `Sources/SashwireCLI/ShowTimings.swift` (`TimingSummary.line`) | `AppSessionTests.neverLogsTitles`; `AppSessionTests.Input.neverLogsInput`; `SessionEventTests.descriptions`; `ShowTimingLogTests.noTitles`; `ShowTimingsTests.noInputCounts` |
| Install Command-Line Tool runs fixed commands with the helper's path quoted for the shell and AppleScript, and replaces only a link to a Sashwire.app helper | `Sources/SashwireAppCore/ToolInstall.swift:155-186`, `:229-280` | `ToolInstallTests.plan`, `.commandsExact`, `.pathsQuoted` |

### 5. App and update site

| Defence | Code | Test |
|---|---|---|
| Every build carries the update key's public half; only a release build has a feed, and installs only after asking | `scripts/sparkle_bundle.py:51-63` | `test_sparkle_bundle.py::test_only_a_release_feed_adds_the_feed`; `test_build_app.py::test_dev_build_never_checks_for_updates` |
| A release build reads only a feed signed with the update key (`SURequireSignedFeed`) and checks a zip's signature before unpacking it (`SUVerifyUpdateBeforeExtraction`); the release refuses a bundle without both (since the review) | `scripts/sparkle_bundle.py` `info_keys`; `scripts/release.py` `FEED_KEYS` | `test_sparkle_bundle.py::test_a_release_reads_only_a_signed_feed`; `test_build_app.py::test_release_build_updates_itself_from_the_feed`; `test_release.py::test_a_bundle_without_the_feed_stops_before_ditto` |
| The release signs the feed with the update key once its content is final, and refuses to publish one whose signature block is missing or doesn't count every byte before it; each release writes the feed afresh, so no old signature stays | `scripts/release_sign.py` `sign_feed`, `check_feed_signature`; `scripts/release.py` `_release` | `test_release.py::test_publishes_the_stapled_zip_and_its_feed`, `::test_a_feed_not_signed_over_all_of_it_stops_before_publishing`, `::test_the_last_feeds_signature_is_replaced`; `test_release_sign.py::CheckFeedSignatureTests` |
| Before anything is published, the release verifies the zip's and the feed's signatures, with CryptoKit's Ed25519, against the key installed copies hold: the `SUPublicEDKey` in the newest published zip (the version the bucket's feed lists), downloaded into a private temporary folder just before publishing and removed once read. The new app must carry that key, or name it as `PREVIOUS_PUBLIC_KEY` in the release that changes keys; a `PREVIOUS_PUBLIC_KEY` left set afterwards, a missing published key, or a published zip with other than one app, or an Info.plist over 1 MiB (refused unread), stops the release | `scripts/verify_sparkle.swift`; `scripts/release_sign.py` `verify_signatures`; `scripts/release_site.py` `Bucket.published_key`; `scripts/release.py` `_installed_key` | `test_verify_sparkle.py::Rfc8032Tests`, `::SignUpdateTests` (run where xcrun and `sign_update` are, as in `scripts/test.sh`); `test_release.py::InstalledKeyTests`, `::test_signatures_that_dont_verify_with_the_published_key_stop_before_publishing` |
| Once the feed is in the bucket, the release waits up to 10 minutes for the feed's URL to serve that feed byte for byte, and fails loudly if it doesn't; in CI, in a step of its own once the keys are gone, with no credential | `scripts/release_site.py` `wait_until_live`; `.github/workflows/release.yml` (Live feed) | `test_release.py::LiveFeedTests`; `test_release_workflow.py::test_the_live_feed_is_awaited_once_the_keys_are_gone` |
| Sparkle 2.10.1, pinned exactly, checks the zip's EdDSA signature and that the new app is signed by the same team, and refuses a downgrade; in a release build it checks the feed's signature too | `Package.swift` (Sparkle `exact: "2.10.1"`) | - (Sparkle's own) |
| An update installs only while no CLI is connected | `Sources/SashwireAppCore/UpdateGate.swift:49-62` | `UpdateGateTests.busyInstallWaitsForZero`; `AppSessionTests.StopAll.stopsShareBeforeInstall` |
| A release is notarized and stapled, and Gatekeeper must accept it, before it is signed for Sparkle and published | `scripts/release_sign.py:103-117` | `test_release.py::test_gatekeeper_without_notarized_developer_id_stops_before_sign_update`; `test_release_sign.py::test_then_staples_zips_again_and_asks_gatekeeper` |
| The feed never goes back to an older version: the release reads the bucket's feed before building and again just before publishing, and replaces it only while it still has the ETag that recheck read (`If-Match`, which R2 checks atomically with the write); a feed read without a strong ETag stops the release | `scripts/release_site.py` `Bucket.check`, `Bucket.publish` | `test_release.py::test_refuses_a_version_not_newer_than_the_feeds_before_building`, `::test_a_newer_version_released_meanwhile_is_refused`, `::test_a_feed_changed_since_the_recheck_is_kept`, `::test_without_a_feed_the_feed_is_put_only_while_there_is_none`, `::test_a_feed_with_a_weak_etag_fails` |
| A published zip is never replaced: the release refuses when the bucket holds one of its version, and puts it with `If-None-Match: *`, which R2 checks atomically with the write. Each put carries its file's `Content-MD5`, so R2 refuses damaged bytes. The feed goes last, once the zip read back matches the one put byte for byte, so it never names a zip the bucket lacks. `--smoke-test` tries these requests and conditions, `If-Match` with the object's ETag and with another included, on a scratch name only | `scripts/release_site.py` `Bucket.check`, `Bucket.publish`, `Bucket.smoke_test` | `test_release.py::test_refuses_a_version_already_in_the_bucket`, `::test_publishes_the_zip_and_then_the_feed_each_with_its_type`, `::test_every_put_carries_its_contents_md5`, `::test_a_zip_put_meanwhile_is_kept_and_nothing_else_is_put`, `::test_a_zip_the_bucket_holds_with_other_bytes_stops_before_the_feed`, `::SmokeTestTests` |

### 6. Repository and release keys

| Defence | Code | Test |
|---|---|---|
| A release runs only from a `v*` tag on main; only the admin may push `v*` tags; the `release` environment admits only `v*` tags | `.github/workflows/release.yml:8-10`, `:179-184`, `:311`; rulesets "Protect main" and "Protect release tags" | `test_release_workflow.py::test_runs_only_on_v_tags_one_at_a_time` |
| SwiftPM builds in the `build` job, which has no environment, no secret and read-only access; only the `release` job, in the `release` environment, gets keys. So no key is on the runner while SwiftPM runs, and `release` runs no SwiftPM and builds nothing, so no package code (CAS-105). `build`'s plugins, sandboxed as they are, can still write the per-user temporary and cache folders, so both jobs, and every tool `release.py` runs, skip xcrun's lookup cache (`xcrun_nocache: "1"` in each job's `env`, `xcrun --no-cache` and `release.py`'s `NO_XCRUN_CACHE`, for xcrun and the tools it stands in for, such as `/usr/bin/python3` and `/usr/bin/git`); each lookup then runs `xcodebuild -find`, which reads Xcode's per-user caches (Known limit 16). `verify_sparkle.swift` runs with a new module cache in the release's work folder rather than the per-user one, removed once both signatures verify, and the work folder is in `~/.sashwire-release-work` (Release's `TMPDIR`, from CI and the Mac), in the home folder, which plugins can't write. Before any key, it fetches Sparkle's `sign_update` with `/usr/bin/curl`, over HTTPS only, from the archive SwiftPM fetches for `Package.resolved`'s Sparkle (a test checks the pinned version is that one), into a new folder only its user may read in its temporary folder. It refuses the archive unless its SHA-256 is the pinned one, before unpacking anything, and the tool unless `codesign` finds its signature intact and `sign_update`'s own (its pinned code directory hashes: Sparkle signs it ad hoc, with no team ID); `release.py` checks that signature again in its preflight and just before each use, and refuses a link or a file in `.build`, `.build` resolved too. When a job ends, the runner stops every process that still carries its `RUNNER_TRACKING_ID`, which the release tools and `scripts/test.sh` keep. `build`'s last step, after a failure or a cancel too, once Runner user has passed, first refuses a checkout path that could match more than the job's checkout (empty, relative, `/`, one folder deep, with a character outside ASCII letters, digits, `.`, `_`, `-` and `/`, such as a newline, with an empty, `.` or `..` folder, the home folder or above it, or not a git checkout), one reached through a symbolic link, and a checkout not at `GITHUB_SHA`. Then it stops the job's processes that lost the variable but name a file in the checkout in their arguments (the runner user's only, the path matched as a fixed string, nothing picked by name), as `swift build` does through `--scratch-path`, and fails the job if any is left. Compiler jobs may not name it (`swift-driver` hands `swift-frontend` a response file); they keep the variable. Its tests run it only with stand-ins for `ps`, `sleep` and `kill`, and refuse to run it otherwise. Each job has a just-in-time runner of its own, and before each, `runner_session.py` boots out the runner user's launchd domain, stops every process the user runs, and starts no job while one comes back within 11 seconds or the user has a crontab. What a build leaves in the runner user's home, and the other jobs that may run between `build` and `release`, are Known limit 16. `release` builds nothing: it signs the archive `build` uploaded only once its SHA-256 matches the one `build` recorded and its top level holds two regular files and a folder, no link, checked before any key is written. That shows the archive is unchanged from `build`'s hash to that check, not that the build was sound or that the unpacked folder stays so. Before the first key it also stops any Swift Build or Xcode build service the runner's user still runs. `release`'s own steps before the keys (checkout, the downloads) share its job, so nothing reaps what they leave. No action runs while a key is on the runner; keys go into a temporary keychain and private files, created after `umask 077`, and are removed even after a failure (CAS-102) | `.github/workflows/release.yml:44-305`, `:318-324`, `:432-443`, `:457-484`, `:493-501`, `:527-598`, `:625-626`, `:637-646`; `scripts/sparkle_tools.py` `fetch`, `check_tool`; `scripts/release.py` `NO_XCRUN_CACHE`, `_preflight`, `_release`, `verifier`, `main`; `scripts/release_sign.py` `XCRUN`; `scripts/build_app.py:101`, `:221-234`; `scripts/test.sh:6-14`; `scripts/runner_session.py` (`Session.stop_processes`, `Session.refuse_scheduled_work`) | `test_release_workflow.py::test_the_build_job_holds_no_key`, `::test_only_the_release_job_holds_secrets`, `::test_the_build_uploads_only_what_prebuilt_takes`, `::test_the_build_job_stops_its_processes_last`, `::test_the_build_is_checked_before_any_key_is_written`, `BuiltAppStepTests`, `::test_the_release_job_builds_nothing`, `::test_the_release_job_runs_no_swift_package_code`, `::test_sparkle_tools_are_fetched_and_checked_before_any_key`, `::test_no_action_runs_while_a_key_is_on_the_runner`, `::test_secret_files_are_private_and_written_after_the_build`, `::test_every_key_file_is_written_after_umask_077`, `::test_the_write_check_catches_every_way_to_write_a_file`, `::test_cleanup_always_runs_and_removes_every_secret`, `::test_build_services_are_stopped_before_any_key_is_written`, `::test_steps_that_always_run_wait_for_the_runner_user_step`, `::test_no_step_reads_xcruns_cache`, `::test_the_release_keeps_its_work_in_the_home_folder`, `MacFallbackTests`, `StopStepTests`, `StopStepTemporaryFolderTests`; `test_runner_session.py` `StopProcessesTests`; `test_build_app.py::test_passes_the_runners_tracking_id_when_set`, `::test_build_commands`; `test_test_sh.py::CleanEnvironmentTests`; `test_sparkle_tools.py::PinTests`, `FetchTests`, `CheckToolTests`, `SwiftPMCopyTests`, `SparklePackageTests`; `test_release.py::test_refuses_a_sign_update_signed_otherwise_before_building`, `::test_refuses_a_link_to_sign_update_before_building`, `::test_refuses_swiftpms_sign_update`, `::test_sign_update_is_checked_after_the_build_before_each_use`, `::test_a_sign_update_changed_during_the_build_is_never_run`, `::test_every_xcrun_call_skips_its_cache`, `::test_the_verifier_gets_a_new_module_cache_of_its_own`, `::test_the_module_cache_is_removed_once_verified`, `::test_a_module_cache_made_meanwhile_is_refused`, `::test_refuses_sign_update_in_a_linked_swiftpm_folder`, `::test_the_work_folder_is_made_after_the_build`, `::test_runs_nothing_from_swiftpms_folder`, `::test_takes_no_tool_from_swiftpms_folder` |
| The update bucket's R2 token (Object Read & Write, that bucket only) reaches the release only as a curl config file only the runner's user can read, written only once each value is lowercase hex of R2's lengths, which nothing that would corrupt the config is. Only curl reads it (`--config`, after `--disable`, over HTTPS only): never on a command line, in an environment or in the script, and no failure shows it. The release refuses a config others may read. Nothing reaches the site's repository (CAS-101) | `.github/workflows/release.yml` (Key files, Release, Clean up); `scripts/release_site.py` `Bucket._request`, `_check_auth` | `test_release_workflow.py::test_the_bucket_token_goes_only_into_curls_config`, `::test_the_bucket_token_is_checked_as_hex_before_it_is_written`, `::test_nothing_reaches_the_site_repository`; `test_release.py::test_the_token_is_never_read_and_reaches_curl_only_as_its_configs_path`, `::test_a_failed_request_never_shows_the_token`, `::test_refuses_a_token_file_others_may_use_before_any_request` |
| CI runs on GitHub's standard `xcode-27` runner, never on the owner's Mac, so a pull request's code, a fork's included, never runs there; it has read-only access and no secret. No line of `ci.yml`, comments included, names `self-hosted` or `sashwire-release`, in any case, and every job of every workflow asks for GitHub's `xcode-27` or `ubuntu-24.04`, but `release.yml`'s `build` and `release`, which ask for a release runner; the tests fail on a `runs-on` they can't read (since the review) | `.github/workflows/ci.yml:12-13`, `:19-28` | `test_release_workflow.py::test_never_runs_on_the_owners_mac`, `::test_only_the_release_jobs_run_on_the_owners_mac`, `::test_labels_refuses_a_runs_on_it_cant_read`, `::test_runs_on_githubs_xcode_27_image`, `::test_never_runs_where_a_release_does` |
| Actions are pinned to commit SHAs; checkout keeps no credentials; only `github-release` may write, and it holds no key and runs on GitHub's runner, not the owner's Mac. `build` and `release` run there as `sashwire-runner`, a standard user of their own, in a LaunchDaemon's session, so they can't open the owner's keychains, SSH keys or home, nor any other person's home, nor reach a login session. Each job's first step, before any checkout or key, stops it unless it runs as that user; in none of `admin`, `wheel`, `operator` (dsmemberutil, and `id -Gn`); with HOME `/Users/sashwire-runner`, which it must be able to list (the control); with `launchctl manageruid` 0 or its own UID; and unable to list or enter any person's home: each user's from UID 501 up or in `/Users`, from `dscacheutil`, which must list the runner's user with that HOME. It runs each tool by its absolute path; of another account it names only a home outside `/Users` it can open, with its UID, never a name or a home in `/Users`; and the steps that always run wait for it to pass. Until the owner has closed every person's home (RUNNER.md), every job stops there. Both jobs ask for the label `sashwire-release`, which only `runner_session.py`'s runners carry, and those carry no label CI's `test` job asks for: so no other runner takes a release job, and no release runner takes a CI job; `runner_session.py` starts none whose labels GitHub reports otherwise. Root runs only the copies of `runner_session.py` and `check_runner_user.py` installed in `/opt/sashwire-runner-scripts`, with the Command Line Tools' Python by its full path, with `-I -S`, and each command refuses to run from anywhere else, or while a copy, a folder above it, or anything its Python runs or imports from isn't root's and writable by root alone (for the next run: that Python has started by then). `scripts/runner_session.py` asks GitHub for one just-in-time runner per job, whose credentials take that job alone, and hands its config to root on standard input, never printed or on a command line. Root unpacks each runner afresh from the archive whose SHA-256 it pins, into a sticky folder of root's, inside a folder of root's that only the runner's user may pass through (mode 700 and an ACL); writes the config to a file only that user can read, which the daemon deletes as it starts; and runs it in a LaunchDaemon with `UserName`, `SessionCreate`, only `HOME`, `USER`, `LOGNAME`, `LANG`, `PATH` and the user's own `TMPDIR`, never at load or again; then boots it out and deletes the folder, with Ctrl-C held off, and removes the runners. Before registering any runner, `serve` reads GitHub's open runs (requested, pending, waiting, queued, in progress) and refuses, naming the run quoted for a shell, while one other than the release's own has a job a release runner would take (its runs-on labels all among `self-hosted` and `sashwire-release`, in any case, or none), or while one isn't the owner's own (its head repository the repository itself, started and any re-run by the owner), since such a run may start that job later. The release's own is a push of a `v*` tag from `release.yml`, the owner's own, with the tag there at the run's commit and no branch of its name, since GitHub names a tag as it names a branch. While root runs the jobs, `serve` lists the runners every 2 seconds and checks, by the same rules, the run of each job one of its runners takes; if the run fails them, or `serve` can't tell (a runner gone before it saw its job, no job named within 10 seconds), it closes root's input, and root, which looks at it each second and before each job, stops the job by the same cleanup as Ctrl-C and starts no other; `serve` then removes that runner. Both use only GETs, as the owner, and an API error, an answer they can't read, or none within 30 seconds stops them too (CAS-108; that this can't stop a job's first seconds is Known limit 16). `jobs`, `check` and `clear` each hold an exclusive lock, `session.lock` in root's folder (root's, mode 600, opened through no link), so `clear` can't empty the home between two jobs. Before each job it boots out the user's launchd domain and refuses while it lists a service, whatever its label, from a file not root's alone or from none, or a listing it can't read; stops the user's processes; refuses a crontab or an at job; as that user, with root's Python resolved (never the `/usr/bin/python3` shim), refuses while a volume is mounted in its home or folders, or one it mounted is anywhere, and unmounts nothing; empties its home, but for release.py's work folders, and its temporary and cache folders, each a real folder of the user's, through no link and onto no other volume, and closes the home; then does all of it again before writing the job's runner. `check` first loads a probe agent into the domain and stops unless the bootout removes it. For what a job left, the owner runs `runner_session.py clear`, which boots out each such service by its label as an argument, never through a shell, and empties the folders as before a job; each path and label either names is quoted for a shell. `release.py`'s git reads no global or system config and runs no hook or fsmonitor. `scripts/check_runner_user.py`, which `runner_session.py check` runs in that same daemon, checks the account, every person's home, the session (`manageruid`, the pasteboard, opening an app), the tools and signing in a temporary keychain set up as the release's (since the review, CAS-95; what it leaves open is Known limit 16) | `.github/workflows/ci.yml:35-37`; `.github/workflows/release.yml:13-14`, `:46-49`, `:77-170`, `:239`, `:310`, `:328-421`, `:638`, `:669-698`; `scripts/runner_session.py` (`LABELS`, `serve`, `refuse_open_runs`, `not_release`, `Watch`, `JobsChild`, `serve_stopped`, `Session.run_jobs`, `Session.exclusive`, `work`, `require_installed`, `Session.empty_home`, `Session.refuse_scheduled_work`, `Session.probe_bootout`, `Session.clear`, `shell_word`, `mounts`, `INTERPRETER`, `interpreter_paths`); `scripts/release.py` (`GIT`); `scripts/check_runner_user.py` | `test_release_workflow.py::test_only_pinned_actions_and_checkout_without_credentials`, `::test_only_github_release_may_write_and_it_holds_no_key`, `::test_github_release_runs_on_githubs_runner_one_at_a_time`, `::test_each_mac_job_first_checks_it_runs_as_the_runner_user`, `::test_the_runner_user_step_runs_each_tool_by_its_absolute_path`, `::test_steps_that_always_run_wait_for_the_runner_user_step`, `::test_never_runs_where_a_release_does`, `RunnerUserStepTests` (`::test_names_a_home_outside_users_and_why`); `test_release.py::test_git_reads_no_global_config_and_runs_no_hook_or_fsmonitor`; `test_check_runner_user.py`; `test_runner_session.py` (`::test_takes_release_jobs_and_no_ci_job`, `::test_refuses_a_runner_github_gave_other_labels`, `OpenRunsTests`, `WatchTests`, `ServeStopsTests`, `LockTests`, `StopProcessesTests`, `::test_empties_the_runner_users_home_as_that_user_before_each_job`, `::test_stops_what_emptying_the_home_left_before_the_job_starts`, `::test_the_check_first_shows_the_bootout_removes_an_agent_the_runner_user_loaded`, `::test_the_check_runs_the_python_root_runs_never_usr_bin_python3`, `::test_refuses_a_mount_in_the_runner_users_folders_and_shows_how_to_unmount_it`, `EmptyHomeTests`, `ClearTests`, `ShellWordTests`, `InstalledTests`, `::test_when_a_job_cant_start_the_owner_runs_only_fixed_commands`, `::test_the_docs_run_only_the_installed_copy_with_roots_python`, `WorkTests`) |
| Dependabot proposes a new Sparkle or action release only a week after it is published | `.github/dependabot.yml` | `test_release_workflow.py::test_waits_a_week_before_proposing_a_new_release` |
| Release tools run with a scrubbed environment, which adds only the runner's `RUNNER_TRACKING_ID` to what they need (and, for `release.py`'s tools, `xcrun_nocache=1`), and never print it. A lint refuses a workflow script line that runs a command printing the environment or every variable (`env`, `printenv`, `set`/`export`/`declare`/`typeset`/`readonly` listings, `set -x`, `shopt -so xtrace`, `ps` with environments), in any position on the line, behind wrappers such as `command`, `sudo -u root` (or `-uroot`), `timeout 5` or `sh -c` (named by path too), in a `trap` string, or found with `which`; and a shell run with `-x` or `-o xtrace`, its options read as bash reads them. Every script runs in bash, which no step overrides. It reads each line alone and ignores quoting, except that a quoted `#`, `<` or `>` is text: a check on the scripts as written, not a proof | `scripts/build_app.py:97-101`, `:193-218`; `scripts/test_release_workflow.py` `prints_environment` | `test_build_app.py::test_subprocess_env_is_scrubbed`, `::test_the_runner_adds_only_the_variables_given`, `::test_failed_tool_output_never_shows_the_environment`; `test_release_workflow.py::test_no_step_prints_the_environment`, `::test_the_environment_check_catches_every_way_to_print_it`, `::test_every_script_runs_in_bash` |
| Both programs are signed with the hardened runtime and no entitlements, so library validation is on; Sparkle is signed inside out | `scripts/build_app.py:94-95`, `:309-330`; `scripts/sparkle_bundle.py` `sign` | `test_build_app.py::test_sign_commands_exact`, `::test_dev_signing_flags`; `test_sparkle_bundle.py::test_signs_nested_code_inside_out_then_the_framework` |
| Key files and secrets are blocked at commit and in CI (gitleaks over the full history) | `.githooks/pre-commit`; `.gitleaks.toml`; `.github/workflows/ci.yml:40-53` | `test_pre_commit_hook.py::test_secret_is_blocked_by_gitleaks`, `::test_key_file_is_blocked_even_when_force_added`; `test_gitleaks_rules.py` |

## Known limits

1. **SSH to this Mac.** A program running as the owner can give itself
   SSH without a password, with a key in `~/.ssh/authorized_keys` or a
   command in `~/.zshrc` or `~/.ssh/rc`, then run
   `ssh localhost …/sashwire show <app>`. Both checks pass. The menu bar
   entry and macOS's screen-recording indicator show the session. The
   entry's client is marked `(via this Mac)`, unless the program relays
   through another host it can reach, such as `ssh -A laptop ssh mac …`
   with the owner's agent; then it shows that host, perhaps the owner's
   own laptop.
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
   person at the Mac may notice: the icon is gone for about a second,
   and the menu shows the switch on when opened. A changed value also
   takes effect at any later ordinary launch (at login, after a
   restart, or when Sparkle or setup relaunches the app), with nothing
   unusual to see (found by the review).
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
    windows, with their titles, and installed apps.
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
16. **Releases run on the owner's Mac, as the runner's own user**
    (since the review, CAS-95). The owner serves each release's `build`
    and `release` jobs by hand with `runner_session.py`.
    `github-release`, which holds no key, runs on GitHub's runner.
    `build` and `release` run only on the just-in-time runners
    `runner_session.py` starts, the only ones labelled
    `sashwire-release`. It checks that GitHub gave each exactly the
    labels it asked for, `self-hosted` and `sashwire-release` (GitHub's
    docs don't say whether it adds the default ones, an OS and an
    architecture), so none takes a job that asks for those. CI runs on
    GitHub's runners, never here. The owner's old runner, which ran CI
    as the owner, serves no workflow here; until the owner removes it
    (RUNNER.md, Removing the old runner), a job that asks for its labels
    runs as the owner, able to read the owner's keychains, SSH keys and
    home, use the owner's `gh` login, and change what the owner runs
    next. Root runs only the copies of
    `runner_session.py` and `check_runner_user.py` installed in
    `/opt/sashwire-runner-scripts`, and each command refuses to run
    while a copy or a folder above it isn't root's alone, so whatever
    runs as the owner can't change them once installed; it could still
    change what the owner installs, or the shell the owner installs from
    (RUNNER.md, Setting it up, step 4). Root runs them with the Command
    Line Tools' Python, by its full path, with `-I -S`, so it reads no
    `.pth` file, nothing from the current folder and nothing from the
    environment: Xcode's Python is in `/Applications`, which every admin
    user, and so whatever runs as the owner, can change. Each command also
    refuses while anything that Python runs or imports from (the
    interpreter, its prefix, each folder on `sys.path` and each
    site-packages folder, or the nearest folder above one not there yet)
    isn't root's alone; that Python has started by then, so the check
    finds a setup to fix before the next run, and guards none under way:
    the full path is what does. The
    runner's user can be set up any time (RUNNER.md); until it is, a
    release's jobs wait for a runner, and GitHub fails them after 24
    hours. The jobs run as `sashwire-runner`, a
    standard user, and stop at their first step otherwise (Defences, 6).
    What that guarantees: a job can't open the owner's keychains, SSH
    keys or home, nor any other person's home: it stops while it can
    list or enter one, so every person's home must be `chmod 700`
    (RUNNER.md, Setting it up, step 2). Another person's home is theirs
    to close; until they do, no job runs. A job runs in a LaunchDaemon's
    session, not the owner's login session, so it can't reach the
    owner's pasteboard, apps or windows, nor signal the owner's
    processes. Each job's runner is new and root's, reachable only by
    root and that user, and its credentials take that one job, so a job
    that copies them can't take `release` and its secrets. A job can
    still read what every local user can, and write where every local
    user can (`/tmp`, `/Users/Shared`).
    What it doesn't: the runner's user is shared by every job, and
    during `release` the job holds the Developer ID identity in a
    temporary keychain and the key files. Before each job, as that user,
    `runner_session.py` empties its home, but for release.py's work
    folders, and its temporary and cache folders (`getconf
    DARWIN_USER_TEMP_DIR` and `DARWIN_USER_CACHE_DIR`, each refused
    unless a real folder of that user's, never a link), through no link
    and onto no other volume, closes the home (mode 700), and starts no
    job while anything is left, or while a volume is mounted in the home
    or those folders, or one the user mounted is anywhere: it unmounts
    nothing. It runs that as
    the user with root's Python, resolved, never `/usr/bin/python3`, an
    xcrun shim that picks the Python to run from the user's own temporary
    folder's cache, which a job can write; and then checks the user's
    launchd domain, processes and scheduled work again, before the job's
    runner and config are written. So SwiftPM's caches, the user's
    preferences
    (its keychain search list among them), a LaunchAgent, or a
    `~/.gitconfig` whose hook or `core.fsmonitor` would run in
    `release`'s checkout don't reach the next job. `release.py`'s git
    also reads no global or system config and runs no hook or fsmonitor
    (`GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`,
    `core.fsmonitor=false`, `core.hooksPath=/dev/null`). What still
    carries over: the work folders, which `release` makes afresh and a
    later job could change before the owner copies one; the per-user
    folder next to the temporary and cache ones (`DARWIN_USER_DIR`); what
    the user can write outside its home, such as `/tmp` and
    `/Users/Shared`; and a service a job loaded from a file only root can
    change, such as one of Apple's in `/System`, which the bootout should
    remove: after it, `runner_session.py` refuses any service in the
    user's domain, whatever its label, whose file (`launchctl print
    user/UID/LABEL`'s `path`) isn't there and root's alone up to `/`, or
    that names none, and a listing it can't read. Within a job, package
    code needs no escape for some of that: SwiftPM sandboxes plugins, but
    they may still write the runner user's per-user temporary folder
    (`$TMPDIR`, where xcrun keeps the lookup cache that names the tool it
    runs) and its per-user cache folder's Clang module cache, whose text
    modules name where CryptoKit's and Foundation's code is. `release` runs
    no SwiftPM and builds nothing, so no package code, and fetches
    `sign_update` from Sparkle's archive, checked by SHA-256 and code
    signature (CAS-105). Both jobs, and every tool `release.py` runs,
    skip xcrun's cache (`xcrun_nocache` for `/usr/bin/python3`, `git`,
    `strip`, `otool` and swift's own lookups, and `xcrun --no-cache`),
    and `scripts/verify_sparkle.swift` gets a new module cache in the
    work folder, which is in `.sashwire-release-work` in the home of the
    user running the release: the runner's from CI, the owner's from the
    Mac (RELEASING.md, Releasing from the Mac, step 3, which also writes
    the token and fetches `sign_update` only once the build is done).
    CI's work folders stay in the runner user's home, where a later job
    could change them; `runner_session.py work copy` copies one's files
    to the owner, as the runner's user, for finishing a release by
    hand, before another release is served (RUNNER.md, Release work
    folders). An uncached lookup runs `xcodebuild -find` (and
    `-version`), which reads Xcode's per-user caches
    (`com.apple.DeveloperTools` in the per-user cache folder, which
    holds plug-in caches and cached specifications), and plugins can
    write those. `xcodebuild`'s library validation keeps them from
    loading code into it; whether they can change what it finds is
    untested. Swift and Apple's other tools may read per-user caches not
    named here. A process that outlives its job or the build may also
    change the unpacked build after Built app checks it, the work
    folder, or `sign_update` between `release.py`'s last check and its
    use. Before each job,
    `runner_session.py` boots out the user's launchd domain, stops every
    process it runs, and doesn't go on while one comes back within 11
    seconds or the user has a crontab or an at job; cron and at are
    closed to the user. A process started as that user later by anything
    else isn't caught.
    Just-in-time runners take whichever waiting job comes first, so
    another tag's `build` may run between `build` and `release`.
    Once the repository is public, a fork's pull request can change a
    workflow to ask for `sashwire-release` (CAS-108). Its run gets no
    secret: a fork's runs get none, and the `release` environment admits
    only `v*` tags. But on a release runner its code would run on the
    owner's Mac as `sashwire-runner`, reaching what that user can
    (above), and the release's own job would wait for a runner. What
    keeps it off is GitHub's approval setting, "Require approval for all
    external contributors" for fork pull request workflows; the owner
    approving no outside contributor's run while `serve` runs, and
    reading any pull request that touches `.github/` before approving
    its run (RUNNER.md, Running it for a release); and `serve`
    registering no runner while an open run other than the release's
    own has a job a release runner would take, or isn't the owner's own
    (Defences, 6). While root runs the jobs, `serve` also checks the run
    of each job its runners take, and has root stop the job if it isn't
    the release's own; but it sees a job only once a runner has taken
    it. It looks every 2 seconds, then needs a few GETs to find and
    check the job's run, and root looks at its input once a second
    before booting the daemon out: so a job approved or queued while
    `serve` runs has its first seconds as `sashwire-runner` before it is
    stopped, which no check after the fact can take back. That is a few
    seconds as a rule; 15 to 20 if GitHub is slow to name the job
    (`serve` waits up to 10 seconds for it); and up to 30 seconds a call
    if GitHub stalls, as `serve` gives each call that long.
    What it left, the emptying before the next job meets, as above; and
    `serve` has then stopped, so the release's own job waits until the
    owner serves again. That check trusts GitHub's API for which job a
    runner took, and the owner's `gh` login, which a job on the old
    runner could use until the owner removes it (above).
    A just-in-time runner writes its credentials and work folder into
    its own folder, so that folder can't be closed to the user: it is
    sticky instead (the user can add files, and change none of root's),
    and new for each job. The runner can't update itself, and
    `--disableupdate` is `config.sh`'s, which a just-in-time runner
    never runs: `RUNNER_VERSION` must be kept current by hand (RUNNER.md,
    Updating the runner). Not yet run on a real Mac, since only the
    owner can set it up: the LaunchDaemon's session, signing in it
    (`runner_session.py check` reproduces both, and empties the home
    first, as before a job); `serve` stopping a job by closing root's
    input, through sudo, and how soon GitHub lists a runner busy and
    names its job; and emptying the user's folders, where
    something the user can't remove would stop every job until the owner
    deals with it. For what a job left, the owner runs `runner_session.py
    clear`, never a command on a name a job chose: it boots out each
    service by its label as an argument, and empties the folders as
    before a job; every path and label it or a job's refusal names is
    quoted for a shell, on one line (RUNNER.md, When a job can't start).
    Booting out the
    user's launchd domain is untried too, but `check` tries it first: it
    loads a harmless agent into the domain, as a job could, and stops
    unless the bootout removes it. The next step would be a second user
    for `release` alone, whose home no other job uses.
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
    Tab. So the guard narrows what a forged end can do; the terminal's
    filter is the defence. The guard has costs a person can notice.
    Input that keeps arriving from the paste's end on, such as a drag or
    a held arrow, is dropped until it pauses for 50 ms. In the picker or
    the help, so is a Return within 50 ms of the latest input, which can
    be the person's own key releases after Cmd-V. A mouse button let go
    while guarding stays down on the Mac: the next click's down is
    ignored and its up lands at that click, so a drag begun before the
    paste ends where the person next clicks. A key held with Cmd, Ctrl
    or Option and let go while guarding stays down until it is pressed
    again. A focus loss the terminal reports lets both go.
