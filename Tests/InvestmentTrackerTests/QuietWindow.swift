import AppKit

/// A window that can sit off every screen, and whose sheets are as invisible as it is.
final class QuietWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func beginSheet(_ sheet: NSWindow, completionHandler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        sheet.alphaValue = 0
        super.beginSheet(sheet, completionHandler: completionHandler)
    }
}
