/// The log sessions write to in Sashwire.app: every event goes on to a
/// log, and one saying a permission is missing also raises setup.
public struct SessionEventRelay: SessionLog {
    private let log: any SessionLog
    private let onPermissionMissing: @Sendable (PermissionKind) -> Void

    /// A relay that logs every event to `log`, then calls
    /// `onPermissionMissing` with the permission a `.permissionMissing`
    /// event names.
    public init(
        log: any SessionLog,
        onPermissionMissing: @escaping @Sendable (PermissionKind) -> Void
    ) {
        self.log = log
        self.onPermissionMissing = onPermissionMissing
    }

    /// Logs `event`, then raises setup if it says a permission is missing.
    public func record(_ event: SessionEvent) {
        log.record(event)
        guard case .permissionMissing(let kind) = event else {
            return
        }

        onPermissionMissing(kind)
    }
}
