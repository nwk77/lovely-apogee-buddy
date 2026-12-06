import AppKit

/// Menu bar icon: the Apogee "A" mark as a template image, so macOS tints it for light/dark menu bars.
/// Loaded from the app bundle (assets/MenuBarIcon*.png); a drawn "A" is used if the resource is missing.
enum MenuBarIcon {
    enum State { case normal, muted, disconnected }

    static let size = NSSize(width: 20, height: 16)

    @MainActor private static var cache: [State: NSImage] = [:]
    @MainActor private static let logo = NSImage(named: "MenuBarIcon")

    @MainActor static func image(for state: State) -> NSImage {
        if let cached = cache[state] { return cached }
        let logo = logo
        let image = NSImage(size: size, flipped: false) { rect in
            draw(state, logo: logo, in: rect)
            return true
        }
        image.isTemplate = true
        cache[state] = image
        return image
    }

    private static func draw(_ state: State, logo: NSImage?, in rect: NSRect) {
        let alpha: CGFloat = state == .disconnected ? 0.4 : 1
        if let logo {
            logo.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha)
        } else {
            drawFallbackLetter(alpha: alpha)
        }
        guard state == .muted else { return }

        // Slash with a clear halo so it stays legible against the mark.
        let slash = NSBezierPath()
        slash.move(to: NSPoint(x: rect.minX + 2, y: rect.maxY - 1))
        slash.line(to: NSPoint(x: rect.maxX - 2, y: rect.minY + 1))
        slash.lineCapStyle = .round
        NSGraphicsContext.current?.compositingOperation = .clear
        slash.lineWidth = 4.2
        slash.stroke()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        NSColor.black.setStroke()
        slash.lineWidth = 1.7
        slash.stroke()
    }

    private static func drawFallbackLetter(alpha: CGFloat) {
        let letter = NSBezierPath()
        letter.move(to: NSPoint(x: 4.2, y: 1.4))
        letter.line(to: NSPoint(x: 10, y: 14.6))
        letter.line(to: NSPoint(x: 15.8, y: 1.4))
        letter.move(to: NSPoint(x: 6.5, y: 5.6))
        letter.line(to: NSPoint(x: 13.5, y: 5.6))
        letter.lineWidth = 2.1
        letter.lineCapStyle = .round
        letter.lineJoinStyle = .round
        NSColor.black.withAlphaComponent(alpha).setStroke()
        letter.stroke()
    }
}
