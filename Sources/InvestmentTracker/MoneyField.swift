import AppKit
import InvestmentTrackerCore
import SwiftUI

/// The one box for typing a dollar amount, used everywhere the app asks for dollars.
/// - Clicking or tabbing into it selects what's there, so typing replaces it (no more "$0.0012").
/// - Commas and the decimal point appear as you type: 1234567.8 shows as $1,234,567.8, and the cursor stays put.
/// - Leaving it, or pressing Return, tidies the amount to $1,234,567.80 (or $1,234,568 with decimals: false).
/// - Red while unset or invalid.
///
/// It wraps an AppKit text field because a SwiftUI TextField on macOS stops editing when its text is
/// rewritten from code mid-keystroke: typing 5678 kept only the 5 and then the box ignored the keyboard.
struct MoneyField: View {
    @Binding var text: String
    var label: String
    var prompt: String? = nil
    /// Show cents when tidied.
    var decimals = true
    var unset = false
    var invalid = false
    /// Hide the label (in tables); show it in forms.
    var hideLabel = true
    var width: CGFloat? = 150

    var body: some View {
        if hideLabel { field } else { LabeledContent(label) { field } }
    }

    private var field: some View {
        let red = unset || invalid
        return MoneyTextField(text: $text, label: label, prompt: prompt, decimals: decimals, red: red)
            .frame(width: width)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(red ? Theme.bad : .clear))
    }
}

private struct MoneyTextField: NSViewRepresentable {
    @Binding var text: String
    var label: String
    var prompt: String?
    var decimals: Bool
    var red: Bool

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

        /// Return: tidy and stay in the field.
        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.insertNewline(_:)), let f = control as? NSTextField {
                tidy(f)
                f.currentEditor()?.selectedRange = NSRange(location: (f.stringValue as NSString).length, length: 0)
            }
            return false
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
