import AppKit

/// Menu bar icon: the device mark (same design as the panel header) drawn as vector art. A Duet 3 gets a small
/// two-column LED meter for the SP level above the speaker ring (2 level + 1 red "over" LED per channel); a JAM Plus
/// has no Glue, so its three LEDs show the OUT level (from a process tap) above the gain wheel.
/// The LEDs are not monochrome, so this is not a template image: the body follows the menu bar's appearance through
/// the dynamic `labelColor`, which is resolved each time the image is drawn.
enum MenuBarIcon {
    enum State { case normal, muted, disconnected }

    /// Height of the body in points.
    static let bodyHeight: CGFloat = 20
    static let size = NSSize(width: 18, height: 22)
    /// The JAM Plus is much slimmer than the Duet; this keeps room for the dB readout.
    private static let jamBodyWidth: CGFloat = 11

    private struct Key: Hashable {
        var state: State
        var model: DeviceModel
        var leds: IconLEDs
        var readout: String?
    }

    private static let deepRed = NSColor(srgbRed: 0.85, green: 0.05, blue: 0.05, alpha: 1)
    private static let red = NSColor(srgbRed: 1, green: 0.22, blue: 0.2, alpha: 1)

    @MainActor private static var cache: [Key: NSImage] = [:]

    /// `readout` replaces the speaker ring with a short text (the level in dB) while it is set.
    @MainActor static func image(for state: State, model: DeviceModel = .duet, leds: IconLEDs = IconLEDs(), readout: String? = nil) -> NSImage {
        let key = Key(state: state, model: model, leds: leds, readout: readout)
        if let cached = cache[key] { return cached }
        let image = NSImage(size: size, flipped: false) { rect in
            draw(state, model: model, leds: leds, readout: readout, in: rect)
            return true
        }
        image.isTemplate = false
        cache[key] = image
        return image
    }

    private static func draw(_ state: State, model: DeviceModel, leds: IconLEDs, readout: String?, in rect: NSRect) {
        let alpha: CGFloat = state == .disconnected ? 0.4 : 1
        let ink = NSColor.labelColor
        let body: NSRect
        ink.withAlphaComponent(alpha).setFill()
        switch model {
        case .duet:
            // Proportions follow the 23x30 body of the header artwork.
            let u = bodyHeight / 30
            body = NSRect(x: rect.midX - 11.5 * u, y: rect.midY - 15 * u, width: 23 * u, height: 30 * u)
            NSBezierPath(roundedRect: body, xRadius: 2.4 * u, yRadius: 2.4 * u).fill()

            // Smaller and lower than in the header, to leave the LEDs above as much room as possible.
            let center = NSPoint(x: body.midX, y: body.minY + 4.5)
            if let readout {
                drawReadout(readout, at: center, width: body.width, alpha: alpha)
            } else {
                drawRing(at: center, ink: ink, alpha: alpha)
            }
            drawLEDs(leds, in: body, alpha: alpha)
        case .jamPlus:
            body = NSRect(x: rect.midX - jamBodyWidth / 2, y: rect.midY - bodyHeight / 2, width: jamBodyWidth, height: bodyHeight)
            NSBezierPath(roundedRect: body, xRadius: 2, yRadius: 2).fill()

            let center = NSPoint(x: body.midX, y: body.minY + 6.5)
            if let readout {
                drawReadout(readout, at: center, width: body.width, alpha: alpha)
            } else {
                drawRing(at: center, ink: ink, alpha: alpha)
            }
            drawJamLEDs(leds, in: body, alpha: alpha)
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
        ink.setStroke()
        slash.lineWidth = 1.7
        slash.stroke()
    }

    /// The speaker ring is a see-through annulus with a solid cap, as in the artwork.
    private static func drawRing(at center: NSPoint, ink: NSColor, alpha: CGFloat) {
        let ringRadius: CGFloat = 3.7, capRadius: CGFloat = 1.9
        NSGraphicsContext.current?.compositingOperation = .copy
        ink.withAlphaComponent(0.26 * alpha).setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - ringRadius, y: center.y - ringRadius, width: 2 * ringRadius, height: 2 * ringRadius)).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        ink.withAlphaComponent(alpha).setFill()
        NSBezierPath(ovalIn: NSRect(x: center.x - capRadius, y: center.y - capRadius, width: 2 * capRadius, height: 2 * capRadius)).fill()
    }

    /// The text uses the colour opposite to the body, like the level LEDs. It shrinks to fit narrow bodies.
    private static func drawReadout(_ text: String, at center: NSPoint, width: CGFloat, alpha: CGFloat) {
        let bodyIsLight = (NSColor.labelColor.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0) > 0.5
        // A bold monospaced digit is about 0.62 em wide.
        let fontSize = min(7.5, (width - 1) / (CGFloat(text.count) * 0.62))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold),
            .foregroundColor: NSColor(white: bodyIsLight ? 0.15 : 1, alpha: alpha),
        ]
        let label = NSAttributedString(string: text, attributes: attributes)
        let size = label.size()
        label.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
    }

    /// The JAM Plus's three LEDs as the OUT level meter: two level LEDs (the louder channel) and a red "over" LED.
    private static func drawJamLEDs(_ leds: IconLEDs, in body: NSRect, alpha: CGFloat) {
        let diameter: CGFloat = 2, pitch: CGFloat = 3.2
        let bodyIsLight = (NSColor.labelColor.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0) > 0.5
        let litLevel = NSColor(white: bodyIsLight ? 0.15 : 1, alpha: 1), litRed = bodyIsLight ? deepRed : red
        let unlit = NSColor(white: bodyIsLight ? 0.8 : 0.2, alpha: 1)
        let level = max(leds.left, leds.right), over = leds.leftOver || leds.rightOver
        for index in 0..<3 {
            let isOver = index == IconLEDs.levelCount
            let isLit = isOver ? over : index < level
            let center = NSPoint(x: body.midX + (CGFloat(index) - 1) * pitch, y: body.maxY - 3.5)
            (isLit ? (isOver ? litRed : litLevel) : unlit).withAlphaComponent(alpha).setFill()
            NSBezierPath(ovalIn: NSRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)).fill()
        }
    }

    private static func drawLEDs(_ leds: IconLEDs, in body: NSRect, alpha: CGFloat) {
        let diameter: CGFloat = 2.2
        let pitch: CGFloat = 2.8
        let bottom = body.minY + 10.4
        let bodyIsLight = (NSColor.labelColor.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0) > 0.5
        // Level LEDs use the colour opposite to the body, the over LED stays red (deeper on a light body).
        let litLevel = NSColor(white: bodyIsLight ? 0.15 : 1, alpha: 1), litRed = bodyIsLight ? deepRed : red
        // Unlit LEDs are only a faint shade off the body colour, so the lit ones stand out.
        let unlit = NSColor(white: bodyIsLight ? 0.8 : 0.2, alpha: 1)
        let columns: [(x: CGFloat, lit: Int, over: Bool)] = [
            (body.midX - 1.8, leds.left, leds.leftOver),
            (body.midX + 1.8, leds.right, leds.rightOver),
        ]
        for column in columns {
            for row in 0...IconLEDs.levelCount {
                let isOver = row == IconLEDs.levelCount
                let isLit = isOver ? column.over : row < column.lit
                let center = NSPoint(x: column.x, y: bottom + diameter / 2 + CGFloat(row) * pitch)
                (isLit ? (isOver ? litRed : litLevel) : unlit).withAlphaComponent(alpha).setFill()
                NSBezierPath(ovalIn: NSRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)).fill()
            }
        }
    }
}
