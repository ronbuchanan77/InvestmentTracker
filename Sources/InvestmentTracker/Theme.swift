import AppKit
import InvestmentTrackerCore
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

/// The app's palette. Owners take colours in the Owners tab's order, so the first three keep the web app's
/// familiar blue, pink and green.
enum Theme {
    static let accent = Color(light: 0x0B6E8A, dark: 0x3FB0CF)
    static let good = Color(light: 0x1A7A43, dark: 0x5FD08D)
    static let bad = Color(light: 0xB42318, dark: 0xFF8A80)
    static let warn = Color(light: 0x9A6200, dark: 0xF0B84A)
    /// Annual goals: a thick gold dash-dot line, so it can't be mistaken for a balance line (solid) or a
    /// projection (thin dashes).
    static let goal = Color(light: 0xA88400, dark: 0xFFD23F)
    static let goalStroke = StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10, 5, 2, 5])
    static let palette: [Color] = [
        Color(light: 0x0B6E8A, dark: 0x3FB0CF), Color(light: 0xC26A14, dark: 0xF0A050), Color(light: 0x6A4FB3, dark: 0xA58BF0),
        Color(light: 0x2F8F5B, dark: 0x5FD08D), Color(light: 0xB23A48, dark: 0xFF8A95), Color(light: 0x7A7F87, dark: 0xAAB0B8),
    ]

    static let ownerPalette: [Color] = [
        Color(light: 0x2557D6, dark: 0x6F95FF), Color(light: 0xB8326A, dark: 0xFF7FB0), Color(light: 0x5E8C1F, dark: 0x9CCB4A),
        Color(light: 0xC26A14, dark: 0xF0A050), Color(light: 0x6A4FB3, dark: 0xA58BF0), Color(light: 0x0B6E8A, dark: 0x3FB0CF),
    ]
    /// Owner names in display order; set by AppModel whenever the ledger reloads.
    static var ownerOrder: [String] = []
    /// Each owner's palette slot, from its ID, so an owner keeps its colour when another is deleted or renamed.
    static var ownerSlots: [String: Int] = [:]

    static func owner(_ o: String) -> Color {
        guard let i = ownerSlots[o] ?? ownerOrder.firstIndex(of: o) else { return .secondary }
        return ownerPalette[i % ownerPalette.count]
    }

    /// A steady colour per institution name, toned for legibility in light and dark mode.
    static func institution(_ i: String) -> Color {
        palette[i.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % palette.count]
    }

    static func color(for key: String, at index: Int, in dim: ChartDimension) -> Color {
        switch dim {
        case .owner: owner(key)
        case .total: accent
        default: palette[index % palette.count]
        }
    }

    static func change(_ cents: Int64?) -> Color { (cents ?? 0) >= 0 ? good : bad }

    // Layout, shared by the pages so they line up and scale the same way.
    /// Space between the window edge and a page's content.
    static let pagePadding: CGFloat = 20
    /// Space between the cards on a page.
    static let sectionSpacing: CGFloat = 16
    /// Charts grow with the window but never get shorter than this, so a small window still reads well.
    static let minChartHeight: CGFloat = 220
    /// …or taller than this, so a full-screen window doesn't stretch them into a wall.
    static let maxChartHeight: CGFloat = 640

    /// Chart height that fills `available` points after `reserved` points of other content, within the limits above.
    static func chartHeight(_ available: CGFloat, reserving reserved: CGFloat) -> CGFloat {
        min(max(available - reserved, minChartHeight), maxChartHeight)
    }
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

/// Institution name in a capsule tinted with that institution's colour.
struct InstitutionPill: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        let c = Theme.institution(name)
        Text(name)
            .font(.caption.weight(.semibold))
            .lineLimit(1).fixedSize()
            .padding(.horizontal, 8).padding(.vertical, 2)
            .foregroundStyle(c)
            .background(Capsule().fill(c.opacity(0.16)))
            .overlay(Capsule().strokeBorder(c.opacity(0.45)))
    }
}

/// Legend entry for the goal line, matching how it's drawn on the charts.
struct GoalLegend: View {
    var body: some View {
        HStack(spacing: 6) {
            Canvas { ctx, size in
                var p = Path(); p.move(to: CGPoint(x: 1, y: size.height / 2)); p.addLine(to: CGPoint(x: size.width - 1, y: size.height / 2))
                ctx.stroke(p, with: .color(Theme.goal), style: Theme.goalStroke)
            }
            .frame(width: 34, height: 8)
            Text("Goal line")
        }
        .font(.caption).foregroundStyle(.secondary)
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

/// One label-and-amount row of a chart tooltip, for use inside a `Grid`. The amounts share one trailing-aligned column,
/// so their digits line up from row to row; a note such as "(+3.50%)" sits in its own column after the amount.
func tooltipRow(_ label: String, _ amount: Text, note: Text? = nil) -> some View {
    GridRow {
        Text(label).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        amount.gridColumnAlignment(.trailing)
        note ?? Text(verbatim: "")
    }
}
