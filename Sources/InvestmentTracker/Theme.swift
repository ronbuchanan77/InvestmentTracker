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

/// The app's palette: the "Meridian" look. Calm light surfaces, navy ink and one emerald accent, with dark-mode
/// counterparts. Owners take colours in the Owners tab's order.
enum Theme {
    static let accent = Color(light: 0x0A7A4B, dark: 0x3DDC97)
    static let good = Color(light: 0x0A7A4B, dark: 0x3DDC97)
    static let bad = Color(light: 0xC83A3A, dark: 0xFF8A80)
    static let warn = Color(light: 0x9A5B00, dark: 0xF0B84A)
    /// Text and the strongest chart series.
    static let ink = Color(light: 0x0F1B2D, dark: 0xEEF1F5)
    /// Secondary text that still reads at small sizes on every surface.
    static let muted = Color(light: 0x5D6676, dark: 0x9AA3B2)
    /// The window behind the cards, the cards themselves, and their hairline borders.
    static let page = Color(light: 0xF6F7F9, dark: 0x0F1216)
    static let surface = Color(light: 0xFFFFFF, dark: 0x171B21)
    static let border = Color(light: 0xE6E8EC, dark: 0x272C34)
    /// Background of segmented controls and progress tracks.
    static let track = Color(light: 0xF1F3F5, dark: 0x232830)
    /// Tinted backgrounds behind the accent and warning colours (selected sidebar row, change chips).
    static let accentSoft = Color(light: 0xE6F4EC, dark: 0x16302A)
    static let warnSoft = Color(light: 0xFFF4E0, dark: 0x332812)
    static let badSoft = Color(light: 0xFDECEC, dark: 0x3A1D1D)
    /// Annual goals: a thin grey dashed path, so it reads as a guide rather than a balance.
    static let goal = Color(light: 0x8A93A3, dark: 0x9AA3B2)
    static let goalStroke = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 5])
    static let palette: [Color] = [
        Color(light: 0x0F1B2D, dark: 0xC9D3E3), Color(light: 0x0A7A4B, dark: 0x3DDC97), Color(light: 0x5B7FFF, dark: 0x7F9BFF),
        Color(light: 0x9DB3FF, dark: 0x4C5F9E), Color(light: 0xC98A1B, dark: 0xE0A94A), Color(light: 0xB8C0CC, dark: 0x6B7380),
    ]

    static let ownerPalette: [Color] = [
        Color(light: 0x3651D6, dark: 0x7F9BFF), Color(light: 0xA23A72, dark: 0xF08BC0), Color(light: 0x0A7A4B, dark: 0x3DDC97),
        Color(light: 0xC98A1B, dark: 0xE0A94A), Color(light: 0x6A4FB3, dark: 0xA58BF0), Color(light: 0x0F1B2D, dark: 0xC9D3E3),
    ]
    /// The palettes' shades for text, 4.5:1 or better: the colours above are for marks and tints, and several are too
    /// pale to read. Same order as `palette` and `ownerPalette`.
    static let paletteText: [Color] = [
        Color(light: 0x0F1B2D, dark: 0xC9D3E3), Color(light: 0x086B41, dark: 0x3DDC97), Color(light: 0x2F52C8, dark: 0xA3B7FF),
        Color(light: 0x3A55B0, dark: 0xA9B8F0), Color(light: 0x7C5200, dark: 0xE0A94A), Color(light: 0x4F5A69, dark: 0xB8C0CC),
    ]
    static let ownerPaletteText: [Color] = [
        ownerPalette[0], ownerPalette[1], ownerPalette[2],
        Color(light: 0x855800, dark: 0xE0A94A), ownerPalette[4], ownerPalette[5],
    ]
    /// How strong the tint behind an institution's name is.
    static let pillTint = 0.12
    /// Small explanatory text under fields and charts.
    static let footnote = muted
    /// The outline of a box you type in: 3:1 or better against what's around it.
    static let fieldOutline = Color(light: 0x7A8394, dark: 0x7D8595)
    /// Owner names in display order; set by AppModel whenever the ledger reloads.
    static var ownerOrder: [String] = []
    /// Each owner's palette slot, from its ID, so an owner keeps its colour when another is deleted or renamed.
    static var ownerSlots: [String: Int] = [:]

    static func owner(_ o: String) -> Color { ownerSlot(o).map { ownerPalette[$0] } ?? .secondary }

    /// The owner's colour for writing their name in.
    static func ownerText(_ o: String) -> Color { ownerSlot(o).map { ownerPaletteText[$0] } ?? muted }

    private static func ownerSlot(_ o: String) -> Int? {
        (ownerSlots[o] ?? ownerOrder.firstIndex(of: o)).map { $0 % ownerPalette.count }
    }

    /// A steady colour per institution name, toned for legibility in light and dark mode.
    static func institution(_ i: String) -> Color { palette[institutionSlot(i)] }

    /// The institution's colour for writing its name in.
    static func institutionText(_ i: String) -> Color { paletteText[institutionSlot(i)] }

    private static func institutionSlot(_ i: String) -> Int {
        i.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % palette.count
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
    static let pagePadding: CGFloat = 28
    /// Space between the cards on a page.
    static let sectionSpacing: CGFloat = 16
    /// Corner radius of cards.
    static let cardRadius: CGFloat = 16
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
            .fontWeight(.semibold)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .foregroundStyle(warn ? Theme.warn : Theme.accent)
            .background(Capsule().fill(warn ? Theme.warnSoft : Theme.accentSoft))
    }
}

