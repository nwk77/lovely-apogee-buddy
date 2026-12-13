import AppKit
import SwiftUI

/// How the channel the hardware knob controls is marked: its icon sits in a disc filled with the system accent
/// colour. The panel is translucent, so its background follows the wallpaper and a coloured glyph can end up with
/// almost no contrast (the accent blue on a grey dark-mode panel is about 1:1). A filled disc with a white or black
/// glyph keeps its contrast whatever is behind the panel.
enum ActiveChip {
    struct RGB: Equatable {
        var r: Double, g: Double, b: Double
        static let white = RGB(r: 1, g: 1, b: 1)
        static let black = RGB(r: 0, g: 0, b: 0)

        func darkened(by fraction: Double) -> RGB {
            RGB(r: r * (1 - fraction), g: g * (1 - fraction), b: b * (1 - fraction))
        }
    }

    static let diameter: CGFloat = 24
    /// WCAG's threshold for normal-size text, used here for the glyph on its disc.
    nonisolated static let minimumContrast = 4.5
    /// How far the accent colour may be darkened to make white readable on it, before black is used instead.
    nonisolated static let maxDarkening = 0.3

    nonisolated static func luminance(_ color: RGB) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color.r) + 0.7152 * linear(color.g) + 0.0722 * linear(color.b)
    }

    nonisolated static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// White on the accent colour, darkened a little if that is what it takes; black on the accent colour when the
    /// accent is too light for that (yellow, orange, green).
    nonisolated static func style(for accent: RGB) -> (fill: RGB, glyph: RGB) {
        for step in 0...3 {
            let fill = accent.darkened(by: maxDarkening / 3 * Double(step))
            if contrast(.white, fill) >= minimumContrast { return (fill, .white) }
        }
        return (accent, .black)
    }

    private static func resolved(_ appearance: NSAppearance, glyph: Bool) -> NSColor {
        var color = NSColor.controlAccentColor
        appearance.performAsCurrentDrawingAppearance { color = NSColor.controlAccentColor }
        let srgb = color.usingColorSpace(.sRGB) ?? color
        let style = style(for: RGB(r: srgb.redComponent, g: srgb.greenComponent, b: srgb.blueComponent))
        let chosen = glyph ? style.glyph : style.fill
        return NSColor(srgbRed: chosen.r, green: chosen.g, blue: chosen.b, alpha: 1)
    }

    static let fill = Color(nsColor: NSColor(name: nil) { resolved($0, glyph: false) })
    static let glyph = Color(nsColor: NSColor(name: nil) { resolved($0, glyph: true) })
}

extension View {
    /// Frames the icon as a square and, for the active channel, puts it on the accent disc.
    func channelIconSlot(isActive: Bool) -> some View {
        frame(width: ActiveChip.diameter, height: ActiveChip.diameter)
            .background { if isActive { Circle().fill(ActiveChip.fill) } }
    }
}
