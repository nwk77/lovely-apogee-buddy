import AppKit
import SwiftUI

/// A small rotary knob that shows its value (whole dB, no unit) in the centre, with a continuous light bar around it.
/// Drag up/down or scroll to change it.
struct GainKnob: NSViewRepresentable {
    var value: Double
    var range: ClosedRange<Double>
    var isEnabled: Bool
    var muted: Bool
    /// The input or output is clipping: a red dot appears in the middle of the dial (ring and value are unchanged).
    var clipped = false
    /// False for a read-only dial that only reports clipping (inputs without a gain control).
    var showsValue = true
    var accessibilityLabel: String
    var onChange: (Double) -> Void

    func makeNSView(context: Context) -> KnobView { KnobView() }

    func updateNSView(_ view: KnobView, context: Context) {
        view.onChange = onChange
        view.range = range
        view.isEnabledState = isEnabled
        view.muted = muted
        view.clipped = clipped
        view.showsValue = showsValue
        view.setAccessibilityLabel(accessibilityLabel)
        view.setValue(value)
    }
}

final class KnobView: NSView {
    var onChange: (Double) -> Void = { _ in }
    var range: ClosedRange<Double> = -64...0 { didSet { if range != oldValue { needsDisplay = true } } }
    var isEnabledState = true { didSet { if isEnabledState != oldValue { needsDisplay = true } } }
    var muted = false { didSet { if muted != oldValue { needsDisplay = true } } }
    var clipped = false { didSet { if clipped != oldValue { needsDisplay = true } } }
    var showsValue = true { didSet { if showsValue != oldValue { needsDisplay = true } } }

    private(set) var value: Double = 0
    private var dragStartY: CGFloat = 0
    private var dragStartValue: Double = 0
    private var isDragging = false
    private var scrollRemainder: CGFloat = 0

    /// Points of vertical drag per dB, and trackpad scroll points per dB.
    private static let dragPointsPerDB: CGFloat = 4
    private static let scrollPointsPerDB: CGFloat = 6

    /// Clock angles, clockwise from 12 o'clock: the light bar runs from 7 o'clock through 12 to 5 o'clock.
    private static let ringStart = 210.0
    private static let ringSweep = 300.0
    private static let ringWidth: CGFloat = 2.5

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
        // Ignore echoes while the user is dragging so the knob doesn't fight the hardware's reply.
        guard !isDragging, newValue != value else { return }
        value = newValue
        setAccessibilityValue(Int(newValue.rounded()))
        needsDisplay = true
    }

    override func resetCursorRects() {
        if isEnabledState { addCursorRect(bounds, cursor: .resizeUpDown) }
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
        dragStartY = event.locationInWindow.y
        dragStartValue = value
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        // Shift = fine adjustment.
        let divisor = event.modifierFlags.contains(.shift) ? Self.dragPointsPerDB * 4 : Self.dragPointsPerDB
        commit(dragStartValue + (event.locationInWindow.y - dragStartY) / divisor)
    }

    override func mouseUp(with event: NSEvent) {
        isDragging = false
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
        let size = min(bounds.width, bounds.height)
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let radius = size / 2 - 1

        let body = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        body.fill()
        NSColor.separatorColor.setStroke()
        body.lineWidth = 0.5
        body.stroke()

        let span = range.upperBound - range.lowerBound
        let fraction = span > 0 ? min(max((value - range.lowerBound) / span, 0), 1) : 0
        let ringRadius = radius - Self.ringWidth / 2 - 0.5
        if clipped {
            // A red dot in the middle, kept clear of the ring; the ring and the value keep their colours.
            let dot = ringRadius - Self.ringWidth / 2 - 2.5
            NSColor.systemRed.withAlphaComponent(0.85).setFill()
            NSBezierPath(ovalIn: NSRect(x: center.x - dot, y: center.y - dot, width: dot * 2, height: dot * 2)).fill()
        }
        // AppKit arcs use degrees counter-clockwise from 3 o'clock; convert from clock angles and sweep clockwise.
        let startAngle = 90 - Self.ringStart
        func arc(sweepFraction: Double) -> NSBezierPath {
            let path = NSBezierPath()
            path.appendArc(
                withCenter: center, radius: ringRadius,
                startAngle: startAngle, endAngle: startAngle - Self.ringSweep * sweepFraction, clockwise: true
            )
            path.lineWidth = Self.ringWidth
            path.lineCapStyle = .round
            return path
        }

        NSColor.tertiaryLabelColor.withAlphaComponent(0.35).setStroke()
        arc(sweepFraction: 1).stroke()
        if isEnabledState, fraction > 0 {
            (muted ? NSColor.tertiaryLabelColor : NSColor.controlAccentColor).setStroke()
            arc(sweepFraction: fraction).stroke()
        }

        guard showsValue else { return }
        let text = isEnabledState ? "\(Int(value.rounded()))" : "—"
        let color: NSColor = !isEnabledState || muted ? .tertiaryLabelColor : .labelColor
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 8, weight: .medium),
            .foregroundColor: color,
        ]
        let label = NSAttributedString(string: text, attributes: attributes)
        let labelSize = label.size()
        label.draw(at: NSPoint(x: center.x - labelSize.width / 2, y: center.y - labelSize.height / 2))
    }
}
