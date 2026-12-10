@testable import SashwireCore

/// The parser's output written the way fixture rows expect it.
///
/// Items are joined by `" | "`; no items is `"-"`. Adjacent paste texts
/// are merged first, so a paste reads the same however its bytes were
/// split. For example: `press a+ctrl | release a+ctrl`,
/// `mouse drag left 10,20`, `paste "a\tb"`, `mode 1016 set`.
enum InputNotation {
    /// Modifier names in Kitty's bit order.
    private static let modifierNames: [(KeyModifiers, String)] = [
        (.shift, "shift"), (.alt, "alt"), (.control, "ctrl"), (.superKey, "super"),
        (.hyper, "hyper"), (.meta, "meta"), (.capsLock, "capsLock"), (.numLock, "numLock"),
    ]

    /// `inputs` in fixture notation.
    static func describe(_ inputs: [TerminalInput]) -> String {
        let items = mergingPasteText(inputs).map(item)
        return items.isEmpty ? "-" : items.joined(separator: " | ")
    }

    private static func mergingPasteText(_ inputs: [TerminalInput]) -> [TerminalInput] {
        var merged: [TerminalInput] = []
        for input in inputs {
            if case .paste(.text(let next)) = input,
                case .paste(.text(let previous))? = merged.last
            {
                merged[merged.count - 1] = .paste(.text(previous + next))
            } else {
                merged.append(input)
            }
        }
        return merged
    }

    private static func item(_ input: TerminalInput) -> String {
        switch input {
        case .key(let press):
            return key(press)
        case .mouse(let report):
            return mouse(report)
        case .focus(let change):
            return change == .gained ? "focus in" : "focus out"
        case .paste(let event):
            return paste(event)
        case .graphicsReply(let imageID, let message):
            return "graphics \(imageID) \(String(reflecting: message))"
        case .deviceAttributes:
            return "da1"
        case .statusReport:
            return "status"
        case .cellSize(let width, let height):
            return "cell \(width)x\(height)"
        case .keyboardFlags(let flags):
            return "kbd-flags \(flags)"
        case .modeReport(let mode, let setting):
            return "mode \(mode) \(setting)"
        }
    }

    /// `<action> <key>[+<modifier>…][ <text>]`.
    private static func key(_ press: KeyPress) -> String {
        let described = "\(action(press.action)) \(keyName(press.key))\(suffix(press.modifiers))"
        guard !press.text.isEmpty else {
            return described
        }
        return "\(described) \(String(reflecting: press.text))"
    }

    private static func action(_ action: KeyAction) -> String {
        switch action {
        case .press:
            return "press"
        case .repeated:
            return "repeat"
        case .release:
            return "release"
        case .tap:
            return "tap"
        }
    }

    private static func keyName(_ key: TerminalKey) -> String {
        switch key {
        case .character(let scalar):
            return scalar == " " ? "space" : String(scalar)
        case .named(let name):
            return "\(name)"
        case .function(let number):
            return "F\(number)"
        case .modifier(let modifiers):
            return "mod:" + names(modifiers).joined(separator: "+")
        case .unmapped(let code):
            return "unmapped:\(code)"
        }
    }

    /// `mouse press|release|drag <button>`, `mouse move` or
    /// `mouse wheel <direction>`, then modifiers and `<x>,<y>`.
    private static func mouse(_ report: MouseReport) -> String {
        let tail = "\(suffix(report.modifiers)) \(report.x),\(report.y)"
        switch report.action {
        case .press(let button):
            return "mouse press \(button)\(tail)"
        case .release(let button):
            return "mouse release \(button)\(tail)"
        case .motion(let button?):
            return "mouse drag \(button)\(tail)"
        case .motion(nil):
            return "mouse move\(tail)"
        case .wheel(let direction):
            return "mouse wheel \(direction)\(tail)"
        }
    }

    private static func paste(_ event: PasteEvent) -> String {
        switch event {
        case .started:
            return "paste start"
        case .text(let text):
            return "paste \(String(reflecting: text))"
        case .ended:
            return "paste end"
        }
    }

    /// `+<modifier>` for each modifier held, in bit order.
    private static func suffix(_ modifiers: KeyModifiers) -> String {
        names(modifiers).map { "+\($0)" }.joined()
    }

    private static func names(_ modifiers: KeyModifiers) -> [String] {
        modifierNames.filter { modifiers.contains($0.0) }.map(\.1)
    }
}
