import AppKit
import InvestmentTrackerCore
import SwiftUI

/// The one box for typing a dollar amount, used everywhere the app asks for dollars.
/// - Clicking or tabbing into it selects what's there, so typing replaces it (no more "$0.0012").
/// - Commas and the decimal point appear as you type: 1234567.8 shows as $1,234,567.8.
/// - Leaving it, or pressing Return, tidies the amount to $1,234,567.80 (or $1,234,568 with decimals: false).
/// - Red while unset or invalid.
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
    @State private var shown = ""
    @FocusState private var focused: Bool

    var body: some View {
        labelled(TextField(label, text: $shown, prompt: prompt.map { Text($0) }))
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .textFieldStyle(.roundedBorder)
            .frame(width: width)
            .foregroundStyle(unset || invalid ? Theme.bad : .primary)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(unset || invalid ? Theme.bad : .clear))
            .focused($focused)
            .onAppear { shown = text }
            // Changes from outside (Copy from last month, a capture, a sheet loading its value).
            .onChange(of: text) { if text != shown { shown = text } }
            // Format as you type. Rewriting `shown` here (not in a custom Binding) makes the field redraw
            // even when a rejected keystroke leaves the value as it was.
            .onChange(of: shown) {
                let f = Fmt.liveMoneyInput(shown)
                if f != shown { shown = f } else if f != text { text = f }
            }
            .onChange(of: focused) {
                if focused { selectAllWhenFocused() } else { tidy() }
            }
            .onSubmit(tidy)
            .accessibilityLabel(label)
    }

    @ViewBuilder
    private func labelled(_ field: TextField<Text>) -> some View {
        if hideLabel { field.labelsHidden() } else { field }
    }

    private func tidy() {
        let t = Fmt.tidyMoneyInput(shown, decimals: decimals)
        if t != shown { shown = t }
    }

    /// Selects the whole amount once the field editor has taken focus, which is the standard behaviour for
    /// replacing a value in a text box. Waits a turn of the run loop so a click doesn't place the caret afterwards.
    private func selectAllWhenFocused() {
        DispatchQueue.main.async {
            guard focused else { return }
            NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
        }
    }
}