/// A badge with an explanation: clicking it, or pressing it from the keyboard or with VoiceOver, shows the text.
struct BadgeButton: View {
    let text: String
    var warn = false
    let detail: String
    /// The spoken name, saying which row or sign-in the badge is about.
    let label: String
    @State private var showing = false

    var body: some View {
        Button { showing.toggle() } label: { Badge(text, warn: warn).contentShape(Capsule()) }
            .buttonStyle(.plain)
            .help(detail)
            .accessibilityLabel(label)
            .popover(isPresented: $showing) {
                Text(detail).font(.callout).fixedSize(horizontal: false, vertical: true)
                    .frame(width: 260, alignment: .leading).padding(12)
            }
    }
}

/// Institution name in a capsule tinted with that institution's colour. A name too long for its space is cut short,
/// with the whole of it in the tooltip and to VoiceOver.
struct InstitutionPill: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View {
        Text(name)
            .font(.caption.weight(.semibold))
            .lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .foregroundStyle(Theme.institutionText(name))
            .background(Capsule().fill(Theme.institution(name).opacity(Theme.pillTint)))
            .help(name)
            .accessibilityLabel(name)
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
            .frame(width: 18, height: 8)
            Text("Goal path")
        }
        .font(.caption).foregroundStyle(Theme.muted)
    }
}

/// A white card with a hairline border and a soft shadow: the building block of every page.
struct Card<Content: View>: View {
    var padding: CGFloat = 20
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground()
    }
}

extension View {
    /// An outline that shows where a box you type in is; the system's own is too faint.
    func inputOutline(_ color: Color = Theme.fieldOutline, radius: CGFloat = 6) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(color).allowsHitTesting(false))
    }

    /// The card surface on its own, for views that lay out their own padding.
    func cardBackground(radius: CGFloat = Theme.cardRadius) -> some View {
        background(RoundedRectangle(cornerRadius: radius).fill(Theme.surface)
                    .shadow(color: .black.opacity(0.04), radius: 1, y: 1))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.border))
    }

    /// Floating chart tooltips: a small card with a deeper shadow.
    func tooltipCard() -> some View {
        padding(12)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface)
                        .shadow(color: .black.opacity(0.14), radius: 14, y: 8))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border))
    }
}

/// "▲ 0.74%" in a tinted capsule: green for a gain, red for a loss.
struct ChangeChip: View {
    let text: String
    let up: Bool
    init(_ pct: Double?, digits: Int = 2) {
        let p = pct ?? 0
        up = p >= 0
        text = (p >= 0 ? "▲ " : "▼ ") + String(format: "%.\(digits)f%%", abs(p) * 100)
    }
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold)).monospacedDigit()
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(up ? Theme.good : Theme.bad)
            .background(Capsule().fill(up ? Theme.accentSoft : Theme.badSoft))
    }
}

/// A thin rounded progress bar.
struct ProgressTrack: View {
    let fraction: Double
    var color: Color = Theme.accent
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track)
                Capsule().fill(color).frame(width: g.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 6)
    }
}

