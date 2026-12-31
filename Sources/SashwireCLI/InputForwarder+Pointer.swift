import SashwireCore

// The mouse: clicks, drags, moves and the wheel.
extension InputForwarder {
    /// The forwarder's mouse. A press, move or wheel step outside the
    /// drawn picture is dropped, and so is the later release of a button
    /// pressed there; a release or drag of a button sent down is clamped
    /// to the picture's edge, so a drag that leaves the pane still ends,
    /// and marked past it (`MouseEvent.isPastEdge`): the app lets nothing
    /// take such a point. A release that can't be mapped at all (no frame
    /// drawn, or a picture with no pixels) is sent where the button last
    /// was, marked as it was.
    struct MouseForwarding {
        private let windowID: UInt32

        /// Buttons sent down and not yet up, in the order they went down.
        private var held: [HeldButton] = []

        init(windowID: UInt32) {
            self.windowID = windowID
        }

        /// Whether a button other than `button` is down.
        func holds(otherThan button: PointerButton) -> Bool {
            held.contains { $0.button != button }
        }

        /// The actions for `report` over `pointer`, with `extra` held too
        /// (Command while super is held). Without a `pointer` only a held
        /// button's release is sent.
        mutating func forward(
            _ report: MouseReport, pointer: PointerGeometry?, adding extra: Modifiers
        ) -> [ForwardAction] {
            let mapped = MappedReport(report, over: pointer, adding: extra)
            switch report.action {
            case .press(let button):
                return press(button, mapped)
            case .release(let button):
                return release(button, mapped)
            case .motion(let button?):
                return drag(button, mapped)
            case .motion(nil):
                return move(mapped)
            case .wheel(let direction):
                return scroll(direction, mapped)
            }
        }

        /// Ups for every button sent down and not yet up, where each last
        /// went, in the order they went down.
        mutating func releaseAll() -> [ForwardAction] {
            let ups = held.flatMap { sent(.up, $0.button, at: $0.position, []) }
            held.removeAll()
            return ups
        }

        /// A down inside the picture; the button is then held.
        private mutating func press(
            _ button: PointerButton, _ mapped: MappedReport
        ) -> [ForwardAction] {
            guard let point = mapped.point(.inside) else {
                return []
            }

            let position = EdgePoint(point: point)
            if let index = heldIndex(button) {
                held[index].position = position
            } else {
                held.append(HeldButton(button: button, position: position))
            }
            return sent(.down, button, at: position, mapped.modifiers)
        }

        /// The up of a held button, clamped to the edge, or where the
        /// button last was when the report can't be mapped: the button
        /// must still go up.
        private mutating func release(
            _ button: PointerButton, _ mapped: MappedReport
        ) -> [ForwardAction] {
            guard let index = heldIndex(button) else {
                return []
            }

            let point = mapped.clamped() ?? held[index].position
            held.remove(at: index)
            return sent(.up, button, at: point, mapped.modifiers)
        }

        /// A drag of a held button, clamped to the edge.
        private mutating func drag(
            _ button: PointerButton, _ mapped: MappedReport
        ) -> [ForwardAction] {
            guard let index = heldIndex(button), let point = mapped.clamped() else {
                return []
            }

            held[index].position = point
            return sent(.drag, button, at: point, mapped.modifiers)
        }

        /// A move with no button, inside the picture.
        private func move(_ mapped: MappedReport) -> [ForwardAction] {
            guard let point = mapped.point(.inside) else {
                return []
            }
            return sent(.move, nil, at: EdgePoint(point: point), mapped.modifiers)
        }

        /// One wheel step inside the picture: one line, with CGEvent's
        /// signs (up and left are positive).
        private func scroll(_ direction: WheelDirection, _ mapped: MappedReport) -> [ForwardAction]
        {
            guard let point = mapped.point(.inside) else {
                return []
            }

            let steps = Self.steps(direction)
            let event = MouseEvent(
                windowID: windowID, x: point.x, y: point.y, button: .noButton, action: .scroll,
                scrollX: steps.x, scrollY: steps.y, modifiers: mapped.modifiers)
            return [.send(.mouse(event))]
        }

        private func heldIndex(_ button: PointerButton) -> Int? {
            held.firstIndex { $0.button == button }
        }

        /// A mouse event of `action` for `button` (`nil`: none) at frame
        /// pixel `point`, marked as it is.
        private func sent(
            _ action: MouseAction, _ button: PointerButton?, at point: EdgePoint,
            _ modifiers: Modifiers
        ) -> [ForwardAction] {
            let event = MouseEvent(
                windowID: windowID, x: point.point.x, y: point.point.y,
                button: Self.macButton(button), action: action, scrollX: 0, scrollY: 0,
                modifiers: modifiers, isPastEdge: point.isPastEdge)
            return [.send(.mouse(event))]
        }

        private static func macButton(_ button: PointerButton?) -> MouseButton {
            switch button {
            case .left:
                .left
            case .middle:
                .middle
            case .right:
                .right
            case nil:
                .noButton
            }
        }

        /// The lines one wheel step scrolls, across and down.
        private static func steps(_ direction: WheelDirection) -> (x: Int16, y: Int16) {
            switch direction {
            case .up:
                (0, 1)
            case .down:
                (0, -1)
            case .left:
                (1, 0)
            case .right:
                (-1, 0)
            }
        }
    }

    /// A frame pixel, and whether the pointer was past the picture's edge,
    /// clamped to it there.
    private struct EdgePoint {
        let point: Point
        var isPastEdge = false
    }

    /// A button sent down, and the frame pixel of its latest down or drag.
    private struct HeldButton {
        let button: PointerButton
        var position: EdgePoint
    }

    /// A mouse report with the geometry it is mapped over, if any, and the
    /// Mac modifiers it carries.
    private struct MappedReport {
        private let report: MouseReport
        private let pointer: PointerGeometry?

        /// The report's modifiers, plus those held with it.
        let modifiers: Modifiers

        init(_ report: MouseReport, over pointer: PointerGeometry?, adding extra: Modifiers) {
            self.report = report
            self.pointer = pointer
            self.modifiers = KeyTranslation.modifiers(report.modifiers).union(extra)
        }

        /// The frame pixel the report points at: `nil` outside the picture
        /// with `.inside`, and always without a geometry.
        func point(_ clamp: EdgeClamp) -> Point? {
            pointer.flatMap {
                PointerMapping.framePixel(x: report.x, y: report.y, in: $0, clamp: clamp)
            }
        }

        /// The frame pixel the report points at, clamped to the picture's
        /// edge, marked when it was past it; nil where `point(.toEdge)` is.
        func clamped() -> EdgePoint? {
            point(.toEdge).map { EdgePoint(point: $0, isPastEdge: point(.inside) == nil) }
        }
    }
}
