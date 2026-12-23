#if DEBUG
    import AppKit
    import SashwireCore

    // Unused here, but Xcode's canvas compiles each preview with SwiftUI's
    // design-time helpers, which explicit module builds find only if the
    // file imports it.
    import SwiftUI

    // The page model's facts are internal to SashwireAppCore; previews
    // build them as the coordinator does. Debug builds only.
    @testable import SashwireAppCore

    // Xcode previews of the setup window's pages and the drag helper, each
    // in light (left) and dark (right). Every page comes from the real page
    // model, `SetupSteps`, fed the facts setup reads in that state, so the
    // canvas shows what the app shows. The previews draw no title bar (the
    // space at a page's top is where the window's buttons sit) and play no
    // confetti.

    #Preview("Screen Recording") {
        SetupPreviews.window(.screenRecording)
    }

    #Preview("Screen Recording, Reopen offered") {
        SetupPreviews.window(.reopenOffered)
    }

    #Preview("Just reopened, held") {
        SetupPreviews.window(.held)
    }

    #Preview("Reopened, notice") {
        SetupPreviews.window(.reopened)
    }

    #Preview("Remote Login") {
        SetupPreviews.window(.remoteLogin)
    }

    #Preview("Command-line tool") {
        SetupPreviews.window(.commandLineTool)
    }

    #Preview("Command-line tool, has to move") {
        SetupPreviews.window(.commandLineToolMove)
    }

    #Preview("Accessibility, with input") {
        SetupPreviews.window(.accessibility)
    }

    #Preview("Accessibility, macOS 27.3") {
        SetupPreviews.window(.protectionOverride)
    }

    #Preview("Accessibility, chosen apps") {
        SetupPreviews.window(.chosenApps)
    }

    #Preview("Settled for chosen apps") {
        SetupPreviews.window(.settledForChosen)
    }

    #Preview("Ready") {
        SetupPreviews.window(.ready)
    }

    #Preview("Ready, has to move") {
        SetupPreviews.window(.readyMove)
    }

    #Preview("Ready, tool missing") {
        SetupPreviews.window(.readyToolMissing)
    }

    #Preview("Drag helper") {
        SetupPreviews.lightAndDark { SetupPreviews.dragHelper(.accessibility) }
    }

    #Preview("Drag helper, macOS 27.3") {
        SetupPreviews.lightAndDark { SetupPreviews.dragHelper(.protectionOverride) }
    }

    // A state of setup, as the facts it reads then.
    private enum SetupState {
        // First launch: nothing granted, Remote Login off.
        case screenRecording

        // System Settings was opened for Screen Recording, so the step
        // offers Reopen.
        case reopenOffered

        // Just reopened with Screen Recording on: the window is held on
        // its step for a moment.
        case held

        // Reopened with Screen Recording on: the notice announces it above
        // Remote Login.
        case reopened

        // Screen Recording on, Remote Login off.
        case remoteLogin

        // Screen Recording and Remote Login on, the command-line tool not
        // installed.
        case commandLineTool

        // As `commandLineTool`, on a copy running from a disk image or a
        // temporary copy macOS made.
        case commandLineToolMove

        // Once input lands: Screen Recording on, Accessibility not yet.
        case accessibility

        // As `accessibility`, on macOS 27.3 or later.
        case protectionOverride

        // As `protectionOverride`, once the person allowed only some apps.
        case chosenApps

        // As `chosenApps`, once they went on with those.
        case settledForChosen

        // Everything on.
        case ready

        // Everything on, the command-line tool skipped on a copy that has
        // to move.
        case readyMove

        // Everything on, the command-line tool skipped on a copy missing
        // it.
        case readyToolMissing

        // This Mac, as setup's tests describe it.
        private static func host(_ control: ControlPermission) -> HostFacts {
            HostFacts(
                userName: "v",
                localHostName: "Vs-Mac",
                homeDirectory: "/Users/v",
                bundlePath: "/Users/v/Applications/Sashwire.app",
                processID: 4321,
                controlPermission: control
            )
        }

        var facts: SetupFacts {
            switch self {
            case .screenRecording:
                Self.facts(.missing)
            case .reopenOffered:
                Self.facts(.missing, settingsOpened: [.screenRecording])
            case .held:
                Self.facts(
                    .ready, reach: .everyApp,
                    notice: GrantNotice(kinds: [.screenRecording], step: nil).heldAtLaunch)
            case .reopened:
                Self.facts(
                    .ready, reach: .everyApp,
                    notice: GrantNotice(kinds: [.screenRecording], step: nil))
            case .remoteLogin:
                Self.facts(.ready, reach: .everyApp)
            case .commandLineTool:
                Self.facts(.ready, reach: .everyApp, remoteLogin: .accepting)
            case .commandLineToolMove:
                Self.facts(
                    .ready, reach: .everyApp, remoteLogin: .accepting,
                    tool: .unavailable(.needsMove))
            case .accessibility:
                Self.facts(.ready, input: .available)
            case .protectionOverride:
                Self.facts(.ready, input: .available, control: .protectionOverride)
            case .chosenApps:
                Self.facts(
                    .ready, reach: .chosenApps, input: .available, control: .protectionOverride)
            case .settledForChosen:
                Self.facts(
                    .ready, reach: .chosenApps, input: .available, deferred: [.fullAccess],
                    notice: GrantNotice(kinds: [.accessibility], step: nil),
                    control: .protectionOverride)
            case .ready:
                Self.facts(
                    .ready, reach: .everyApp, remoteLogin: .accepting, tool: .installed)
            case .readyMove:
                Self.facts(
                    .ready, reach: .everyApp, remoteLogin: .accepting,
                    tool: .unavailable(.needsMove), deferred: [.commandLineTool])
            case .readyToolMissing:
                Self.facts(
                    .ready, reach: .everyApp, remoteLogin: .accepting,
                    tool: .unavailable(.helperMissing), deferred: [.commandLineTool])
            }
        }

        // Facts after the first open's probe. Input is this build's unless
        // given; the command-line tool isn't installed, and nothing is put
        // off, unless given.
        private static func facts(
            _ screenRecording: ScreenRecordingState,
            reach: ControlReach = .noApps,
            input: InputSupport = .current,
            remoteLogin: RemoteLoginState = .off,
            tool: ToolStepState = .notInstalled,
            deferred: Set<DeferrableStep> = [],
            settingsOpened: Set<PermissionKind> = [],
            notice: GrantNotice = .empty,
            control: ControlPermission = .accessibility
        ) -> SetupFacts {
            SetupFacts(
                screenRecording: screenRecording,
                reach: reach,
                input: input,
                deferred: deferred,
                remoteLogin: remoteLogin,
                commandLineTool: tool,
                settingsOpened: settingsOpened,
                notice: notice,
                host: host(control)
            )
        }
    }

    @MainActor
    private enum SetupPreviews {
        // Points between the light and the dark copy.
        private static let gap: CGFloat = 24

        // From the repository's root: Sashwire's logo, and the bundle
        // scripts/build_app.py builds.
        private static let logoPath = "docs/assets/logo-1024.png"
        private static let builtAppPath = "build/Sashwire.app"

        // This file is Sources/SashwireMac/SetupPreviews.swift.
        private static let root = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        // The window's content for `state`, on its backdrop.
        static func window(_ state: SetupState) -> NSView {
            showLogo()
            return lightAndDark {
                let page = SetupSteps.page(for: state.facts)
                let content = SetupPageView.make(
                    page, target: InertTarget.shared, action: #selector(InertTarget.chose(_:)))
                return onBackdrop(content.view)
            }
        }

        // The drag helper's card for Accessibility's page, taken from its
        // panel, which a preview can't show. Its icon is the built Sashwire.app's, if there is
        // one.
        static func dragHelper(_ control: ControlPermission) -> NSView {
            let built = root.appending(path: builtAppPath)
            let bundle =
                FileManager.default.fileExists(atPath: built.path(percentEncoded: false))
                ? built : Bundle.main.bundleURL
            let helper = DragHelperPanel(bundleURL: bundle)
            helper.explain(
                HelperText(for: .accessibility, control: control))
            let panel = NSApp.windows.first { $0.delegate === helper }
            guard let panel, let card = panel.contentView else {
                return NSView()
            }

            // The content view fills the panel, title bar included.
            panel.contentView = NSView()
            SetupViews.fix(card, width: helper.size.width, height: helper.size.height)
            return card
        }

        // Two views from `make`, light then dark, side by side.
        static func lightAndDark(_ make: () -> NSView) -> NSView {
            let views = [NSAppearance.Name.aqua, .darkAqua].map { name in
                let view = make()
                view.appearance = NSAppearance(named: name)
                return view
            }
            return SetupViews.stack(views, .horizontal, spacing: gap, alignment: .top)
        }

        // `content` on the window's backdrop, which fits it.
        private static func onBackdrop(_ content: NSView) -> NSView {
            let backdrop = SetupViews.backdrop()
            content.translatesAutoresizingMaskIntoConstraints = false
            backdrop.addSubview(content)
            NSLayoutConstraint.activate([
                content.topAnchor.constraint(equalTo: backdrop.topAnchor),
                content.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
                content.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
            ])
            return backdrop
        }

        // The page's header shows the app's icon; the preview's own app
        // isn't Sashwire, so it borrows the logo.
        private static func showLogo() {
            if let logo = NSImage(contentsOf: root.appending(path: logoPath)) {
                NSApp.applicationIconImage = logo
            }
        }
    }

    // Takes the buttons' presses, which do nothing in a preview. Buttons
    // hold their target weakly, so one lives for the whole run.
    @MainActor
    private final class InertTarget: NSObject {
        static let shared = InertTarget()

        @objc func chose(_ sender: ChoiceButton) {}
    }
#endif
