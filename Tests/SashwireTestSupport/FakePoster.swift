import SashwireAppCore

/// An `InputPosting` that records everything posted, so a test can read it
/// or wait for it.
public final class FakePoster: InputPosting {
    // Each post's inputs, kept together so concurrent posts don't
    // interleave.
    private let posts = WaitableList<[PostedInput]>()

    /// A poster that has posted nothing.
    public init() {}

    /// Every input posted, in order, across all posts.
    public var posted: [PostedInput] {
        Array(posts.elements.joined())
    }

    /// Records `inputs`.
    public func post(_ inputs: [PostedInput]) {
        posts.append(inputs)
    }

    /// Returns once at least `count` inputs were posted in all, or the task
    /// is cancelled.
    public func waitForPosts(_ count: Int) async {
        await posts.wait { $0.joined().count >= count }
    }
}
