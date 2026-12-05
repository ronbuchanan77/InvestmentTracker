import AppKit
import LedgerCore
import SwiftUI

extension Color {
    /// A colour with separate light- and dark-mode values (hex RGB).
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

/// The web app's palette, so owners keep their familiar colours.
enum Theme {
    static let accent = Color(light: 0x0B6E8A, dark: 0x3FB0CF)
    static let good = Color(light: 0x1A7A43, dark: 0x5FD08D)
    static let bad = Color(light: 0xB42318, dark: 0xFF8A80)
    static let warn = Color(light: 0x9A6200, dark: 0xF0B84A)
    static let palette: [Color] = [
        Color(light: 0x0B6E8A, dark: 0x3FB0CF), Color(light: 0xC26A14, dark: 0xF0A050), Color(light: 0x6A4FB3, dark: 0xA58BF0),
        Color(light: 0x2F8F5B, dark: 0x5FD08D), Color(light: 0xB23A48, dark: 0xFF8A95), Color(light: 0x7A7F87, dark: 0xAAB0B8),
    ]

    static func owner(_ o: String) -> Color {
        switch o {
        case "Ron": Color(light: 0x2557D6, dark: 0x6F95FF)
        case "Mel": Color(light: 0xB8326A, dark: 0xFF7FB0)
        case "Joint": Color(light: 0x5E8C1F, dark: 0x9CCB4A)
        default: .secondary
        }
    }

    static func color(for key: String, at index: Int, in dim: ChartDimension) -> Color {
        switch dim {
        case .owner: owner(key)
        case .total: accent
        default: palette[index % palette.count]
        }
    }

    static func change(_ cents: Int64?) -> Color { (cents ?? 0) >= 0 ? good : bad }
}

/// Small capsule label, like the web app's .badge.
struct Badge: View {
    let text: String
    var warn = false
    init(_ text: String, warn: Bool = false) { self.text = text; self.warn = warn }
    var body: some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 7).padding(.vertical, 1)
            .foregroundStyle(warn ? Theme.warn : .secondary)
            .background(Capsule().fill(warn ? Theme.warn.opacity(0.14) : .clear))
            .overlay(Capsule().strokeBorder(warn ? Theme.warn : Color.secondary.opacity(0.4)))
    }
}

/// A rounded panel, like the web app's .panel.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(.background.secondary))
    }
}

extension Int64 {
    /// Cents as dollars, for plotting.
    var dollars: Double { Double(self) / 100 }
}

/// "2026-12" ↔ Date (first of the month), for chart x-axes.
enum MonthDate {
    static func date(_ m: String) -> Date {
        let p = m.split(separator: "-").compactMap { Int($0) }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: 1))!
    }
}
