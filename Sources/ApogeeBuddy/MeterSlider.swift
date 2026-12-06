import AppKit
import SwiftUI

/// A native small NSSlider whose track also shows a live stereo level (two thin bars, left over right),
/// drawn between the system track and the knob.
struct MeterSlider: NSViewRepresentable {
    var value: Double
    var range: ClosedRange<Double>
    var isEnabled: Bool
    /// Left/right level as 0…1 fractions of the track width, independent of `value`; nil hides it.
    var meter: (left: CGFloat, right: CGFloat)?
    var accessibilityLabel: String
    var onChange: (Double) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    func makeNSView(context: Context) -> NSSlider {
        let slider = NSSlider()
        slider.cell = MeterSliderCell()
        slider.controlSize = .small
        slider.isContinuous = true
        slider.target = context.coordinator
        slider.action = #selector(Coordinator.changed(_:))
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.onChange = onChange
        if slider.minValue != range.lowerBound { slider.minValue = range.lowerBound }
        if slider.maxValue != range.upperBound { slider.maxValue = range.upperBound }
        if slider.isEnabled != isEnabled { slider.isEnabled = isEnabled }
        slider.setAccessibilityLabel(accessibilityLabel)
        if !context.coordinator.isTracking, slider.doubleValue != value { slider.doubleValue = value }

        guard let cell = slider.cell as? MeterSliderCell else { return }
        let shown = isEnabled ? meter : nil
        // Skip sub-pixel changes so an idle signal doesn't trigger redraws.
        func differs(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) > 0.002 }
        let changed: Bool
        switch (cell.meter, shown) {
        case (nil, nil): changed = false
        case let (old?, new?): changed = differs(old.left, new.left) || differs(old.right, new.right)
        default: changed = true
        }
        if changed {
            cell.meter = shown
            slider.needsDisplay = true
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var onChange: (Double) -> Void
        private(set) var isTracking = false

        init(onChange: @escaping (Double) -> Void) { self.onChange = onChange }

        @objc func changed(_ sender: NSSlider) {
            let type = NSApp.currentEvent?.type
            isTracking = type == .leftMouseDown || type == .leftMouseDragged
            onChange(sender.doubleValue)
        }
    }
}

final class MeterSliderCell: NSSliderCell {
    /// Left/right level as 0…1 fractions of the track; nil hides the meter.
    var meter: (left: CGFloat, right: CGFloat)?

    /// Colour changes at -18 and -6 dBFS on a -60…0 dBFS scale, matching the input meters.
    private static let gradient = NSGradient(
        colorsAndLocations:
            (NSColor.systemGreen, 0),
            (NSColor.systemGreen, 42.0 / 60),
            (NSColor.systemYellow, 54.0 / 60),
            (NSColor.systemRed, 1)
    )!

    /// Total meter height is 2 × 3 + 3 = 9 pt. It is centred on the system track,
    /// so the gap between the channels lets the blue value fill show through.
    private static let channelHeight: CGFloat = 3
    private static let channelGap: CGFloat = 3

    override func drawBar(inside rect: NSRect, flipped: Bool) {
        super.drawBar(inside: rect, flipped: flipped)
        guard let meter else { return }

        // Left channel on top, right below.
        let height = Self.channelHeight, gap = Self.channelGap
        let topY = flipped ? rect.midY - gap / 2 - height : rect.midY + gap / 2
        let bottomY = flipped ? rect.midY + gap / 2 : rect.midY - gap / 2 - height

        let clip = NSBezierPath()
        for (fraction, y) in [(meter.left, topY), (meter.right, bottomY)] where fraction > 0 {
            let bar = NSRect(x: rect.minX, y: y, width: max(rect.width * min(fraction, 1), height), height: height)
            clip.append(NSBezierPath(roundedRect: bar, xRadius: height / 2, yRadius: height / 2))
        }
        guard !clip.isEmpty else { return }

        NSGraphicsContext.saveGraphicsState()
        clip.addClip()
        Self.gradient.draw(in: rect.insetBy(dx: 0, dy: -Self.channelHeight * 2), angle: 0)
        NSGraphicsContext.restoreGraphicsState()
    }
}
