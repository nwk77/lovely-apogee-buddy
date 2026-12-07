import AppKit
/// Menu bar icon: the Duet 3 mark (same design as the panel header) drawn as vector art in a template image,
/// so it stays crisp at any size and macOS tints it for light/dark menu bars.
enum MenuBarIcon {
    enum State { case normal, muted, disconnected }

    /// Height of the speaker body in points.
    static let bodyHeight: CGFloat = 18
    static let size = NSSize(width: 16, height: 20)

    @MainActor private static var cache: [State: NSImage] = [:]

    @MainActor static func image(for state: State) -> NSImage {
        if let cached = cache[state] { return cached }
        let image = NSImage(size: size, flipped: false) { rect in
            draw(state, in: rect)
            return true
        }
        image.isTemplate = true
        cache[state] = image
        return image
    }

    private static func draw(_ state: State, in rect: NSRect) {
        let alpha: CGFloat = state == .disconnected ? 0.4 : 1
        // Proportions follow the 23x30 body of the header artwork.
        let u = bodyHeight / 30
        let body = NSRect(x: rect.midX - 11.5 * u, y: rect.midY - 15 * u, width: 23 * u, height: 30 * u)
        NSColor.black.withAlphaComponent(alpha).setFill()
        NSBezierPath(roundedRect: body, xRadius: 2.4 * u, yRadius: 2.4 * u).fill()

        // The speaker ring is a see-through annulus with a solid cap, as in the artwork.
        let center = NSPoint(x: body.midX, y: body.minY + 10 * u)
        NSGraphicsContext.current?.compositingOperation = .copy
        NSColor.black.withAlphaComponent(0.26 * alpha).setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - 6.2 * u, y: center.y - 6.2 * u, width: 12.4 * u, height: 12.4 * u)).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        NSColor.black.withAlphaComponent(alpha).setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - 3 * u, y: center.y - 3 * u, width: 6 * u, height: 6 * u)).fill()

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
}
