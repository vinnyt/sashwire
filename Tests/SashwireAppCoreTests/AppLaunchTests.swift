import SashwireAppCore
import SashwireTestSupport
import Testing

@Suite("App launch")
struct AppLaunchTests {
    // What `run` does when `descriptors` answer as they do: the calls made
    // by the time `start` ran (nil if it never ran), and any error thrown.
    private static func launch(_ descriptors: FakeDescriptors) -> (
        atStart: [FakeDescriptors.Call]?, error: (any Error)?
    ) {
        var atStart: [FakeDescriptors.Call]?
        do {
            try AppLaunch.run(descriptors: descriptors) {
                atStart = descriptors.calls
            }
        } catch {
            return (atStart, error)
        }

        return (atStart, nil)
    }

    @Test("standard input, output and error go to /dev/null, in that order, before the app starts")
    func silencedBeforeStart() {
        let descriptors = FakeDescriptors(null: 7)

        let (atStart, error) = Self.launch(descriptors)

        #expect(error == nil)
        #expect(
            atStart == [
                .openNull, .duplicate(7, onto: 0), .duplicate(7, onto: 1), .duplicate(7, onto: 2),
                .close(7),
            ])
        #expect(descriptors.calls == atStart)
    }

    // The launcher left that descriptor closed, so /dev/null took it.
    @Test("/dev/null opened as one of the three stays open", arguments: [Int32(0), 1, 2])
    func nullAmongStandard(null: Int32) {
        let descriptors = FakeDescriptors(null: null)

        let (atStart, _) = Self.launch(descriptors)

        #expect(
            atStart == [
                .openNull, .duplicate(null, onto: 0), .duplicate(null, onto: 1),
                .duplicate(null, onto: 2),
            ])
    }

    @Test("the app doesn't start when /dev/null can't be opened")
    func openFailureStops() {
        let descriptors = FakeDescriptors(failing: .openNull)

        let (atStart, error) = Self.launch(descriptors)

        #expect(error is FakeDescriptors.Failure)
        #expect(atStart == nil)
        #expect(descriptors.calls == [.openNull])
    }

    @Test("the app doesn't start when a descriptor can't be pointed at /dev/null")
    func duplicateFailureStops() {
        let descriptors = FakeDescriptors(null: 7, failing: .duplicate(onto: 1))

        let (atStart, error) = Self.launch(descriptors)

        #expect(error is FakeDescriptors.Failure)
        #expect(atStart == nil)
        #expect(
            descriptors.calls == [
                .openNull, .duplicate(7, onto: 0), .duplicate(7, onto: 1), .close(7),
            ])
    }
}
