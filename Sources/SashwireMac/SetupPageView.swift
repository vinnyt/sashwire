import AppKit
import SashwireAppCore

// Builds the setup window's content from a page, as the setup mockup's
// design A2 draws it. It only lays out what the page says.
//
//     ● ○ ○                                      title bar, title hidden
//     [icon]  Set up Sashwire
//             3 quick steps · Step 2 of 3
//     ╭ ✓ Screen Recording is on.             ╮  the notice, if any
//     ╰   Sashwire can now show your windows. ╯
//     ╭ ✓ Screen Recording                    ╮  done: its name alone
//     ╭ ② Remote Login                        ╮  current: tinted card
//     │   Turn on Remote Login so you can …   │  with its message and
//     ╰   [Open Sharing Settings]  Skip       ╯  buttons
//     ╭ ③ Ready                               ╮  to do: name and reason
@MainActor
enum SetupPageView {
    // Points. The window is `width` wide and every card `cardWidth`; the
    // top inset clears the title bar's buttons, and the icon's own
    // transparent margin adds to it and to the header's gap.
    static let width: CGFloat = 460
    static let cardWidth: CGFloat = width - 2 * inset
    private static let inset: CGFloat = 20
    private static let topInset: CGFloat = 36
    private static let headerGap: CGFloat = 12
    private static let noticeGap: CGFloat = 12
    private static let cardGap: CGFloat = 8

    // The header.
    private static let iconSide: CGFloat = 56
    private static let iconGap: CGFloat = 8
    private static let titleSize: CGFloat = 17
    private static let subtitleSize: CGFloat = 12
    private static let subtitleGap: CGFloat = 2

    // Rows that are done or to do: one line, 40 points tall.
    private static let rowInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
    private static let symbolSide: CGFloat = 20
    private static let rowGap: CGFloat = 10

    // The notice.
    private static let noticeInsets = NSEdgeInsets(top: 10, left: 12, bottom: 10, right: 12)
    private static let noticeSymbolSide: CGFloat = 16
    private static let noticeSymbolGap: CGFloat = 8
    private static let noticeLineGap: CGFloat = 2

    // Text sizes.
    static let bodySize = NSFont.systemFontSize
    static let smallSize: CGFloat = 12

    static func make(_ page: SetupPage, target: AnyObject, action: Selector) -> DrawnPage {
        let header = header(subtitle: page.subtitle)
        let notices = page.notice.map(notice)
        let cards = page.rows.map { row in
            card(for: row, panel: page.panel, target: target, action: action)
        }
        for view in notices + cards {
            SetupViews.fix(view, width: cardWidth)
        }

        let stack = SetupViews.stack(
            [header.view] + notices + cards, .vertical, spacing: cardGap, alignment: .leading)
        stack.setCustomSpacing(headerGap, after: header.view)
        if let last = notices.last {
            stack.setCustomSpacing(noticeGap, after: last)
        }

        stack.edgeInsets = NSEdgeInsets(top: topInset, left: inset, bottom: inset, right: inset)
        SetupViews.fix(stack, width: width)
        let steps = page.rows.map(\.step)
        return DrawnPage(
            page: page, view: stack, header: header, notices: notices,
            cards: Dictionary(uniqueKeysWithValues: zip(steps, cards)))
    }

    // The mark's symbol: done in green, current in the accent, to do in
    // the secondary label colours. VoiceOver reads the mark's name.
    static func symbol(for row: SetupRow, side: CGFloat) -> NSImageView {
        let colors: [NSColor] =
            switch row.mark {
            case .done:
                [.white, SetupPalette.green]
            case .current:
                [.white, SetupPalette.accent]
            case .upcoming:
                [.secondaryLabelColor, .tertiaryLabelColor]
            }
        return SetupViews.symbol(
            row.symbolName, side: side, colors: colors,
            spoken: SetupText.spokenName(of: row.mark))
    }

    // The current row gets the panel in its card; Ready's is its own.
    private static func card(
        for row: SetupRow, panel: SetupPanel, target: AnyObject, action: Selector
    ) -> CardView {
        guard row.mark == .current else {
            return compactRow(row)
        }

        let buttons = panel.buttons.map { ChoiceButton.make($0, target: target, action: action) }
        if row.step == .done {
            return StepCard.ready(panel, buttons: buttons)
        }

        return StepCard.current(row, panel: panel, buttons: buttons)
    }

    // Sashwire's icon, then the window's title over the step count. The
    // icon is decoration: VoiceOver reads the title.
    private static func header(subtitle: String) -> DrawnHeader {
        let icon = NSImageView()
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityElement(false)
        SetupViews.fix(icon, width: iconSide, height: iconSide)

        let title = SetupViews.label(SetupText.windowTitle, size: titleSize, weight: .semibold)
        let count = SetupViews.label(subtitle, size: subtitleSize, color: .secondaryLabelColor)
        let text = SetupViews.stack(
            [title, count], .vertical, spacing: subtitleGap, alignment: .leading)
        let header = SetupViews.stack(
            [icon, text], .horizontal, spacing: iconGap, alignment: .centerY)
        return DrawnHeader(view: header, fixed: [icon, title], count: count)
    }