/// One of the summary cards across the top of a page: a label, a big number and a line of context.
struct StatCard<Footer: View>: View {
    let title: String
    var trailing: String? = nil
    let value: String
    @ViewBuilder var footer: Footer
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.muted)
                Spacer()
                if let trailing { Text(trailing).font(.system(size: 13, weight: .semibold)).monospacedDigit() }
            }
            Text(value).font(.system(size: 30, weight: .semibold)).tracking(-0.6).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            footer.font(.system(size: 13)).foregroundStyle(Theme.muted)
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
        .cardBackground()
    }
}

/// A row of summary cards. Cards share the full width: as many columns as fit (at least 210 pt each), but never
/// more columns than cards, so a short row of cards stretches across the window instead of hugging the left.
struct StatRow<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        StatGridLayout(spacing: Theme.sectionSpacing) { content }
    }
}

struct StatGridLayout: Layout {
    static let minColumnWidth: CGFloat = 210
    var spacing: CGFloat

    /// Columns for `count` cards in `width` points.
    static func columns(count: Int, width: CGFloat, spacing: CGFloat) -> Int {
        guard count > 0 else { return 1 }
        let fit = Int((width + spacing) / (minColumnWidth + spacing))
        return max(1, min(count, fit))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? CGFloat(subviews.count) * Self.minColumnWidth
        let (rows, colWidth) = layoutRows(width: width, subviews: subviews)
        let heights = rows.map { rowHeight($0, colWidth: colWidth, subviews: subviews) }
        let height = heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (rows, colWidth) = layoutRows(width: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            let height = rowHeight(row, colWidth: colWidth, subviews: subviews)
            for (col, index) in row.enumerated() {
                let x = bounds.minX + CGFloat(col) * (colWidth + spacing)
                subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading,
                                      proposal: ProposedViewSize(width: colWidth, height: height))
            }
            y += height + spacing
        }
    }

    private func rowHeight(_ row: [Int], colWidth: CGFloat, subviews: Subviews) -> CGFloat {
        row.map { subviews[$0].sizeThatFits(ProposedViewSize(width: colWidth, height: nil)).height }.max() ?? 0
    }

    /// The subview indices in each row, and the width of one column.
    private func layoutRows(width: CGFloat, subviews: Subviews) -> ([[Int]], CGFloat) {
        let cols = Self.columns(count: subviews.count, width: width, spacing: spacing)
        let colWidth = max(0, (width - spacing * CGFloat(cols - 1)) / CGFloat(cols))
        let indices = Array(subviews.indices)
        let rows = stride(from: 0, to: indices.count, by: cols).map { Array(indices[$0..<min($0 + cols, indices.count)]) }
        return (rows, colWidth)
    }
}

/// A segmented control in the Meridian style: a grey track with the chosen option on a raised white tile.
struct SegmentedTabs<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, label in
                let on = value == selection
                Button { selection = value } label: {
                    Text(label)
                        .font(.system(size: 13, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? Theme.ink : Theme.muted)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 7).fill(Theme.surface)
                                    .shadow(color: .black.opacity(0.1), radius: 1, y: 1)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.track))
        .fixedSize()
    }
}

/// A rounded filter chip: filled navy when chosen, outlined otherwise.
struct FilterPill: View {
    let label: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(selected ? Theme.surface : Theme.muted)
                .padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(selected ? Theme.ink : Theme.surface))
                .overlay(Capsule().strokeBorder(selected ? Theme.ink : Theme.border))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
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

/// Lays its children out left to right, wrapping onto new lines, like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(proposal.width ?? .infinity, subviews)
        let natural = rows.map(\.width).max() ?? 0
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? natural
        return CGSize(width: width,
                      height: rows.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        var cur: [Int] = [], w: CGFloat = 0, h: CGFloat = 0
        for (i, sv) in subviews.enumerated() {
            let size = sv.sizeThatFits(.unspecified)
            if !cur.isEmpty && w + spacing + size.width > width {
                rows.append((cur, w, h)); cur = []; w = 0; h = 0
            }
            w += (cur.isEmpty ? 0 : spacing) + size.width
            h = max(h, size.height)
            cur.append(i)
        }
        if !cur.isEmpty { rows.append((cur, w, h)) }
        return rows
    }
}
