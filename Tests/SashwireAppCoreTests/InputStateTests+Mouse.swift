import SashwireCore
import Testing

@testable import SashwireAppCore

extension InputStateTests {
    // Mouse events: a press or scroll is preceded by a move to its point,
    // and mapped only inside the frame; a release or drag of a held button
    // is clamped to the frame's edge.
    @Suite("Input state: mouse")
    struct Mouse {
        let start = ContinuousClock.now
        let geometry = Fixtures.inputGeometry

        @Test("a press moves the pointer to its point first")
        func downMovesThenPresses() {
            var state = InputState()

            let planned = state.plan(Fixtures.mouse(.down, .left), geometry: geometry, now: start)

            #expect(
                planned == [
                    Fixtures.postedMove(), Fixtures.postedMouse(.down, .left, clickCount: 1),
                ])
        }

        @Test("a press where the pointer already is doesn't move it, and counts clicks")
        func noMoveWhenAlreadyThere() {
            var state = InputState()
            _ = state.plan(Fixtures.mouse(.down, .left), geometry: geometry, now: start)
            _ = state.plan(Fixtures.mouse(.up, .left), geometry: geometry, now: start)

            let second = state.plan(
                Fixtures.mouse(.down, .left), geometry: geometry, now: start + .milliseconds(100))

            #expect(second == [Fixtures.postedMouse(.down, .left, clickCount: 2)])
        }

        @Test("a release carries its press's click count")
        func upCarriesClickCount() {
            var state = InputState()
            _ = state.plan(Fixtures.mouse(.down, .left), geometry: geometry, now: start)
            _ = state.plan(Fixtures.mouse(.up, .left), geometry: geometry, now: start)
            let later = start + .milliseconds(100)
            _ = state.plan(Fixtures.mouse(.down, .left), geometry: geometry, now: later)

            let up = state.plan(Fixtures.mouse(.up, .left), geometry: geometry, now: later)

            #expect(up == [Fixtures.postedMouse(.up, .left, clickCount: 2)])
        }

        @Test("a press of a button already down is dropped")
        func downOfHeldButtonDropped() {
            var state = InputState()
            _ = state.plan(Fixtures.mouse(.down, .left), geometry: geometry, now: start)

            let again = state.plan(Fixtures.mouse(.down, .left), geometry: geometry, now: start)

            #expect(again.isEmpty)
        }

        @Test("a press outside the frame is dropped")
        func downOutsideDropped() {
            var state = InputState()
            let outside = Point(x: 1600, y: 0)

            let planned = state.plan(
                Fixtures.mouse(.down, .left, at: outside), geometry: geometry, now: start)

            #expect(planned.isEmpty)
        }

        @Test("a release outside the frame is clamped to its edge")
        func upClampsToEdge() {
            var state = InputState()
            _ = state.plan(Fixtures.mouse(.down, .left), geometry: geometry, now: start)

            let up = state.plan(
                Fixtures.mouse(.up, .left, at: Point(x: 2000, y: -5)), geometry: geometry,
                now: start)

            let edge = Point(x: -1020.5, y: -80)
            #expect(up == [Fixtures.postedMouse(.up, .left, at: edge, clickCount: 1)])
        }

        @Test("a release that can't be mapped lets go where the pointer last was")
        func unmappedUpReleases() {
            var state = InputState()
            _ = state.plan(Fixtures.mouse(.down, .left), geometry: geometry, now: start)
            var empty = geometry
            empty.noteFrame(width: 0, height: 0)

            let up = state.plan(Fixtures.mouse(.up, .left), geometry: empty, now: start)

            #expect(up == [Fixtures.postedMouse(.up, .left, clickCount: 1)])
        }

        @Test("a release of a button that isn't down is dropped")
        func upWithoutDownDropped() {
            var state = InputState()

            #expect(state.plan(Fixtures.mouse(.up, .left), geometry: geometry, now: start).isEmpty)
        }

        @Test("a drag needs its button down")
        func dragNeedsHeldButton() {
            var state = InputState()
            _ = state.plan(Fixtures.mouse(.down, .left), geometry: geometry, now: start)

            let drag = state.plan(Fixtures.mouse(.drag, .right), geometry: geometry, now: start)

            #expect(drag.isEmpty)
        }

        @Test("a drag outside the frame is clamped to its edge")
        func dragClamps() {
            var state = InputState()
            _ = state.plan(Fixtures.mouse(.down, .left), geometry: geometry, now: start)

            let drag = state.plan(
                Fixtures.mouse(.drag, .left, at: Point(x: 2000, y: -5)), geometry: geometry,
                now: start)

            let edge = Point(x: -1020.5, y: -80)
            #expect(drag == [Fixtures.postedMouse(.drag, .left, at: edge, clickCount: 1)])
        }

        @Test("a press with no button is dropped")
        func noButtonDownDropped() {
            var state = InputState()

            let planned = state.plan(
                Fixtures.mouse(.down, .noButton), geometry: geometry, now: start)

            #expect(planned.isEmpty)
        }

        @Test("a move is posted at its point")
        func movePosted() {
            var state = InputState()

            let planned = state.plan(
                Fixtures.mouse(.move, .noButton), geometry: geometry, now: start)

            #expect(planned == [Fixtures.postedMove()])
        }

        @Test("a move outside the frame is dropped")
        func moveOutsideDropped() {
            var state = InputState()
            let outside = Point(x: 0, y: 800)

            let planned = state.plan(
                Fixtures.mouse(.move, .noButton, at: outside), geometry: geometry, now: start)

            #expect(planned.isEmpty)
        }

        @Test("a scroll moves the pointer to its point first")
        func scrollMovesFirst() {
            var state = InputState()

            let planned = state.plan(
                Fixtures.mouse(.scroll, .noButton, scrollY: -3), geometry: geometry, now: start)

            let scroll = PostedScroll(
                point: Fixtures.screenPoint, deltaX: 0, deltaY: -3, flags: [])
            #expect(planned == [Fixtures.postedMove(), .scroll(scroll)])
        }

        @Test("a scroll outside the frame is dropped")
        func scrollOutsideDropped() {
            var state = InputState()
            let outside = Point(x: -0.5, y: 0)

            let planned = state.plan(
                Fixtures.mouse(.scroll, .noButton, at: outside, scrollY: 1), geometry: geometry,
                now: start)

            #expect(planned.isEmpty)
        }

        @Test("modifiers held during a press are its flags")
        func flagsCarried() {
            var state = InputState()

            let planned = state.plan(
                Fixtures.mouse(.down, .left, modifiers: [.option]), geometry: geometry, now: start)

            #expect(
                planned == [
                    Fixtures.postedMove(flags: [.option]),
                    Fixtures.postedMouse(.down, .left, clickCount: 1, flags: [.option]),
                ])
        }
    }
}
