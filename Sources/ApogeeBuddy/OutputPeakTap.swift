import CoreAudio
import Foundation

/// Meters what apps play to an output device by tapping it with a Core Audio process tap (macOS 14.2+).
/// For interfaces that ApogeeGlue doesn't know, this is the only level source for the output.
///
/// The tap is exposed through a private aggregate device whose input streams carry the tapped audio, so the
/// peak accumulation is the same as for a real input device. Nothing is recorded, and the tapped apps keep playing
/// as usual (`muteBehavior = .unmuted`). The first use makes macOS ask for system audio recording access.
final class OutputPeakTap {
    private let meter = InputPeakTap()
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)

    static var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    var isRunning: Bool { meter.isRunning }

    @discardableResult
    func start(deviceUID: String) -> Bool {
        stop()
        guard #available(macOS 14.2, *) else { return false }
        let description = CATapDescription(__excludingProcesses: [], andDeviceUID: deviceUID, withStream: 0)
        description.name = "Apogee Buddy output meter"
        description.muteBehavior = .unmuted
        description.isPrivate = true
        guard AudioHardwareCreateProcessTap(description, &tapID) == noErr else {
            tapID = AudioObjectID(kAudioObjectUnknown)
            return false
        }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Apogee Buddy output meter",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID) == noErr,
              meter.start(device: aggregateID) else {
            stop()
            return false
        }
        return true
    }

    func stop() {
        meter.stop()
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown, #available(macOS 14.2, *) {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    /// Linear peak of each tapped channel since the previous call.
    func drain() -> [Float] { meter.drain() }

    deinit { stop() }
}
