import Testing
@testable import ApogeeBuddy

struct ActiveChipTests {
    private func rgb(_ r: Double, _ g: Double, _ b: Double) -> ActiveChip.RGB { .init(r: r / 255, g: g / 255, b: b / 255) }

    // The macOS accent colours (dark appearance values).
    private var accents: [String: ActiveChip.RGB] {
        ["blue": rgb(10, 132, 255), "purple": rgb(175, 82, 222), "pink": rgb(255, 55, 95), "red": rgb(255, 69, 58),
         "orange": rgb(255, 159, 10), "yellow": rgb(255, 204, 0), "green": rgb(48, 209, 88), "graphite": rgb(152, 152, 157)]
    }

    @Test func glyphIsReadableOnEveryAccentColour() {
        for (name, accent) in accents {
            let style = ActiveChip.style(for: accent)
            #expect(ActiveChip.contrast(style.glyph, style.fill) >= ActiveChip.minimumContrast, "\(name)")
        }
    }

    @Test func blueGetsAWhiteGlyphOnADarkenedDisc() {
        let style = ActiveChip.style(for: accents["blue"]!)
        #expect(style.glyph == .white)
        #expect(style.fill != accents["blue"])
        #expect(style.fill.b <= accents["blue"]!.b)
    }

    @Test func lightAccentsGetABlackGlyphOnTheUntouchedColour() {
        for name in ["yellow", "orange", "green"] {
            let style = ActiveChip.style(for: accents[name]!)
            #expect(style.glyph == .black, "\(name)")
            #expect(style.fill == accents[name], "\(name)")
        }
    }

    @Test func darkeningNeverGoesPastTheLimit() {
        for (_, accent) in accents {
            let fill = ActiveChip.style(for: accent).fill
            #expect(fill.r >= accent.r * (1 - ActiveChip.maxDarkening) - 1e-9)
        }
    }
}
