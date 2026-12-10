/// Where Sashwire's programs sit inside Sashwire.app.
public enum BundleLayout {
    /// The `sashwire` CLI's path inside the bundle, after `Sashwire.app`.
    /// `scripts/build_app.py` copies the CLI here; its tests check that
    /// this line names the same place.
    public static let helperPath = "/Contents/Helpers/sashwire"
}
