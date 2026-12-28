import AppKit
import SwiftUI

extension View {
    /// Ends a `Table` at its last row instead of stretching it to the window, where its striped rows would run on as
    /// empty ones. With `scrolls`, the table shrinks and scrolls when the window is too short for every row (Ledger,
    /// Accounts); without it, the table is exactly as tall as its rows, for a table inside a page that scrolls itself.
    func fitTableToRows(scrolls: Bool = true) -> some View { modifier(FitTableToRows(scrolls: scrolls)) }
}

private struct FitTableToRows: ViewModifier {
    var scrolls: Bool
    @State private var height: CGFloat?

    func body(content: Content) -> some View {
        content
            .background(TableHeightReader(height: $height))
            .frame(height: scrolls ? nil : (height ?? 300))
            .frame(maxHeight: scrolls ? (height ?? .infinity) : nil)
    }
}

/// Finds the NSTableView behind a SwiftUI `Table` and reports how tall it must be to show every row and no more.
private struct TableHeightReader: NSViewRepresentable {
    @Binding var height: CGFloat?

    func makeNSView(context: Context) -> ReaderView {
        let v = ReaderView()
        v.onHeight = { h in if height != h { height = h } }
        return v
    }

    func updateNSView(_ v: ReaderView, context: Context) {
        v.onHeight = { h in if height != h { height = h } }
        v.scheduleMeasure()
    }

    final class ReaderView: NSView {
        var onHeight: (CGFloat) -> Void = { _ in }
        private weak var table: NSTableView?
        private var observers: [NSObjectProtocol] = []

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleMeasure()
        }

        override func layout() {
            super.layout()
            scheduleMeasure()
        }

        func scheduleMeasure() {
            DispatchQueue.main.async { [weak self] in self?.measure() }
        }

        private func measure() {
            guard window != nil else { return }
            if table == nil { attach() }
            guard let table, let scroll = table.enclosingScrollView else { return }
            let rows = table.numberOfRows
            // Rows in these tables are all one height. Count them rather than asking where the last row ends: while
            // rows are animating in (a search being cleared) the last one isn't in place yet, and the table would
            // stay short.
            let first = rows > 0 ? table.rect(ofRow: 0) : .zero
            let rowsHeight = CGFloat(rows) * first.height + 2 * first.minY
            let insets = scroll.contentView.contentInsets
            // The header normally sits in the clip view's top inset; count it once either way.
            let top = max(insets.top, table.headerView?.frame.height ?? 0)
            let h = (top + rowsHeight + insets.bottom).rounded(.up)
            if h > 0 { onHeight(h) }
        }

        /// The table this view sits behind: the one whose scroll view covers the same place in the window.
        private func attach() {
            guard let root = window?.contentView else { return }
            let mine = convert(bounds, to: nil)
            var best: (NSTableView, CGFloat)?
            func walk(_ v: NSView) {
                if let t = v as? NSTableView, let s = t.enclosingScrollView {
                    let r = s.convert(s.bounds, to: nil)
                    let d = abs(r.minX - mine.minX) + abs(r.maxY - mine.maxY) + abs(r.width - mine.width)
                    if best == nil || d < best!.1 { best = (t, d) }
                }
                v.subviews.forEach(walk)
            }
            walk(root)
            guard let t = best?.0 else { return }
            table = t
            t.postsFrameChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: t, queue: .main) { [weak self] _ in self?.measure() })
        }
    }
}

/// Which columns the Enter balances and Accounts tables have room for; `width` is the space the table is given.
/// A narrower table folds Owner and Institution under the account name, and only then gives up Last month, so
/// Balance, Status and Edit never need scrolling sideways.
struct TableLayout: Hashable {
    var foldsOwnerAndInstitution = false
    var showsLastMonth = true

    static func enter(width: CGFloat) -> TableLayout {
        TableLayout(foldsOwnerAndInstitution: width < 840, showsLastMonth: width >= 600)
    }

    static func accounts(width: CGFloat) -> TableLayout { TableLayout(foldsOwnerAndInstitution: width < 940) }
}
