import CoreAudio
import Foundation

/// IN 1's gain as Core Audio reports it.
struct InputGain: Equatable {
    var dB: Float
    var range: ClosedRange<Float>
    var canSet: Bool
}

/// Tracks the connected Apogee interface and exposes its standard Core Audio controls.
@MainActor
final class DeviceController: ObservableObject {
    @Published private(set) var deviceID: AudioObjectID?
    @Published private(set) var model: DeviceModel?
    @Published private(set) var deviceUID: String?
    /// The connected model, else the last one seen, so the icons keep matching the user's hardware while it is unplugged.
    @Published private(set) var displayModel: DeviceModel =
        UserDefaults.standard.string(forKey: "lastDeviceModel").flatMap(DeviceModel.init(rawValue:)) ?? .duet
    @Published private(set) var name = "Apogee"
    /// nil unless the model has a Core Audio input gain (see `DeviceModel.hasCoreAudioInputGain`).
    @Published private(set) var inputGain: InputGain?
    @Published private(set) var sampleRate: Double = 0
    @Published private(set) var inputChannels = 2
    @Published private(set) var volume: Float = 0
    @Published private(set) var volumeDB: Float = 0
    @Published private(set) var isMuted = false
    @Published private(set) var volumeRangeDB: ClosedRange<Float> = -64...0
    @Published private(set) var canSetVolume = false
    @Published private(set) var canMute = false

    /// The loudest SP level allowed. A louder reading, from whatever raised it, is pulled back to this value.
    var volumeLimitDB: Float? {
        didSet { if volumeLimitDB != oldValue { enforceLimit() } }
    }

    private typealias Registration = (AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)
    private var systemListener: Registration?
    private var deviceListeners: [Registration] = []

