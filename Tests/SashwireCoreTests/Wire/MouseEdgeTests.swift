import Foundation
import Testing

@testable import SashwireCore

// CAS-110 review 2, Important 2: the CLI marks a drag or release whose
// pointer was past the picture's edge, sent clamped to it. The mark is an
// optional key, left out when unmarked, so the protocol keeps its
// version: an app that predates the key ignores it, and an event from a
// CLI that predates it decodes unmarked.
@Suite("Mouse events past the edge", .timeLimit(.minutes(1)))
struct MouseEdgeTests {
    // The key as a marked event's sorted body carries it.
    private static let markedKey = #","edge":"past""#

    // The mouse fields of an app that predates the mark.
    private struct PriorMouseEvent: Decodable, Equatable {
        let windowID: UInt32
        let x: Double
        let y: Double
        let button: MouseButton
        let action: MouseAction
        let scrollX: Int16
        let scrollY: Int16
        let modifiers: Modifiers
    }

    private static func event(_ action: MouseAction, isPastEdge: Bool) -> MouseEvent {
        MouseEvent(
            windowID: 7, x: 1599, y: 40, button: .left, action: action, scrollX: 0, scrollY: 0,
            modifiers: [.shift], isPastEdge: isPastEdge)
    }

    private static func body(of event: MouseEvent) throws -> String {
        try #require(String(bytes: try unvalidatedBody(.input(.mouse(event))), encoding: .utf8))
    }

    @Test("a drag or release marked past the edge round-trips", arguments: [MouseAction.drag, .up])
    func markedRoundTrips(action: MouseAction) throws {
        let event = Self.event(action, isPastEdge: true)

        #expect(event.isPastEdge)
        #expect(try Self.body(of: event).contains(Self.markedKey))
        try expectRoundTrip(.input(.mouse(event)))
    }

    @Test("an unmarked event is sent as before, with no edge key")
    func unmarkedLeavesKeyOut() throws {
        let event = Self.event(.up, isPastEdge: false)

        #expect(!event.isPastEdge)
        #expect(try !Self.body(of: event).contains("edge"))
    }

    @Test("an event from a CLI that never marks decodes unmarked")
    func priorCLIDecodes() throws {
        let marked = try Self.body(of: Self.event(.up, isPastEdge: true))
        let prior = marked.replacing(Self.markedKey, with: "")
        var decoder = try decoderAfterHello()

        decoder.append(framed(type: .input, body: Data(prior.utf8)))

        #expect(try decoder.next() == .input(.mouse(Self.event(.up, isPastEdge: false))))
    }

    @Test("an app that predates the mark reads a marked event, ignoring it")
    func priorAppDecodes() throws {
        let marked = try JSONEncoder().encode(Self.event(.drag, isPastEdge: true))

        let prior = try JSONDecoder().decode(PriorMouseEvent.self, from: marked)

        #expect(
            prior
                == PriorMouseEvent(
                    windowID: 7, x: 1599, y: 40, button: .left, action: .drag, scrollX: 0,
                    scrollY: 0, modifiers: [.shift]))
    }
}
