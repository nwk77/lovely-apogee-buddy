import Accelerate
import AVFoundation
import CoreAudio
import Foundation
import os

/// Runs a HAL IOProc on the interface's input streams and accumulates per-channel peak values.
/// The realtime callback never blocks: it only try-locks and skips a cycle if the UI is reading.
final class InputPeakTap {
    static let maxChannels = 8

    private let peaks = UnsafeMutablePointer<Float>.allocate(capacity: InputPeakTap.maxChannels)
    private let channelCount = UnsafeMutablePointer<Int>.allocate(capacity: 1)
    private let lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
    private var procID: AudioDeviceIOProcID?
    private var device: AudioObjectID = 0

    init() {
        peaks.initialize(repeating: 0, count: Self.maxChannels)
        channelCount.initialize(to: 0)
        lock.initialize(to: os_unfair_lock())
    }

    deinit {
        stop()
        peaks.deallocate()
        channelCount.deallocate()
        lock.deallocate()
    }

    var isRunning: Bool { procID != nil }

    @discardableResult
    func start(device: AudioObjectID) -> Bool {
        stop()
        let peaks = self.peaks, channelCount = self.channelCount, lock = self.lock
        let block: AudioDeviceIOBlock = { _, input, _, _, _ in
            guard os_unfair_lock_trylock(lock) else { return }
            defer { os_unfair_lock_unlock(lock) }
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            var channel = 0
            for buffer in buffers {
                let stride = Int(buffer.mNumberChannels)
                defer { channel += stride }
                guard stride > 0, let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let frames = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / stride
                for c in 0..<stride where channel + c < InputPeakTap.maxChannels {
                    var peak: Float = 0
                    vDSP_maxmgv(data + c, vDSP_Stride(stride), &peak, vDSP_Length(frames))
                    peaks[channel + c] = max(peaks[channel + c], peak)
                }
            }
            channelCount.pointee = min(channel, InputPeakTap.maxChannels)
        }
        var newProc: AudioDeviceIOProcID?
        guard AudioDeviceCreateIOProcIDWithBlock(&newProc, device, nil, block) == noErr, let newProc else {
            return false
        }
        guard AudioDeviceStart(device, newProc) == noErr else {
            AudioDeviceDestroyIOProcID(device, newProc)
            return false
        }
        self.device = device
        procID = newProc
        return true
    }

    func stop() {
        guard let procID else { return }
        AudioDeviceStop(device, procID)
        AudioDeviceDestroyIOProcID(device, procID)
        self.procID = nil
        os_unfair_lock_lock(lock)
        peaks.update(repeating: 0, count: Self.maxChannels)
        channelCount.pointee = 0
        os_unfair_lock_unlock(lock)
    }

    /// Returns the peak of each channel since the previous call, then resets the accumulators.
    func drain() -> [Float] {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        let result = Array(UnsafeBufferPointer(start: peaks, count: channelCount.pointee))
        peaks.update(repeating: 0, count: Self.maxChannels)
        return result
    }
}

struct MeterReading: Equatable {
    var level: Float = MeterModel.floorDB
    var hold: Float = MeterModel.floorDB
    var clipped = false
}

/// High-frequency meter values, kept separate from `MeterModel` so only the meter views
/// re-render on each tick instead of the whole panel.
@MainActor
final class MeterLevels: ObservableObject {
    struct Snapshot: Equatable {
        var inputs: [MeterReading] = []
        /// Main, HP left/right levels in dBFS with meter ballistics, pre-fader; empty when unavailable (Glue only).
        var outputs: [GlueProtocol.StereoLevel] = []
        /// Per output: a channel hit full scale within the last couple of seconds.
        var outputClips: [Bool] = []
    }

    @Published fileprivate(set) var snapshot = Snapshot()
}

/// Which LEDs of the menu bar icon's level meter are lit. Published only when the quantised state changes,
/// so the icon is redrawn a few times a second at most.
struct IconLEDs: Hashable {
    static let levelCount = 2
    /// Lit level LEDs per channel, counted from the bottom (0...levelCount).
    var left = 0
    var right = 0
    var leftOver = false
    var rightOver = false
}

@MainActor
final class IconMeterState: ObservableObject {
    /// SP and HP levels; the icon shows one of them depending on which outputs are muted.
    @Published fileprivate(set) var sp = IconLEDs()
    @Published fileprivate(set) var hp = IconLEDs()
}

@MainActor
final class MeterModel: ObservableObject {
    enum Access { case unknown, granted, denied }
    /// Where levels come from: Apogee's service (no microphone use) or, as a fallback, the audio input stream.
    enum Source { case none, glue, tap }

    nonisolated static let floorDB: Float = -60
    private static let fallRateDBPerSecond: Float = 24
    private static let holdSeconds: TimeInterval = 1.5
    private static let clipSeconds: TimeInterval = 2
    private static let clipDB: Float = -0.1
    /// Level (dBFS) at which each level LED of the icon meter lights.
    private static let ledThresholds: [Float] = [-30, -12]
    private static let iconOverSeconds: TimeInterval = 1.5
    /// Tick rates: full rate while the panel is open, a light one while only the icon shows levels.
    private static let panelInterval: TimeInterval = 1.0 / 30
    private static let iconInterval: TimeInterval = 1.0 / 12