    private let outVolumeScalar = CA.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput)
    private let outVolumeDB = CA.address(kAudioDevicePropertyVolumeDecibels, kAudioObjectPropertyScopeOutput)
    private let outMute = CA.address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
    private let nominalRate = CA.address(kAudioDevicePropertyNominalSampleRate)
    private let streamConfigIn = CA.address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput)
    private let inGainScalar = CA.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeInput, 1)
    private let inGainDB = CA.address(kAudioDevicePropertyVolumeDecibels, kAudioObjectPropertyScopeInput, 1)
    private let inGainRange = CA.address(kAudioDevicePropertyVolumeRangeDecibels, kAudioObjectPropertyScopeInput, 1)

    init() {
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.locateDevice() }
        }
        var addr = CA.address(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        if AudioObjectAddPropertyListenerBlock(system, &addr, .main, block) == noErr {
            systemListener = (system, addr, block)
        }
        locateDevice()
    }

    var isConnected: Bool { deviceID != nil }

    /// SP is muted or turned all the way down.
    var isSilent: Bool { isMuted || volume <= 0 }

    func setVolumeDB(_ value: Float) {
        guard let id = deviceID, canSetVolume else { return }
        var clamped = min(max(value, volumeRangeDB.lowerBound), volumeRangeDB.upperBound)
        if let limit = volumeLimitDB { clamped = min(clamped, limit) }
        volumeDB = clamped
        CA.set(id, outVolumeDB, Float32(clamped))
        if isMuted, canMute { CA.set(id, outMute, UInt32(0)) }
        reloadValues()
    }

    /// Writes the limit back when the level is above it. The mute state is left as it is.
    private func enforceLimit() {
        guard let id = deviceID, canSetVolume, let limit = volumeLimitDB,
              OutputLimits.exceeds(Double(volumeDB), limit: Double(limit)) else { return }
        CA.set(id, outVolumeDB, Float32(limit))
        volume = CA.get(id, outVolumeScalar, initial: Float32(0)) ?? volume
        volumeDB = CA.get(id, outVolumeDB, initial: Float32(0)) ?? limit
    }

    func setInputGainDB(_ value: Float) {
        guard let id = deviceID, let gain = inputGain, gain.canSet else { return }
        let clamped = min(max(value, gain.range.lowerBound), gain.range.upperBound)
        inputGain?.dB = clamped
        CA.set(id, inGainDB, Float32(clamped))
        reloadValues()
    }

    /// Whether macOS currently sends system audio (and its volume keys) to the interface.
    var isDefaultOutput: Bool {
        guard let id = deviceID else { return false }
        let address = CA.address(kAudioHardwarePropertyDefaultOutputDevice)
        return CA.get(AudioObjectID(kAudioObjectSystemObject), address, initial: AudioObjectID(0)) == id
    }

    /// Moves the volume from the whole-dB value shown on the knob.
    func stepVolume(by deltaDB: Float) {
        setVolumeDB(volumeDB.rounded() + deltaDB)
    }

    func toggleMute() {
        guard let id = deviceID, canMute else { return }
        CA.set(id, outMute, UInt32(isMuted ? 0 : 1))
        reloadValues()
    }

    func reloadValues() {
        guard let id = deviceID else { return }
        volume = CA.get(id, outVolumeScalar, initial: Float32(0)) ?? 0
        volumeDB = CA.get(id, outVolumeDB, initial: Float32(0)) ?? 0
        isMuted = (CA.get(id, outMute, initial: UInt32(0)) ?? 0) != 0
        enforceLimit()
        sampleRate = CA.get(id, nominalRate, initial: Float64(0)) ?? 0
        inputChannels = max(CA.inputChannelCount(id), 0)
        if model?.hasCoreAudioInputGain == true, inputGain != nil {
            let dB = CA.get(id, inGainDB, initial: Float32(0)) ?? 0
            if inputGain?.dB != dB { inputGain?.dB = dB }
        }
    }

    private func locateDevice() {
        var found: (id: AudioObjectID, model: DeviceModel)?
        for id in CA.allDevices {
            let model = DeviceModel.match(
                manufacturer: CA.string(id, kAudioObjectPropertyManufacturer) ?? "",
                name: CA.string(id, kAudioObjectPropertyName) ?? "",
                modelUID: CA.string(id, kAudioDevicePropertyModelUID) ?? ""
            )
            if let model { found = (id, model); break }
        }
        guard found?.id != deviceID else { return }
        attach(to: found?.id, model: found?.model)
    }

    private func attach(to id: AudioObjectID?, model: DeviceModel?) {
        removeDeviceListeners()
        deviceID = id
        self.model = model
        deviceUID = id.flatMap { CA.string($0, kAudioDevicePropertyDeviceUID) }
        if let model {
            displayModel = model
            UserDefaults.standard.set(model.rawValue, forKey: "lastDeviceModel")
        }
        inputGain = nil
        guard let id, let model else {
            canSetVolume = false
            canMute = false
            return
        }
        name = CA.string(id, kAudioObjectPropertyName) ?? model.fallbackName
        if model.hasCoreAudioInputGain, CA.has(id, inGainDB) {
            var range: ClosedRange<Float> = -64...0
            if let r = CA.get(id, inGainRange, initial: AudioValueRange()), r.mMinimum < r.mMaximum {
                range = Float(r.mMinimum)...Float(r.mMaximum)
            }
            inputGain = InputGain(dB: 0, range: range, canSet: CA.isSettable(id, inGainDB))
        }
        canSetVolume = CA.isSettable(id, outVolumeDB)
        let rangeAddress = CA.address(kAudioDevicePropertyVolumeRangeDecibels, kAudioObjectPropertyScopeOutput)
        if let range = CA.get(id, rangeAddress, initial: AudioValueRange()), range.mMinimum < range.mMaximum {
            volumeRangeDB = Float(range.mMinimum)...Float(range.mMaximum)
        }
        canMute = CA.isSettable(id, outMute)
        for addr in [outVolumeScalar, outMute, nominalRate, streamConfigIn, inGainScalar] where CA.has(id, addr) {
            addDeviceListener(id, addr)
        }
        reloadValues()
    }

    private func addDeviceListener(_ id: AudioObjectID, _ address: AudioObjectPropertyAddress) {
        var addr = address
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.reloadValues() }
        }
        if AudioObjectAddPropertyListenerBlock(id, &addr, .main, block) == noErr {
            deviceListeners.append((id, addr, block))
        }
    }

    private func removeDeviceListeners() {
        for (id, address, block) in deviceListeners {
            var addr = address
            AudioObjectRemovePropertyListenerBlock(id, &addr, .main, block)
        }
        deviceListeners.removeAll()
    }
}
