/// What the drag helper says beside Sashwire's icon.
public struct HelperText: Equatable, Sendable {
    /// What Sashwire's icon beside the text is for.
    public enum Icon: Equatable, Sendable {
        /// The person drags it into System Settings' list. VoiceOver names
        /// it `spokenName`.
        case draggable(spokenName: String)

        /// It shows which app the text is about.
        case plain
    }

    /// What to do.
    public let action: String

    /// The quieter line under `action`.
    public let hint: String

    /// What the icon is for.
    public let icon: Icon

    // For a page that lists apps with a switch each and takes Sashwire's
    // icon.
    private static let dragIn = HelperText(
        action: "Drag this icon into the list, then turn Sashwire on.",
        hint: "Already listed? Just turn it on.",
        icon: .draggable(spokenName: "Sashwire.app, drag into the list"))

    // For Screen Recording's page once Sashwire asked: it is listed there,
    // switched off.
    private static let turnOn = HelperText(
        action: "Turn on Sashwire in the list.",
        hint: "Then click Reopen Sashwire.",
        icon: .plain)

    // For System & App Protection Override, which has no switches: +
    // offers the apps that lately read whether they have control, as setup
    // does, and the app's ⓘ says what it may control. For full access,
    // macOS keeps Allow off until each item it lists was OK'd. An app
    // chosen instead starts at Ask First, which gives Sashwire nothing
    // until it is Always.
    private static let addForEntireMac = HelperText(
        action: "Click + and choose Sashwire. Click Override System Protections, then OK "
            + "beside each item, then Allow.",
        hint: "Already listed? Click ⓘ beside it. If you choose apps instead, set each to Always.",
        icon: .plain)

    private init(action: String, hint: String, icon: Icon) {
        self.action = action
        self.hint = hint
        self.icon = icon
    }

    /// The text for `kind`'s page of System Settings, on a macOS that
    /// gives the permission to control apps as `control`.
    public init(for kind: PermissionKind, control: ControlPermission) {
        switch (kind, control) {
        case (.screenRecording, .protectionOverride):
            self = Self.turnOn
        case (.accessibility, .protectionOverride):
            self = Self.addForEntireMac
        case (_, .accessibility), (_, .deviceControl):
            self = Self.dragIn
        }
    }
}
