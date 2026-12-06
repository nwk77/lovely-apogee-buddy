import AppKit
import SwiftUI

/// A native small NSSlider whose track also shows a live level, drawn between the system track and the knob.
struct MeterSlider: NSViewRepresentable {
    var value: Double
    var range: ClosedRange<Double>
    var isEnabled: Bool
    /// Level to show inside the track, in the same units as `value` (dB); nil hides it.
    var meter: Double?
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
        let span = range.upperBound - range.lowerBound
        let fraction = meter.flatMap { level -> CGFloat? in
            guard span > 0, isEnabled else { return nil }
            let f = CGFloat((level - range.lowerBound) / span)
            return f > 0.002 ? min(f, 1) : nil
        }
        // Skip sub-pixel changes so an idle signal doesn't trigger redraws.
        let changed: Bool
        switch (cell.meterFraction, fraction) {
        case (nil, nil): changed = false
        case let (old?, new?): changed = abs(old - new) > 0.002
        default: changed = true
        }
        if changed {
            cell.meterFraction = fraction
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
    /// 0…1 position of the level along the knob's travel; nil hides it.
    var meterFraction: CGFloat?

    /// dB positions of the colour changes on a -64…0 dB track.
    private static let gradient = NSGradient(
        colorsAndLocations:
            (NSColor.systemGreen, 0),
            (NSColor.systemGreen, (64 - 18) / 64),
            (NSColor.systemYellow, (64 - 6) / 64),
            (NSColor.systemRed, 1)
    )!

    override func drawBar(inside rect: NSRect, flipped: Bool) {
        super.drawBar(inside: rect, flipped: flipped)
        guard let fraction = meterFraction, let controlView else { return }

        // The knob centre travels between these points; the level uses the same scale so it lines up with the value.
        let bounds = controlView.bounds
        let travelStart = bounds.minX + knobThickness / 2
        let travelEnd = bounds.maxX - knobThickness / 2
        let levelX = travelStart + fraction * (travelEnd - travelStart)
        let full = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
        let level = NSRect(x: rect.minX, y: rect.minY, width: max(levelX - rect.minX, 0), height: rect.height)
        guard level.width > 0 else { return }

        NSGraphicsContext.saveGraphicsState()
        let radius = rect.height / 2
        NSBezierPath(roundedRect: level, xRadius: radius, yRadius: radius).addClip()
        Self.gradient.draw(in: full, angle: 0)
        NSGraphicsContext.restoreGraphicsState()
    }
}
