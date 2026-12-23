import SashwireAppCore

/// An `InputPosting` that records everything posted, so a test can read it
/// or wait for it.
public final class FakePoster: InputPosting {
    /// Inputs posted together, and how.
    public struct Post: Equatable, Sendable {
        /// The inputs, in order.
        public let inputs: [PostedInput]

        /// How they went.
        public let route: InputRoute

        /// `inputs` posted by `route`.
        public init(_ inputs: [PostedInput], by route: InputRoute) {
            self.inputs = inputs
            self.route = route
        }
    }

    // Each post's inputs, kept together so concurrent posts don't
    // interleave.
    private let posts = WaitableList<Post>()

    /// A poster that has posted nothing.
    public init() {}

    /// Every input posted, in order, across all posts.
    public var posted: [PostedInput] {
        posts.elements.flatMap(\.inputs)
    }

    /// Every post, in order.
    public var routed: [Post] {
        posts.elements
    }

    /// Records `inputs` and `route`.
    public func post(_ inputs: [PostedInput], by route: InputRoute) {
        posts.append(Post(inputs, by: route))
    }

    /// Returns once at least `count` inputs were posted in all, or the task
    /// is cancelled.
    public func waitForPosts(_ count: Int) async {
        await posts.wait { $0.flatMap(\.inputs).count >= count }
    }
}