    let levels = MeterLevels()
    let icon = IconMeterState()
    private var channels: [MeterReading] = []
    private var outputs: [GlueProtocol.StereoLevel] = []
    @Published private(set) var access: Access = .unknown
    @Published private(set) var failed = false
    @Published private(set) var source: Source = .none

    private let tap = InputPeakTap()
    /// Output levels for interfaces without Glue.
    private let outputTap = OutputPeakTap()
    private var outputDeviceUID: String?
    private var timer: Timer?
    private var lastTick = Date()
    private var holdUntil: [Date] = []
    private var clipUntil: [Date] = []
    private var device: AudioObjectID?
    private var visible = false
    private var glueStatus: GlueClient.Status = .idle
    private var glueFrame = GlueProtocol.MeterFrame(inputs: [], outputs: [])
    /// Highest output level received since the last tick, so short peaks aren't lost at the slower icon rate.
    private var pendingOutputPeaks: [GlueProtocol.StereoLevel] = []
    /// Over-LED hold per output (SP, HP) and channel (left, right).
    private var iconOverUntil = Array(repeating: [Date.distantPast, Date.distantPast], count: 2)
    /// When each output's clip indication (the knob turning red) ends.
    private var outputClipUntil = Array(repeating: Date.distantPast, count: 2)

    init() {
        access = Self.currentAccess()
    }

    /// True only when the microphone fallback is needed and the user has not allowed it.
    var blockedByPermission: Bool { source == .tap && access == .denied }

    /// Levels are metered whenever the interface is connected (the menu bar icon shows SP or HP);
    /// the microphone fallback and the full tick rate are only used while the panel is open.
    /// `outputTapUID` is set for interfaces whose output levels can't come from Glue: the output is then metered by
    /// tapping what apps play to that device, for as long as the device is connected (the menu bar icon shows it).
    func update(device: AudioObjectID?, channelCount: Int, glue: GlueClient.Status, outputTapUID: String? = nil) {
        let changed = device != self.device || glue != glueStatus || outputTapUID != outputDeviceUID
        self.device = device
        glueStatus = glue
        outputDeviceUID = outputTapUID
        resize(to: channelCount)
        if changed { reconfigure() }
    }

    func setPanelVisible(_ visible: Bool) {
        guard visible != self.visible else { return }
        self.visible = visible
        if source == .glue, timer != nil {
            // Same source: only the tick rate changes, so the levels don't reset.
            timer?.invalidate()
            startTimer()
        } else {
            // The output tap keeps running; only the microphone fallback follows the panel.
            reconfigure(keepOutputTap: true)
        }
    }

    func ingestGlue(_ frame: GlueProtocol.MeterFrame) {
        glueFrame = frame
        if pendingOutputPeaks.count != frame.outputs.count { pendingOutputPeaks = frame.outputs }
        for (i, level) in frame.outputs.enumerated() {
            pendingOutputPeaks[i] = GlueProtocol.StereoLevel(
                left: max(pendingOutputPeaks[i].left, level.left),
                right: max(pendingOutputPeaks[i].right, level.right))
        }
    }

    private func reconfigure(keepOutputTap: Bool = false) {
        stop(keepOutputTap: keepOutputTap)
        guard let device else { return }
        switch glueStatus {
        case .ready:
            source = .glue
            failed = false
            startTimer()
        case .unavailable:
            startOutputTap()
            guard visible else { return }
            source = .tap
            startTap(device)
        case .idle, .connecting:
            // Wait for Glue before touching the microphone, so the system mic indicator doesn't flash.
            source = .none
        }
    }

    private func startOutputTap() {
        guard let uid = outputDeviceUID, outputTap.isRunning || outputTap.start(deviceUID: uid) else { return }
        startTimer()
    }