    // A green check, then what came on in bold over what that allows.
    // VoiceOver reads both sentences as one.
    private static func notice(_ line: GrantLine) -> CardView {
        let check = SetupViews.symbol(
            StepCard.checkSymbol, side: noticeSymbolSide, colors: [.white, SetupPalette.green],
            spoken: nil)
        let headline = SetupViews.label(line.headline, size: bodySize, weight: .semibold)
        headline.setAccessibilityLabel(line.spoken)
        let detail = SetupViews.label(line.detail, size: bodySize, color: .secondaryLabelColor)
        detail.setAccessibilityElement(false)

        let text = SetupViews.stack(
            [headline, detail], .vertical, spacing: noticeLineGap, alignment: .leading)
        let content = SetupViews.stack(
            [check, text], .horizontal, spacing: noticeSymbolGap, alignment: .top)
        return CardView(content, insets: noticeInsets, style: .notice)
    }

    // A step that is done or to do: its mark, its name, and its caption.
    // VoiceOver reads the row as one element, such as "Done: Screen
    // Recording", instead of its parts.
    private static func compactRow(_ row: SetupRow) -> CardView {
        let mark = symbol(for: row, side: symbolSide)
        var views: [NSView] = [mark, SetupViews.label(row.title, size: bodySize)]

        // Short of room, the caption shortens before the name.
        if let caption = row.caption {
            let label = SetupViews.label(caption, size: bodySize, color: .secondaryLabelColor)
            label.setContentCompressionResistancePriority(
                SetupViews.givesWayFirst, for: .horizontal)
            views.append(label)
        }

        for view in views {
            view.setAccessibilityElement(false)
        }

        let content = SetupViews.stack(views, .horizontal, spacing: rowGap, alignment: .centerY)
        let card = CardView(content, insets: rowInsets, style: .step, mark: mark)
        card.setAccessibilityElement(true)
        card.setAccessibilityRole(.staticText)
        card.setAccessibilityLabel(SetupText.spokenRow(row))
        return card
    }
}

// The current step's card.
@MainActor
enum StepCard {
    static let checkSymbol = "checkmark.circle.fill"
    private static let warningSymbol = "exclamationmark.triangle.fill"

    // Points. A step's card: its mark beside a column of title, message,
    // detail, caution and buttons.
    private static let insets = NSEdgeInsets(top: 14, left: 12, bottom: 16, right: 16)
    private static let symbolSide: CGFloat = 20
    private static let columnGap: CGFloat = 10
    private static let columnWidth =
        SetupPageView.cardWidth - insets.left - insets.right - symbolSide - columnGap
    private static let messageGap: CGFloat = 2
    private static let detailGap: CGFloat = 6
    private static let buttonsGap: CGFloat = 14

    // The caution's box: a warning sign beside its headline and detail.
    private static let cautionInsets = NSEdgeInsets(top: 9, left: 10, bottom: 10, right: 10)
    private static let cautionSide: CGFloat = 16
    private static let cautionSpacing: CGFloat = 8
    private static let beforeCaution: CGFloat = 10
    private static let buttonSpacing: CGFloat = 14

    // Ready's card: a large check or warning over the message, then the
    // detail, the commands, the menu bar icon's note and the buttons at
    // the trailing edge.
    private static let readyInsets = NSEdgeInsets(top: 18, left: 16, bottom: 16, right: 16)
    private static let readyWidth = SetupPageView.cardWidth - readyInsets.left - readyInsets.right
    private static let heroSide: CGFloat = 44
    private static let heroSize: CGFloat = 17
    private static let heroGap: CGFloat = 8
    private static let afterHero: CGFloat = 14
    private static let afterDetail: CGFloat = 8
    private static let commandGap: CGFloat = 6
    private static let beforeNote: CGFloat = 12
    private static let beforeButtons: CGFloat = 16

