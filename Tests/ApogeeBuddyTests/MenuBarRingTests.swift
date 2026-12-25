import Testing
@testable import ApogeeBuddy

struct MenuBarRingTests {
    private let range: ClosedRange<Double> = -64...0

    @Test func fractionFollowsTheDBRangeLikeTheFaderThumb() {
        #expect(MenuBarIcon.Ring.fraction(db: -64, range: range) == 0)
        #expect(MenuBarIcon.Ring.fraction(db: -32, range: range) == 0.5)
        #expect(MenuBarIcon.Ring.fraction(db: 0, range: range) == 1)
    }

    @Test func fractionIsClampedAndSafe() {
        #expect(MenuBarIcon.Ring.fraction(db: -80, range: range) == 0)
        #expect(MenuBarIcon.Ring.fraction(db: 6, range: range) == 1)
        #expect(MenuBarIcon.Ring.fraction(db: .nan, range: range) == 0)
        #expect(MenuBarIcon.Ring.fraction(db: -10, range: 0...0) == 0)
    }

    // 7 o'clock is zero volume, 12 o'clock half and 5 o'clock full: the same 300 degrees as a knob or fader.
    @Test func dotTravelsFromSevenThroughTwelveToFiveOClock() {
        func angle(_ db: Double) -> Double { MenuBarIcon.Ring(db: db, range: range, muted: false).clockAngle }
        #expect(angle(-64) == 210)
        #expect(angle(-32) == 360)
        #expect(angle(0) == 510)
        #expect(abs(angle(-48) - 285) < 1e-9)
    }

    @Test func ringIsQuantisedAndKeepsTheMutedFlag() {
        #expect(MenuBarIcon.Ring(db: -64, range: range, muted: false).step == 0)
        #expect(MenuBarIcon.Ring(db: 0, range: range, muted: false).step == MenuBarIcon.Ring.steps)
        // A change too small to move the ring by a step leaves the icon unchanged.
        #expect(MenuBarIcon.Ring(db: -32, range: range, muted: false) == MenuBarIcon.Ring(db: -31.8, range: range, muted: false))
        #expect(MenuBarIcon.Ring(db: -32, range: range, muted: true) != MenuBarIcon.Ring(db: -32, range: range, muted: false))
    }
}
