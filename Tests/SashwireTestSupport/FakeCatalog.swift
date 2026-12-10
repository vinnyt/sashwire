import SashwireAppCore
import Synchronization

/// A `WindowCatalog` with fixed windows, a fixed error, or windows that
/// change from call to call. It counts the calls.
public final class FakeCatalog: WindowCatalog {
    // What each call answers, in turn; the last one repeats.
    private let answers: [Result<[CatalogWindow], CatalogError>]
    private let calls = Mutex(0)

    /// A catalog of `windows`.
    public init(_ windows: [CatalogWindow]) {
        answers = [.success(windows)]
    }

    /// A catalog that fails with `failure`.
    public init(failure: CatalogError) {
        answers = [.failure(failure)]
    }

    /// A catalog whose calls answer the lists in `sequence` in turn, the
    /// last one repeating. An empty `sequence` answers no windows.
    public init(sequence: [[CatalogWindow]]) {
        answers = sequence.isEmpty ? [.success([])] : sequence.map { .success($0) }
    }

    /// How many times `windows()` was called.
    public var callCount: Int {
        calls.withLock { $0 }
    }

    /// This call's windows, or the error.
    public func windows() async throws(CatalogError) -> [CatalogWindow] {
        let call = calls.withLock { calls in
            calls += 1
            return calls
        }
        return try answers[min(call, answers.count) - 1].get()
    }
}
