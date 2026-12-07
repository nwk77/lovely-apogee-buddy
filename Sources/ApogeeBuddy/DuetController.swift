import CoreAudio
import Foundation

/// Tracks the connected Apogee Duet and exposes its standard Core Audio output controls.
@MainActor
final class DuetController: ObservableObject {
    @Published private(set) var deviceID: AudioObjectID?
    @Published private(set) var name = "Duet"
    @Published private(set) var sampleRate: Double = 0
    @Published private(set) var inputChannels = 2
    @Published private(set) var volume: Float = 0
    @Published private(set) var volumeDB: Float = 0
    @Published private(set) var isMuted = false
    @Published private(set) var volumeRangeDB: ClosedRange<Float> = -64...0
    @Published private(set) var canSetVolume = false
    @Published private(set) var canMute = false

    private typealias Registration = (AudioObjectID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)
    private var systemListener: Registration?
    private var deviceListeners: [Registration] = []

    private let outVolumeScalar = CA.address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput)
    private let outVolumeDB = CA.address(kAudioDevicePropertyVolumeDecibels, kAudioObjectPropertyScopeOutput)
    private let outMute = CA.address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)
    private let nominalRate = CA.address(kAudioDevicePropertyNominalSampleRate)
    private let streamConfigIn = CA.address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput)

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
        let clamped = min(max(value, volumeRangeDB.lowerBound), volumeRangeDB.upperBound)
        volumeDB = clamped
        CA.set(id, outVolumeDB, Float32(clamped))
        if isMuted, canMute { CA.set(id, outMute, UInt32(0)) }
        reloadValues()
    }

    /// Whether macOS currently sends system audio (and its volume keys) to the Duet.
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
        sampleRate = CA.get(id, nominalRate, initial: Float64(0)) ?? 0
        inputChannels = max(CA.inputChannelCount(id), 0)
    }

    private func locateDevice() {
        let found = CA.allDevices.first { id in
            let manufacturer = CA.string(id, kAudioObjectPropertyManufacturer) ?? ""
            let deviceName = CA.string(id, kAudioObjectPropertyName) ?? ""
            return manufacturer.localizedCaseInsensitiveContains("Apogee")
                && deviceName.localizedCaseInsensitiveContains("Duet")
        }
        guard found != deviceID else { return }
        attach(to: found)
    }

    private func attach(to id: AudioObjectID?) {
        removeDeviceListeners()
        deviceID = id
        guard let id else {
            canSetVolume = false
            canMute = false
            return
        }
        name = CA.string(id, kAudioObjectPropertyName) ?? "Duet"
        canSetVolume = CA.isSettable(id, outVolumeDB)
        let rangeAddress = CA.address(kAudioDevicePropertyVolumeRangeDecibels, kAudioObjectPropertyScopeOutput)
        if let range = CA.get(id, rangeAddress, initial: AudioValueRange()), range.mMinimum < range.mMaximum {
            volumeRangeDB = Float(range.mMinimum)...Float(range.mMaximum)
        }
        canMute = CA.isSettable(id, outMute)
        for addr in [outVolumeScalar, outMute, nominalRate, streamConfigIn] where CA.has(id, addr) {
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
