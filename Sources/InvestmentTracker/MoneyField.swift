import AppKit
import InvestmentTrackerCore
import SwiftUI

/// The one box for typing a dollar amount, used everywhere the app asks for dollars.
/// - Clicking or tabbing into it selects what's there, so typing replaces it (no more "$0.0012").
/// - Commas and the decimal point appear as you type: 1234567.8 shows as $1,234,567.8, and the cursor stays put.
/// - Leaving it, or pressing Return, tidies the amount to $1,234,567.80 (or $1,234,568 with decimals: false).
/// - In a table, Tab and Return move to the next row's box and Shift-Tab to the previous one (see balanceFocus).
/// - Red while invalid.
///
/// It wraps an AppKit text field because a SwiftUI TextField on macOS stops editing when its text is
/// rewritten from code mid-keystroke: typing 5678 kept only the 5 and then the box ignored the keyboard.
struct MoneyField: View {
    @Binding var text: String
    var label: String
    var prompt: String? = nil
    /// Show cents when tidied.
    var decimals = true
    var invalid = false
    /// Hide the label (in tables); show it in forms.
    var hideLabel = true
    var width: CGFloat? = 150
    /// In a table: moves the focus on from the last box, which it is given. Returns false if it couldn't.
    var pastLast: ((NSView) -> Bool)? = nil

    var body: some View {
        if hideLabel { field } else { LabeledContent(label) { field } }
    }

    private var field: some View {
        MoneyTextField(text: $text, label: label, prompt: prompt, decimals: decimals, red: invalid,
                              pastLast: pastLast)
            .frame(width: width)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .inputOutline(invalid ? Theme.bad : Theme.fieldOutline, radius: 5)
    }
}

private struct MoneyTextField: NSViewRepresentable {
    @Binding var text: String
    var label: String
    var prompt: String?
    var decimals: Bool
    var red: Bool
    var pastLast: ((NSView) -> Bool)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> SelectingTextField {
        let f = SelectingTextField(string: text)
        f.delegate = context.coordinator
        f.bezelStyle = .roundedBezel
        f.alignment = .right
        f.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        f.lineBreakMode = .byClipping
        f.usesSingleLineMode = true
        f.cell?.isScrollable = true
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return f
    }

    func updateNSView(_ f: SelectingTextField, context: Context) {
        context.coordinator.parent = self
        // Changes from outside (Copy from last month, a capture, a sheet loading its value).
        if f.stringValue != text { f.stringValue = text }
        f.placeholderString = prompt
        f.setAccessibilityLabel(label)
        f.textColor = red ? NSColor(Theme.bad) : .labelColor
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: MoneyTextField
        init(_ parent: MoneyTextField) { self.parent = parent }

        /// Reformats after every keystroke, keeping the cursor after the same digit it was after.
        func controlTextDidChange(_ note: Notification) {
            guard let f = note.object as? NSTextField, let editor = f.currentEditor() else { return }
            let raw = f.stringValue
            let formatted = Fmt.typedMoneyInput(raw)
            if formatted != raw {
                let caret = editor.selectedRange.location
                let kept = Self.significant(in: String((raw as NSString).substring(to: min(caret, (raw as NSString).length))))
                f.stringValue = formatted
                f.currentEditor()?.selectedRange = NSRange(location: Self.offset(afterSignificant: kept, in: formatted), length: 0)
            }
            if parent.text != formatted { parent.text = formatted }
        }

        /// Tab, Return and Shift-Tab. In a table they move between the boxes; elsewhere Return tidies and stays.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            let isReturn = sel == #selector(NSResponder.insertNewline(_:))
            let backward = sel == #selector(NSResponder.insertBacktab(_:))
            guard isReturn || backward || sel == #selector(NSResponder.insertTab(_:)),
                  let f = control as? NSTextField else { return false }
            if moveInTable(from: f, backward: backward) { return true }
            if isReturn {
                tidy(f)
                f.currentEditor()?.selectedRange = NSRange(location: (f.stringValue as NSString).length, length: 0)
            }
            return false
        }

