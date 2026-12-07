import CoreAudio
import Foundation

/// A short-lived dB readout for the menu bar icon: whenever the SP or HP level changes while the panel is
/// closed (volume keys, the hardware knob, another app), the icon's circle briefly shows the new value.
@MainActor
final class VolumeReadout: ObservableObject {
    @Published private(set) var text: String?
    /// While the panel is open it shows the levels itself.
    var panelVisible = false {
        didSet { if panelVisible { hide() } }
    }

    private static let duration: TimeInterval = 1.2
    /// Values read while a device is still being set up aren't user changes.
    private static let settleTime: TimeInterval = 1

    private var device: AudioObjectID?
    private var deviceSince = Date.distantPast
    private var lastSP: Int?
    private var lastHP: Int?
    private var hideWork: DispatchWorkItem?

    func observe(device: AudioObjectID?, spDB: Float, hpDB: Double?) {
        let sp = Int(spDB.rounded())
        let hp = hpDB.map { Int($0.rounded()) }
        defer {
            lastSP = sp
            lastHP = hp
        }
        guard device == self.device else {
            self.device = device
            deviceSince = Date()
            lastSP = nil
            lastHP = nil
            hide()
            return
        }
        guard device != nil, Date().timeIntervalSince(deviceSince) > Self.settleTime else { return }
        if let hp, let lastHP, hp != lastHP {
            show(hp)
        } else if let lastSP, sp != lastSP {
            show(sp)
        }
    }

    private func show(_ db: Int) {
        guard !panelVisible else { return }
        text = "\(db)"
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration, execute: work)
    }

    private func hide() {
        hideWork?.cancel()
        hideWork = nil
        if text != nil { text = nil }
    }
}
