import AppKit
import SashwireAppCore

// A setup page as drawn: its view, and the parts that move on their own
// when the window goes on to another page.
@MainActor
struct DrawnPage {
    let page: SetupPage
    let view: NSView
    let header: DrawnHeader
    let notices: [CardView]
    let cards: [SetupStep: CardView]

    // The parts a transition shows as pictures.
    var pictured: [CardView] {
        notices + Array(cards.values)
    }

    // Where `view`, one of its parts, is on the page, whose y goes up.
    func place(of view: NSView) -> CardPlace {
        let frame = view.convert(view.bounds, to: self.view)
        return CardPlace(top: self.view.bounds.maxY - frame.maxY, height: frame.height)
    }
}

// The page's header: the icon and the title are the same on every page,
// the step count changes.
@MainActor
struct DrawnHeader {
    let view: NSView
    let fixed: [NSView]
    let count: NSView
}

// Where a card shows: how far its top edge is below the page's, and its
// height, in points.
struct CardPlace: Equatable {
    let top: CGFloat
    let height: CGFloat

    // The place `progress` of the way to `end`, from 0 to 1.
    func moved(_ progress: Double, to end: CardPlace) -> CardPlace {
        CardPlace(
            top: top + (end.top - top) * progress,
            height: height + (end.height - height) * progress)
    }
}

// Goes from one page to the next while both are in the window, the new one
// above the old. Each step's two cards act as one: they move and change
// height together while the old one fades into the new.
//
//     ╭ ② current ╮      ╭ ✓ row      ╮      ╭ ✓ row     ╮
//     │   message │      ╰ (closing)  ╯      ╭ ③ current ╮
//     ╰   button  ╯  →   ╭ ③ (opening)╮  →   │   message │
//     ╭ ③ to do   ╮      ╰            ╯      ╰   button  ╯
//
// What moves are pictures of the cards, on a stage above both pages, whose
// own cards are hidden meanwhile. AppKit draws a view only where its place
// is inside the window, and a card's place can be outside a window that is
// still growing or shrinking.
@MainActor
final class SetupTransition {
    // A card on the stage: its layer shows only the top `height` of its
    // pictures, which come or go as their fades say.
    private struct Actor {
        let step: SetupStep?
        let layer: CALayer
        let start: CardPlace
        let end: CardPlace
        let pictures: [(layer: CALayer, fade: SetupFade?)]
    }

    // Above both pages, as large as the larger of them.
    let stage: NSView

    private let old: DrawnPage
    private let new: DrawnPage
    private let change: SetupPageChange
    private var actors: [Actor] = []
    private var counts: [(view: NSView, fade: SetupFade)] = []

    // Where each step's card shows now, for a transition that takes over
    // from this one.
    private(set) var places: [SetupStep: CardPlace] = [:]

    // The way from `old` to `new`, which both must be laid out for. The
    // cards set off from `starts`, or from their places on `old`.
    init(from old: DrawnPage, to new: DrawnPage, starting starts: [SetupStep: CardPlace]) {
        self.old = old
        self.new = new
        change = SetupPageChange(from: old.page, to: new.page)
        stage = SetupStage(
            size: NSSize(
                width: new.view.bounds.width,
                height: max(old.view.bounds.height, new.view.bounds.height)))
        addNotices()
        addCards(starting: starts)
        for card in old.pictured + new.pictured {
            card.alphaValue = 0
        }
        for view in old.header.fixed {
            view.alphaValue = 0
        }

        if old.page.subtitle == new.page.subtitle {
            old.header.count.alphaValue = 0
        } else {
            counts = [(old.header.count, .turningFrom), (new.header.count, .turningInto)]
        }
        show(after: 0)
    }

    // Shows the page change as it is `elapsed` seconds in.
    func show(after elapsed: TimeInterval) {
        let progress = SetupMotion.progress(after: elapsed, of: SetupMotion.duration)
        for (view, fade) in counts {
            view.alphaValue = fade.opacity(after: elapsed)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for actor in actors {
            let place = actor.start.moved(progress, to: actor.end)
            actor.layer.frame.origin.y = place.top
            actor.layer.frame.size.height = place.height
            for (picture, fade) in actor.pictures {
                picture.opacity = Float(fade?.opacity(after: elapsed) ?? 1)
            }
            if let step = actor.step {
                places[step] = place
            }
        }
        CATransaction.commit()
    }

    // Leaves only the new page, as it stays. A transition can end at any
    // point.
    func end() {
        stage.removeFromSuperview()
        old.view.removeFromSuperview()
        new.header.count.alphaValue = 1
        for card in new.pictured {
            card.alphaValue = 1
        }
    }

    // The marks of the steps the new page ticks off hop once.
    func hop() {
        for step in change.finished {
            new.cards[step]?.mark?.addSymbolEffect(.bounce, options: .nonRepeating)
        }
    }

    private func addNotices() {
        let same = old.page.notice == new.page.notice
        for notice in same ? [] : old.notices {
            let place = old.place(of: notice)
            add(nil, from: place, to: place, showing: [(notice, .leaving)])
        }
        for notice in new.notices {
            let place = new.place(of: notice)
            add(nil, from: place, to: place, showing: [(notice, same ? nil : .arriving)])
        }
    }

    // Cards that leave are behind the others, which move over them.
    private func addCards(starting starts: [SetupStep: CardPlace]) {
        for (step, card) in old.cards where new.cards[step] == nil {
            let place = starts[step] ?? old.place(of: card)
            add(nil, from: place, to: place, showing: [(card, .leaving)])
        }
        for (step, card) in new.cards {
            let end = new.place(of: card)
            guard let before = old.cards[step] else {
                add(step, from: end, to: end, showing: [(card, .arriving)])
                continue
            }

            let same = change.unchanged.contains(step)
            add(
                step, from: starts[step] ?? old.place(of: before), to: end,
                showing: same ? [(card, nil)] : [(before, .turningFrom), (card, .turningInto)])
        }
    }

    // Puts a card on the stage, showing pictures of `views`, all of one
    // width.
    private func add(
        _ step: SetupStep?, from start: CardPlace, to end: CardPlace,
        showing views: [(CardView, SetupFade?)]
    ) {
        let layer = CALayer()
        layer.masksToBounds = true
        let pictures = views.map { view, fade in
            layer.cornerRadius = view.radius
            layer.frame = CGRect(
                x: view.convert(view.bounds, to: nil).minX, y: start.top,
                width: view.bounds.width, height: start.height)
            let picture = CardPicture(of: view).layer()
            layer.addSublayer(picture)
            return (layer: picture, fade: fade)
        }
        stage.layer?.addSublayer(layer)
        actors.append(Actor(step: step, layer: layer, start: start, end: end, pictures: pictures))
    }
}

// Holds the pictures. Its layer is its own, so AppKit leaves what is on it
// alone; y goes down from the top. Clicks go through to the page below.
private final class SetupStage: NSView {
    init(size: NSSize) {
        super.init(frame: NSRect(origin: .zero, size: size))
        layer = CALayer()
        wantsLayer = true
        setAccessibilityElement(false)
        SetupViews.fix(self, width: size.width, height: size.height)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}
