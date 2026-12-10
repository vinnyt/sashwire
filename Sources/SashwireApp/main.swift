// Entry point for Sashwire.app. Only wiring lives here; scripts/build_app.py
// bundles this executable as Sashwire.app/Contents/MacOS/Sashwire.
import AppKit
import SashwireAppCore
import SashwireMac

// Standard input, output and error go to /dev/null before anything that
// can log starts (see AppLaunch). If they can't, the app doesn't start.
do {
    try AppLaunch.run(descriptors: SystemDescriptorCalls()) {
        let application = NSApplication.shared
        // NSApplication holds its delegate weakly; the app keeps it alive.
        let delegate = AppDelegate()
        application.delegate = delegate
        // Menu bar only, also when run outside the bundle (no LSUIElement).
        application.setActivationPolicy(.accessory)
        // Never shown; it gives the setup window ⌘C, ⌘A, ⌘W and ⌘Q.
        application.mainMenu = MainMenu.make()
        withExtendedLifetime(delegate) {
            application.run()
        }
    }
} catch {
    exit(EXIT_FAILURE)
}
