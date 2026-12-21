import AppKit

/// The menu bar icon (decision 4B-3): the app icon's mouse as a line drawing, with the red axis of
/// the app icon as a line running through it, top to bottom, and the wheel as a small block on it.
/// While a launcher-started game has Game Mode on (HH2) the mouse is filled, with the seam and the
/// wheel cut out of it.
///
/// Drawn in code rather than shipped as a picture: it's a few rectangles, so it stays sharp at any
/// scale. It's a template image, so macOS tints it for light and dark menu bars and for the
/// highlighted state; colour has no place here (the red belongs to the app icon).
///
/// The one exception is the red dot while an update is waiting (U4). A template image can't hold a
/// colour, so the image only leaves a gap for it and UpdateDotView draws it on top.
enum MenuBarIcon {
    static let size = NSSize(width: 22, height: 22)
    /// The dot, at the mouse's top right. In points from the bottom left, like `draw`.
    static let dot = NSRect(x: 15.2, y: 14.6, width: 5, height: 5)

    static func image(gameModeOn: Bool, updateWaiting: Bool = false) -> NSImage {
        let image = NSImage(size: size, flipped: false) { rect in
            draw(filled: gameModeOn, in: rect)
            if updateWaiting { clearGapForDot() }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Sleight" + (gameModeOn ? ", Game Mode on" : "")
            + (updateWaiting ? ", update available" : "")
        return image
    }

    /// A ring of menu bar around the dot, so it stands apart from the mouse.
    private static func clearGapForDot() {
        NSGraphicsContext.current?.compositingOperation = .clear
        NSBezierPath(ovalIn: dot.insetBy(dx: -1.2, dy: -1.2)).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
    }

    /// In points, in a 22 pt square. AppKit's y grows upward, so the wheel's y is near the top.
    private static func draw(filled: Bool, in rect: NSRect) {
        let mouseW: CGFloat = 10, mouseH: CGFloat = 15, line: CGFloat = 1.3
        let mouse = NSRect(x: rect.midX - mouseW / 2, y: rect.midY - mouseH / 2, width: mouseW, height: mouseH)
        let outline = NSBezierPath(roundedRect: mouse, xRadius: mouseW / 2, yRadius: mouseW / 2)
        let axis = NSRect(x: rect.midX - line / 2, y: rect.midY - 9, width: line, height: 18)
        let wheel = NSRect(x: rect.midX - 1.6, y: mouse.maxY - 6, width: 3.2, height: 4)

        NSColor.black.set()   // any opaque colour: a template image only keeps the shape
        guard filled else {
            outline.lineWidth = line
            outline.stroke()
            axis.fill()
            wheel.fill()
            return
        }
        // Filled: a solid mouse, the axis running on past it, then the seam and a ring around the
        // wheel cut out (cleared), so the wheel stands apart from the body.
        outline.fill()
        axis.fill()
        NSGraphicsContext.current?.compositingOperation = .clear
        NSRect(x: axis.minX, y: mouse.minY + 1, width: line, height: mouseH - 2).fill()
        wheel.insetBy(dx: -0.8, dy: -0.8).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        wheel.insetBy(dx: 0.6, dy: 0.6).fill()
    }
}

/// The red dot, laid over the icon in the status item's button. Clicks go through to the button.
final class UpdateDotView: NSView {
    /// Centred like the button's image, so the dot sits in the gap MenuBarIcon leaves for it.
    init(in button: NSView) {
        let icon = MenuBarIcon.size
        super.init(frame: NSRect(x: (button.bounds.width - icon.width) / 2, y: (button.bounds.height - icon.height) / 2,
                                 width: icon.width, height: icon.height))
        autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemRed.setFill()
        NSBezierPath(ovalIn: MenuBarIcon.dot).fill()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