        /// Moves the focus on from a box in a table. False for a box outside one, or with nowhere to go.
        private func moveInTable(from f: NSTextField, backward: Bool) -> Bool {
            guard let table = sequence(first: f as NSView, next: \.superview).lazy.compactMap({ $0 as? NSTableView }).first
            else { return false }
            let row = table.row(for: f), column = table.column(for: f)
            guard row >= 0, column >= 0 else { return false }
            switch balanceFocus(from: row, of: table.numberOfRows, backward: backward) {
            case .box(let next):
                // A row not drawn before has no box until it is made, and can still report a guessed height after
                // layout. These rows are all one height, so take it from the row the cursor is leaving.
                guard let cell = table.view(atColumn: column, row: next, makeIfNecessary: true) else { return false }
                table.layoutSubtreeIfNeeded()
                var target = table.rect(ofRow: next)
                target.size.height = table.rect(ofRow: row).height
                Self.scroll(table, toShow: target)
                guard let box = Self.box(in: cell) else { return false }
                return f.window?.makeFirstResponder(box) ?? false
            case .save:
                return parent.pastLast?(f) ?? false
            case .system:
                return false
            }
        }

        /// Scrolls the table and, on a page that scrolls as a whole (Enter balances), the page around it.
        private static func scroll(_ table: NSTableView, toShow row: NSRect) {
            for view in sequence(first: table as NSView, next: \.superview) { view.scrollToVisible(view.convert(row, from: table)) }
        }

        private static func box(in view: NSView) -> SelectingTextField? {
            (view as? SelectingTextField) ?? view.subviews.lazy.compactMap(box).first
        }

        /// Leaving the field (Tab or a click elsewhere): tidy.
        func controlTextDidEndEditing(_ note: Notification) {
            if let f = note.object as? NSTextField { tidy(f) }
        }

        private func tidy(_ f: NSTextField) {
            let t = Fmt.tidyMoneyInput(f.stringValue, decimals: parent.decimals)
            if t != f.stringValue { f.stringValue = t }
            if parent.text != t { parent.text = t }
        }

        /// Digits and decimal points: the characters that survive reformatting.
        static func significant(in s: String) -> Int { s.filter { $0 == "." || ($0.isASCII && $0.isNumber) }.count }

        /// The UTF-16 offset just after the `n`th significant character of `s` (end if there are fewer).
        static func offset(afterSignificant n: Int, in s: String) -> Int {
            guard n > 0 else { return s.hasPrefix("$") ? 1 : 0 }
            var seen = 0, utf16 = 0
            for c in s {
                utf16 += c.utf16.count
                if c == "." || (c.isASCII && c.isNumber) { seen += 1; if seen == n { return utf16 } }
            }
            return utf16
        }
    }
}

extension View {
    /// Keys on a Save button that Tab has focused: Space or Return saves, Shift-Tab returns to the last balance box.
    func saveButtonKeys(back box: NSView?, save: @escaping () -> Void) -> some View {
        onKeyPress(phases: .down) { press in
            switch press.key {
            case .space, .return:
                save()
            case .tab, KeyEquivalent("\u{19}"):
                guard press.modifiers.contains(.shift), let box, box.window?.makeFirstResponder(box) == true
                else { return .ignored }
            default:
                return .ignored
            }
            return .handled
        }
    }
}

/// Where the keyboard goes from a balance box.
enum BalanceFocus: Equatable {
    case box(Int)
    case save
    /// Nothing of ours comes before the first box: AppKit decides.
    case system
}

/// The focus order of a column of balance boxes, `index` counting from the top.
func balanceFocus(from index: Int, of count: Int, backward: Bool) -> BalanceFocus {
    if backward { return index > 0 ? .box(index - 1) : .system }
    return index + 1 < count ? .box(index + 1) : .save
}

/// A text field that selects its whole contents when clicked into, as tabbing into it already does,
/// so typing replaces the value. A click in a field that is already being edited places the cursor as usual.
final class SelectingTextField: NSTextField {
    /// Whether the user has clicked or typed in the field since it took focus. A window can focus a field
    /// on its own (the first field of a page) and SwiftUI can focus one just before passing a click on,
    /// so "is it editing yet?" can't tell a first click from a later one.
    private var touched = false

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { touched = false }
        return ok
    }

    override func textDidChange(_ notification: Notification) {
        touched = true
        super.textDidChange(notification)
    }

    override func mouseDown(with event: NSEvent) {
        let firstClick = currentEditor() == nil || !touched
        super.mouseDown(with: event) // returns once the click (or drag) is over
        touched = true
        if firstClick, let editor = currentEditor(), editor.selectedRange.length == 0 {
            editor.selectAll(nil)
        }
    }
}