    // A command's box: the command, selectable and wrapping at any
    // character, beside its Copy button.
    private static let commandInsets = NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 7)
    private static let commandSpacing: CGFloat = 8

    static func current(_ row: SetupRow, panel: SetupPanel, buttons: [NSButton]) -> CardView {
        let title = SetupViews.label(row.title, size: SetupPageView.bodySize, weight: .semibold)
        let message = SetupViews.wrapping(
            panel.message, width: columnWidth, size: SetupPageView.bodySize)
        var last: NSView = message
        var views: [NSView] = [title, message]
        if let detail = panel.detail {
            last = SetupViews.wrapping(
                detail, width: columnWidth, size: SetupPageView.smallSize,
                color: .secondaryLabelColor)
            views.append(last)
        }

        let text = last
        if let caution = panel.caution {
            last = cautionBox(caution)
            views.append(last)
        }

        // A step shown only to say it is on has none.
        if !buttons.isEmpty {
            views.append(
                SetupViews.stack(
                    buttons, .horizontal, spacing: buttonSpacing, alignment: .centerY))
        }

        let column = SetupViews.stack(
            views, .vertical, spacing: detailGap, alignment: .leading)
        column.setCustomSpacing(messageGap, after: title)
        column.setCustomSpacing(beforeCaution, after: text)
        column.setCustomSpacing(buttonsGap, after: last)

        let symbol = SetupPageView.symbol(for: row, side: symbolSide)
        let content = SetupViews.stack(
            [symbol, column], .horizontal, spacing: columnGap, alignment: .top)
        return CardView(content, insets: insets, style: .current)
    }

    // A warning sign, then the caution's headline over its detail.
    // VoiceOver reads both as one.
    private static func cautionBox(_ caution: SetupCaution) -> NSView {
        let width =
            columnWidth - cautionInsets.left - cautionInsets.right - cautionSide - cautionSpacing
        let sign = SetupViews.symbol(
            warningSymbol, side: cautionSide, colors: [.black, .systemYellow], spoken: nil)
        let headline = SetupViews.wrapping(
            caution.headline, width: width, size: SetupPageView.smallSize, weight: .semibold)
        headline.setAccessibilityLabel(caution.spoken)
        let detail = SetupViews.wrapping(
            caution.detail, width: width, size: SetupPageView.smallSize)
        detail.setAccessibilityElement(false)

        let text = SetupViews.stack(
            [headline, detail], .vertical, spacing: messageGap, alignment: .leading)
        let content = SetupViews.stack(
            [sign, text], .horizontal, spacing: cautionSpacing, alignment: .top)
        let box = CardView(content, insets: cautionInsets, style: .caution)
        SetupViews.fix(box, width: columnWidth)
        return box
    }

    static func ready(_ panel: SetupPanel, buttons: [NSButton]) -> CardView {
        let mark = panel.readyMark ?? .ready
        let hero = SetupViews.stack(
            [heroMark(mark), heroTitle(panel.message)],
            .vertical, spacing: heroGap, alignment: .centerX)
        SetupViews.fix(hero, width: readyWidth)

        let lead = panel.detail.map { detail in leadText(detail, under: mark) }
        let commands = panel.commands.map(commandBox)
        let note = panel.iconNote.map(noteText)
        let trailing = NSStackView()
        trailing.spacing = buttonSpacing
        for button in buttons {
            trailing.addView(button, in: .trailing)
        }
        SetupViews.fix(trailing, width: readyWidth)

        let body: [NSView] = [hero] + [lead].compactMap(\.self) + commands
        let above = body + [note].compactMap(\.self)
        let column = SetupViews.stack(
            above + [trailing], .vertical, spacing: commandGap, alignment: .leading)
        column.setCustomSpacing(afterHero, after: hero)
        if let lead {
            column.setCustomSpacing(afterDetail, after: lead)
        }
        // The note stands apart from the commands, or the warning, above.
        if note != nil, let last = body.last {
            column.setCustomSpacing(beforeNote, after: last)
        }
        if let last = above.last {
            column.setCustomSpacing(beforeButtons, after: last)
        }
        return CardView(column, insets: readyInsets, style: .current)
    }

    // The large green check, or a yellow warning sign. VoiceOver reads
    // the check as the current step.
    private static func heroMark(_ mark: ReadyMark) -> NSImageView {
        let spoken = SetupText.spokenName(of: mark)
        switch mark {
        case .ready:
            return SetupViews.symbol(
                checkSymbol, side: heroSide, colors: [.white, SetupPalette.green], spoken: spoken)
        case .warning:
            return SetupViews.symbol(
                warningSymbol, side: heroSide, colors: [.black, .systemYellow], spoken: spoken)
        }
    }

    // The detail, wrapping across the card: the quiet line before the
    // commands, or, under a warning, what to do, as large as a message.
    private static func leadText(_ text: String, under mark: ReadyMark) -> NSTextField {
        switch mark {
        case .ready:
            SetupViews.wrapping(
                text, width: readyWidth, size: SetupPageView.smallSize,
                color: .secondaryLabelColor)
        case .warning:
            SetupViews.wrapping(text, width: readyWidth, size: SetupPageView.bodySize)
        }
    }

    // The menu bar icon's note, quiet and wrapping across the card.
    private static func noteText(_ text: String) -> NSTextField {
        SetupViews.wrapping(
            text, width: readyWidth, size: SetupPageView.smallSize, color: .secondaryLabelColor)
    }

    private static func heroTitle(_ text: String) -> NSTextField {
        SetupViews.label(text, size: heroSize, weight: .semibold)
    }

    private static func commandBox(_ command: String) -> NSView {
        let copy = CopyButton(command: command)
        let textWidth =
            readyWidth - commandInsets.left - commandInsets.right - commandSpacing
            - copy.fittingSize.width
        let text = NSTextField(wrappingLabelWithString: command)
        text.font = .monospacedSystemFont(ofSize: SetupPageView.smallSize, weight: .regular)
        text.isSelectable = true
        text.lineBreakMode = .byCharWrapping
        text.preferredMaxLayoutWidth = textWidth
        SetupViews.fix(text, width: textWidth)

        let content = SetupViews.stack(
            [text, copy], .horizontal, spacing: commandSpacing, alignment: .centerY)
        let box = CardView(content, insets: commandInsets, style: .command)
        SetupViews.fix(box, width: readyWidth)
        return box
    }
}
