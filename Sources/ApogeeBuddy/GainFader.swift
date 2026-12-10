import AppKit
import SwiftUI

/// The translucent thumb of a vertical gain fader, with the value (whole dB, no unit) in its centre.
/// It is drawn over the meter bars inside the track, so it covers the whole track and handles all input: drag the
/// thumb, click the track to jump there, or scroll.
struct GainFader: NSViewRepresentable {
    var value: Double
    var range: ClosedRange<Double>
    var isEnabled: Bool
    var muted: Bool
    var accessibilityLabel: String
    var onChange: (Double) -> Void

    func makeNSView(context: Context) -> FaderView { FaderView() }

    func updateNSView(_ view: FaderView, context: Context) {
        view.onChange = onChange
        view.range = range
        view.isEnabledState = isEnabled
        view.muted = muted
        view.setAccessibilityLabel(accessibilityLabel)
        view.setValue(value)
    }
}

final class FaderView: NSView {
    var onChange: (Double) -> Void = { _ in }
    var range: ClosedRange<Double> = -64...0 { didSet { if range != oldValue { needsDisplay = true } } }
    var isEnabledState = true { didSet { if isEnabledState != oldValue { needsDisplay = true } } }
    var muted = false { didSet { if muted != oldValue { needsDisplay = true } } }

    private(set) var value: Double = 0
    private var dragStartY: CGFloat = 0
    private var dragStartValue: Double = 0
    private var dragFine = false
    private var isDragging = false { didSet { if isDragging != oldValue { needsDisplay = true } } }
    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    private var hoverArea: NSTrackingArea?
    /// The pointer is hidden while dragging, otherwise it covers the thumb and its value.
    private(set) var cursorHidden = false
    private var scrollRemainder: CGFloat = 0

