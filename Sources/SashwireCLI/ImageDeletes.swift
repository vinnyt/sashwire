/// How a pane beside another takes its images off the screen, before it
/// draws a frame whole or as it leaves its window (`ShowState.deletes`).
/// A pane that fills the terminal deletes every image either way, as 1.1
/// does, so one pane never depends on this.
///
/// A terminal that fails delete by id would leave a pane's old tiles
/// under its picker or its new placement (`d=I` ignored), or take every
/// other pane's pictures off until their windows change (`d=I` read as
/// `d=A`).
enum ImageDeletes: Equatable, Sendable {
    /// Only the pane's own ids (`a=d,d=I`, `ImageClearing.ids`): every
    /// other pane's images stay.
    case byID

    /// Every image (`a=d,d=A`), then every other pane's last frame drawn
    /// again (`ShowFlow.clearAllImages(_:)`): correct on every terminal,
    /// at the cost of bytes and a brief flash. Text stays, as `a=d`
    /// deletes images only.
    case wholeTerminal

    /// What every session uses: `.wholeTerminal`.
    ///
    /// The owner's hand check of delete by id on Ghostty, Kitty, WezTerm
    /// and iTerm2 3.7.9 or later isn't recorded yet; its results go to
    /// `docs/research/2026-12-11-delete-by-id.md`, which doesn't exist
    /// yet. Once all four terminals pass, this one constant flips to
    /// `.byID`; while any fails, it stays. Telling terminals apart, to
    /// delete by id only where it works, waits for increment 5.
    static let chosen = ImageDeletes.wholeTerminal
}