    private func startTap(_ device: AudioObjectID) {
        switch Self.currentAccess() {
        case .granted:
            access = .granted
            failed = !tap.start(device: device)
            if !failed { startTimer() }
        case .denied:
            access = .denied
        case .unknown:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.access = granted ? .granted : .denied
                    if granted, self.source == .tap { self.reconfigure(keepOutputTap: true) }
                }
            }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        lastTick = Date()
        let timer = Timer(timeInterval: visible ? Self.panelInterval : Self.iconInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stop(keepOutputTap: Bool = false) {
        timer?.invalidate()
        timer = nil
        tap.stop()
        if !keepOutputTap { outputTap.stop() }
        source = .none
        glueFrame = GlueProtocol.MeterFrame(inputs: [], outputs: [])
        channels = channels.map { _ in MeterReading() }
        if !keepOutputTap {
            outputs = []
            outputClipUntil = outputClipUntil.map { _ in .distantPast }
        }
        pendingOutputPeaks = []
        publish()
    }

    private func publish() {
        let sp = iconLEDs(output: 0), hp = iconLEDs(output: 1)
        if sp != icon.sp { icon.sp = sp }
        if hp != icon.hp { icon.hp = hp }
        let now = Date()
        let next = MeterLevels.Snapshot(
            inputs: channels, outputs: outputs,
            outputClips: outputs.indices.map { $0 < outputClipUntil.count && now < outputClipUntil[$0] })
        if next != levels.snapshot { levels.snapshot = next }
    }

    private func resize(to count: Int) {
        guard count != channels.count else { return }
        channels = Array(repeating: MeterReading(), count: count)
        holdUntil = Array(repeating: .distantPast, count: count)
        clipUntil = Array(repeating: .distantPast, count: count)
        publish()
    }

    private func tick() {
        let now = Date()
        let dt = Float(now.timeIntervalSince(lastTick))
        lastTick = now
        let tapPeaks = source == .tap ? tap.drain() : []
        var next = channels
        for i in next.indices {
            let db: Float
            let clipping: Bool
            if source == .glue {
                let raw = i < glueFrame.inputs.count ? glueFrame.inputs[i] : -.infinity
                db = raw.isNaN ? Self.floorDB : min(max(raw, Self.floorDB), 0)
                clipping = raw >= Self.clipDB
            } else {
                let linear = i < tapPeaks.count ? tapPeaks[i] : 0
                db = linear > 0 ? max(20 * log10(linear), Self.floorDB) : Self.floorDB
                clipping = linear >= 0.999
            }
            var reading = next[i]
            reading.level = max(db, reading.level - Self.fallRateDBPerSecond * dt)
            if db >= reading.hold || now > holdUntil[i] {
                reading.hold = db >= reading.hold ? db : reading.level
                holdUntil[i] = now.addingTimeInterval(Self.holdSeconds)
            }
            if clipping { clipUntil[i] = now.addingTimeInterval(Self.clipSeconds) }
            reading.clipped = now < clipUntil[i]
            next[i] = reading
        }
        channels = next
        if source == .glue { tickOutputs(dt: dt, now: now) }
        if outputTap.isRunning { tickTappedOutput(dt: dt, now: now) }
        publish()
    }

    /// The tapped output as a single stereo level (index 0), with the same ballistics as the Glue outputs.
    private func tickTappedOutput(dt: Float, now: Date) {
        let floor = Self.floorDB
        let peaks = outputTap.drain()
        for (channel, peak) in peaks.prefix(2).enumerated() where peak >= 0.999 {
            iconOverUntil[0][channel] = now.addingTimeInterval(Self.iconOverSeconds)
            outputClipUntil[0] = now.addingTimeInterval(Self.clipSeconds)
        }
        func db(_ linear: Float) -> Float { linear > 0 ? max(20 * log10(linear), floor) : floor }
        let left = peaks.first.map(db) ?? floor
        let right = peaks.count > 1 ? db(peaks[1]) : left
        let previous = outputs.first ?? GlueProtocol.StereoLevel(left: floor, right: floor)
        let fall = Self.fallRateDBPerSecond * dt
        outputs = [GlueProtocol.StereoLevel(left: max(left, previous.left - fall), right: max(right, previous.right - fall))]
    }

    private func tickOutputs(dt: Float, now: Date) {
        let floor = Self.floorDB
        let fall = Self.fallRateDBPerSecond * dt
        func smoothed(_ raw: Float, _ previous: Float) -> Float {
            let db = raw.isNaN ? floor : min(max(raw, floor), 0)
            return max(db, previous - fall)
        }
        for (output, peak) in pendingOutputPeaks.prefix(iconOverUntil.count).enumerated() {
            for (channel, raw) in [peak.left, peak.right].enumerated() where raw >= Self.clipDB {
                iconOverUntil[output][channel] = now.addingTimeInterval(Self.iconOverSeconds)
                outputClipUntil[output] = now.addingTimeInterval(Self.clipSeconds)
            }
        }
        let peaks = pendingOutputPeaks.isEmpty ? glueFrame.outputs : pendingOutputPeaks
        pendingOutputPeaks = []
        outputs = peaks.enumerated().map { index, raw in
            let previous = index < outputs.count ? outputs[index] : GlueProtocol.StereoLevel(left: floor, right: floor)
            return GlueProtocol.StereoLevel(left: smoothed(raw.left, previous.left), right: smoothed(raw.right, previous.right))
        }
    }

    private func iconLEDs(output: Int) -> IconLEDs {
        guard source == .glue || outputTap.isRunning, output < outputs.count else { return IconLEDs() }
        let level = outputs[output]
        func lit(_ db: Float) -> Int { Self.ledThresholds.filter { db >= $0 }.count }
        let now = Date()
        return IconLEDs(left: lit(level.left), right: lit(level.right),
                        leftOver: now < iconOverUntil[output][0], rightOver: now < iconOverUntil[output][1])
    }

    private static func currentAccess() -> Access {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .notDetermined: return .unknown
        default: return .denied
        }
    }
}