    /// Trackpad scroll points per dB.
    private static let scrollPointsPerDB: CGFloat = 6
    /// Shift = fine adjustment: a quarter of the normal speed.
    private static let fineFactor = 0.25

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { isEnabledState }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityRole(.slider)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }

    func setValue(_ newValue: Double) {
        // Ignore echoes while the user is dragging so the fader doesn't fight the hardware's reply.
        guard !isDragging, newValue != value else { return }
        value = newValue
        setAccessibilityValue(Int(newValue.rounded()))
        needsDisplay = true
    }

    override func resetCursorRects() {
        if isEnabledState { addCursorRect(bounds, cursor: Self.hoverCursor) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }

    override func mouseExited(with event: NSEvent) { isHovered = false }

    /// A pair of small up/down arrows, smaller than the system's resize cursor, so it hides less of the value in
    /// the thumb.
    static let hoverCursor: NSCursor = {
        let size = NSSize(width: 9, height: 14)
        let image = NSImage(size: size, flipped: false) { _ in
            let margin: CGFloat = 0.5, gap: CGFloat = 2
            let arrowHeight = (size.height - 2 * margin - gap) / 2
            let midX = size.width / 2
            let arrows = NSBezierPath()
            let upBase = size.height - margin - arrowHeight
            arrows.move(to: NSPoint(x: midX, y: size.height - margin))
            arrows.line(to: NSPoint(x: size.width - margin, y: upBase))
            arrows.line(to: NSPoint(x: margin, y: upBase))
            arrows.close()
            let downBase = margin + arrowHeight
            arrows.move(to: NSPoint(x: midX, y: margin))
            arrows.line(to: NSPoint(x: size.width - margin, y: downBase))
            arrows.line(to: NSPoint(x: margin, y: downBase))
            arrows.close()
            arrows.lineJoinStyle = .round
            NSColor.white.setStroke()
            arrows.lineWidth = 1.2
            arrows.stroke()
            NSColor.black.setFill()
            arrows.fill()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }()

    // MARK: Geometry

    /// The centre of the thumb runs between these y values; the room above is the track's clip indicator.
    private var travel: ClosedRange<CGFloat> {
        let radius = VerticalLayout.thumbDiameter / 2
        let low = VerticalLayout.thumbBottomInset + radius
        let high = max(bounds.height - VerticalLayout.thumbTopInset - radius, low + 1)
        return low...high
    }

    private var pointsPerDB: CGFloat {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? (travel.upperBound - travel.lowerBound) / span : 1
    }

    private func centerY(for value: Double) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        let fraction = span > 0 ? min(max((value - range.lowerBound) / span, 0), 1) : 0
        return travel.lowerBound + CGFloat(fraction) * (travel.upperBound - travel.lowerBound)
    }

    private func value(atY y: CGFloat) -> Double {
        range.lowerBound + Double((y - travel.lowerBound) / pointsPerDB)
    }

    // MARK: Input

    private func commit(_ proposed: Double) {
        let clamped = min(max(proposed.rounded(), range.lowerBound), range.upperBound)
        guard clamped != value else { return }
        value = clamped
        setAccessibilityValue(Int(clamped))
        needsDisplay = true
        onChange(clamped)
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabledState else { return }
        isDragging = true
        hideCursor()
        let y = convert(event.locationInWindow, from: nil).y
        // Pressing the track away from the thumb moves the thumb there; pressing the thumb keeps its offset.
        if abs(y - centerY(for: value)) > VerticalLayout.thumbDiameter / 2 { commit(value(atY: y)) }
        anchorDrag(at: y, fine: event.modifierFlags.contains(.shift))
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let y = convert(event.locationInWindow, from: nil).y
        let fine = event.modifierFlags.contains(.shift)
        // Changing speed mid-drag restarts from the current spot, so the thumb doesn't jump.
        if fine != dragFine { anchorDrag(at: y, fine: fine) }
        let factor = fine ? Self.fineFactor : 1
        commit(dragStartValue + Double((y - dragStartY) / pointsPerDB) * factor)
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
        showCursor()
    }

    private func hideCursor() {
        guard !cursorHidden else { return }
        NSCursor.hide()
        cursorHidden = true
    }

    /// Hiding and showing must stay balanced, or the pointer stays invisible.
    private func showCursor() {
        guard cursorHidden else { return }
        NSCursor.unhide()
        cursorHidden = false
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            isDragging = false
            isHovered = false
            showCursor()
        }
    }

    private func anchorDrag(at y: CGFloat, fine: Bool) {
        dragStartY = y
        dragStartValue = value
        dragFine = fine
    }

    override func scrollWheel(with event: NSEvent) {
        guard isEnabledState else { return }
        let step = event.hasPreciseScrollingDeltas ? Self.scrollPointsPerDB : 1
        // Physical up = louder, whichever way "natural scrolling" is set.
        scrollRemainder += event.scrollingDeltaY * (event.isDirectionInvertedFromDevice ? -1 : 1)
        let steps = (scrollRemainder / step).rounded(.towardZero)
        guard steps != 0 else { return }
        scrollRemainder -= steps * step
        commit(value + Double(steps))
    }

    override func accessibilityPerformIncrement() -> Bool {
        guard isEnabledState else { return false }
        commit(value + 1)
        return true
    }

    override func accessibilityPerformDecrement() -> Bool {
        guard isEnabledState else { return false }
        commit(value - 1)
        return true
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let pressed = isDragging && isEnabledState
        // Pressed, the thumb sinks a little: slightly smaller, with a tighter shadow.
        let diameter = VerticalLayout.thumbDiameter * (pressed ? 0.96 : 1)
        let thumb = NSRect(x: bounds.midX - diameter / 2, y: centerY(for: value) - diameter / 2, width: diameter, height: diameter)
        let dimmed: CGFloat = isEnabledState && !muted ? 1 : 0.55
        let highlight: CGFloat = isEnabledState && (isHovered || pressed) ? 0.1 : 0

        // Frosted glass: a translucent white disc, so the meter bars underneath stay visible, with a hairline edge
        // and a soft shadow that keeps it readable on a light panel.
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.4 : 0.22)
        shadow.shadowBlurRadius = pressed ? 1.5 : 2.5
        shadow.shadowOffset = NSSize(width: 0, height: pressed ? -0.5 : -1)
        shadow.set()
        NSColor.white.withAlphaComponent(((isDark ? 0.6 : 0.68) + highlight) * dimmed).setFill()
        NSBezierPath(ovalIn: thumb).fill()
        NSGraphicsContext.restoreGraphicsState()

        let edge = NSBezierPath(ovalIn: thumb.insetBy(dx: 0.25, dy: 0.25))
        edge.lineWidth = 0.5
        (isDark ? NSColor.white.withAlphaComponent(0.6 * dimmed) : NSColor.black.withAlphaComponent(0.2 * dimmed)).setStroke()
        edge.stroke()
        if isDark {
            // A dark ring just outside the edge separates the light disc from the green bars around it.
            let ring = NSBezierPath(ovalIn: thumb.insetBy(dx: -0.5, dy: -0.5))
            ring.lineWidth = 1
            NSColor.black.withAlphaComponent(0.35 * dimmed).setStroke()
            ring.stroke()
        }

        let text = isEnabledState ? "\(Int(value.rounded()))" : "—"
        // The thumb is light in both appearances (it sits over the green meter bars), so the value is dark text
        // there too; a muted or disabled thumb is dimmed, and its value goes with it.
        let color: NSColor = !isEnabledState || muted ? .tertiaryLabelColor : NSColor.black.withAlphaComponent(0.88)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .bold),
            .foregroundColor: color,
        ]
        let label = NSAttributedString(string: text, attributes: attributes)
        let size = label.size()
        label.draw(at: NSPoint(x: thumb.midX - size.width / 2, y: thumb.midY - size.height / 2))
    }
}
