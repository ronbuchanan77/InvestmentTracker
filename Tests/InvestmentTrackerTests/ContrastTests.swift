import AppKit
import SwiftUI
import Testing
@testable import InvestmentTracker

/// WCAG contrast of the colours the pages draw with, in both appearances, on every background they sit on:
/// 4.5:1 for small text, 3:1 for the outline of a box you type in.
private struct RGB {
    var r, g, b, a: Double

    init(_ c: NSColor) {
        let s = c.usingColorSpace(.sRGB)!
        (r, g, b, a) = (s.redComponent, s.greenComponent, s.blueComponent, s.alphaComponent)
    }

    /// This colour, at `opacity`, painted over an opaque one.
    func over(_ under: RGB, opacity: Double = 1) -> RGB {
        let k = a * opacity
        var out = under
        (out.r, out.g, out.b) = (r * k + under.r * (1 - k), g * k + under.g * (1 - k), b * k + under.b * (1 - k))
        return out
    }

    private var luminance: Double {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    func contrast(on under: RGB) -> Double {
        let x = over(under).luminance, y = under.luminance
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}

private func inBothAppearances(_ check: (String, [(String, RGB)]) -> Void) {
    for (mode, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
            check(mode, [("card", RGB(NSColor(Theme.surface))), ("page", RGB(NSColor(Theme.page))),
                         ("striped row", RGB(NSColor.alternatingContentBackgroundColors[1])
                             .over(RGB(NSColor(Theme.surface)))),
                         ("window", RGB(NSColor.windowBackgroundColor))])
        }
    }
}

private func expect(_ ratio: Double, atLeast minimum: Double, _ what: String) {
    #expect(ratio >= minimum, "\(what): \(String(format: "%.2f", ratio)):1, needs \(minimum):1")
}

@Test func institutionPillTextReadsOnItsTint() {
    #expect(Theme.paletteText.count == Theme.palette.count)
    inBothAppearances { mode, backgrounds in
        for (i, (text, colour)) in zip(Theme.paletteText, Theme.palette).enumerated() {
            for (where_, background) in backgrounds {
                let tint = RGB(NSColor(colour)).over(background, opacity: Theme.pillTint)
                expect(RGB(NSColor(text)).contrast(on: tint), atLeast: 4.5, "\(mode) pill \(i) on \(where_)")
            }
        }
    }
}

@Test func ownerNamesRead() {
    #expect(Theme.ownerPaletteText.count == Theme.ownerPalette.count)
    inBothAppearances { mode, backgrounds in
        for (i, text) in Theme.ownerPaletteText.enumerated() {
            for (where_, background) in backgrounds {
                expect(RGB(NSColor(text)).contrast(on: background), atLeast: 4.5, "\(mode) owner \(i) on \(where_)")
            }
        }
    }
}

@Test func footnotesRead() {
    inBothAppearances { mode, backgrounds in
        for (where_, background) in backgrounds {
            expect(RGB(NSColor(Theme.footnote)).contrast(on: background), atLeast: 4.5, "\(mode) footnote on \(where_)")
        }
    }
}

@Test func inputOutlinesShow() {
    inBothAppearances { mode, backgrounds in
        for (where_, background) in backgrounds {
            expect(RGB(NSColor(Theme.fieldOutline)).contrast(on: background), atLeast: 3, "\(mode) outline on \(where_)")
        }
    }
}
