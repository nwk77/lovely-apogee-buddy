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

    /// The volume dot on the circle's ring. Quantised, so the cache of drawn images stays small and the icon is only
    /// redrawn when the dot visibly moves.
    struct Ring: Hashable {
        static let steps = 64
        var step: Int
        /// The channel is muted: the dot keeps its position but is drawn faint.
        var muted: Bool

        /// The dot travels the same 300° as a fader or knob: 0 volume at 7 o'clock, half at 12, full at 5.
        nonisolated static let startClockAngle = 210.0
        nonisolated static let sweep = 300.0

        /// Clock angle of the dot in degrees clockwise from 12 o'clock.
        nonisolated var clockAngle: Double {
            Self.startClockAngle + Self.sweep * Double(step) / Double(Self.steps)
        }

        /// Volume as a fraction of the channel's dB range, like the position of its fader thumb.
        nonisolated static func fraction(db: Double, range: ClosedRange<Double>) -> Double {
            let span = range.upperBound - range.lowerBound
            guard span > 0, db.isFinite else { return 0 }
            return min(max((db - range.lowerBound) / span, 0), 1)
        }

        init(db: Double, range: ClosedRange<Double>, muted: Bool) {
            step = Int((Self.fraction(db: db, range: range) * Double(Self.steps)).rounded())
            self.muted = muted
        }
    }

    private struct Key: Hashable {
        var state: State
        var model: DeviceModel
        var leds: IconLEDs
        var readout: String?
        var ring: Ring?
    }

    private static let deepRed = NSColor(srgbRed: 0.85, green: 0.05, blue: 0.05, alpha: 1)
    private static let red = NSColor(srgbRed: 1, green: 0.22, blue: 0.2, alpha: 1)

    @MainActor private static var cache: [Key: NSImage] = [:]

    /// `readout` replaces the level LEDs with a short text (the level in dB) while it is set; `ring` puts a
    /// volume dot on the circle's ring.
    @MainActor static func image(
        for state: State, model: DeviceModel = .duet, leds: IconLEDs = IconLEDs(), readout: String? = nil, ring: Ring? = nil
    ) -> NSImage {
        let key = Key(state: state, model: model, leds: leds, readout: readout, ring: ring)
        if let cached = cache[key] { return cached }
        if cache.count > 4000 { cache.removeAll() }
        let image = NSImage(size: size, flipped: false) { rect in
            draw(state, model: model, leds: leds, readout: readout, ring: ring, in: rect)
            return true
        }
        image.isTemplate = false
        cache[key] = image
        return image
    }

    private static func draw(_ state: State, model: DeviceModel, leds: IconLEDs, readout: String?, ring: Ring?, in rect: NSRect) {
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
            drawRing(at: NSPoint(x: body.midX, y: body.minY + 5), ink: ink, alpha: alpha, fill: ring)
            if let readout {
                drawReadout(readout, at: NSPoint(x: body.midX, y: body.minY + ledsCenterOffset), width: body.width, alpha: alpha)
            } else {
                drawLEDs(leds, in: body, alpha: alpha)
            }
        case .jamPlus:
            body = NSRect(x: rect.midX - jamBodyWidth / 2, y: rect.midY - bodyHeight / 2, width: jamBodyWidth, height: bodyHeight)
            NSBezierPath(roundedRect: body, xRadius: 2, yRadius: 2).fill()

            drawRing(at: NSPoint(x: body.midX, y: body.minY + 6.5), ink: ink, alpha: alpha, fill: ring)
            if let readout {
                drawReadout(readout, at: NSPoint(x: body.midX, y: body.maxY - jamLEDsInset - 0.7), width: body.width, alpha: alpha)
            } else {
                drawJamLEDs(leds, in: body, alpha: alpha)
            }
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

    /// The circle: a see-through ring with a solid cap, as in the artwork. With a `Ring`, a dot on the ring marks the
    /// volume: 7 o'clock is zero, 12 o'clock half and 5 o'clock full, like the faders' scale. The dot is as big as the
    /// ring allows, since a small one is unreadable at menu bar size.
    private static func drawRing(at center: NSPoint, ink: NSColor, alpha: CGFloat, fill: Ring?) {
        let outerRadius: CGFloat = 4.5, capRadius: CGFloat = 1.4
        func disc(_ radius: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
        }
        NSGraphicsContext.current?.compositingOperation = .copy
        ink.withAlphaComponent(0.26 * alpha).setFill()
        disc(outerRadius).fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        ink.withAlphaComponent(alpha).setFill()
        disc(capRadius).fill()

        guard let fill else { return }
        let radians = fill.clockAngle * .pi / 180
        let orbit = (outerRadius + capRadius) / 2
        let dot = NSRect(x: center.x + orbit * CGFloat(sin(radians)) - dotRadius, y: center.y + orbit * CGFloat(cos(radians)) - dotRadius,
                         width: 2 * dotRadius, height: 2 * dotRadius)
        ink.withAlphaComponent((fill.muted ? mutedDotAlpha : 1) * alpha).setFill()
        NSBezierPath(ovalIn: dot).fill()
    }

    /// The ring is 3.1 pt wide. Any bigger and the dot, which has the body's colour, touches the cap at 12 o'clock and
    /// the two read as one blob at menu bar size; this leaves 0.35 pt to the cap and to the body.
    private static let dotRadius: CGFloat = 1.2
    private static let mutedDotAlpha: CGFloat = 0.45

    /// Where the level LEDs are: the centre of the Duet's 2x3 block above its ring, and the JAM Plus's row near its top.
    /// The dB readout takes their place while the volume changes, so the ring (with its volume tick) stays visible.
    private static let ledsCenterOffset: CGFloat = 14.3
    private static let jamLEDsInset: CGFloat = 3.5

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
        // Centred on the digits, not on the line box, whose descender would push the number up.
        let font = attributes[.font] as! NSFont
        label.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - font.capHeight / 2 + font.descender))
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
            let center = NSPoint(x: body.midX + (CGFloat(index) - 1) * pitch, y: body.maxY - jamLEDsInset)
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
