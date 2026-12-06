import Accelerate
import AVFoundation
import CoreAudio
import Foundation
import os

/// Runs a HAL IOProc on the Duet's input streams and accumulates per-channel peak values.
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
    }

    @Published fileprivate(set) var snapshot = Snapshot()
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

    let levels = MeterLevels()
    private var channels: [MeterReading] = []
    private var outputs: [GlueProtocol.StereoLevel] = []
    @Published private(set) var access: Access = .unknown
    @Published private(set) var failed = false
    @Published private(set) var source: Source = .none

    private let tap = InputPeakTap()
    private var timer: Timer?
    private var lastTick = Date()
    private var holdUntil: [Date] = []
    private var clipUntil: [Date] = []
    private var device: AudioObjectID?
    private var visible = false
    private var glueStatus: GlueClient.Status = .idle
    private var glueFrame = GlueProtocol.MeterFrame(inputs: [], outputs: [])

    init() {
        access = Self.currentAccess()
    }

    /// True only when the microphone fallback is needed and the user has not allowed it.
    var blockedByPermission: Bool { source == .tap && access == .denied }

    func update(device: AudioObjectID?, channelCount: Int, visible: Bool, glue: GlueClient.Status) {
        let changed = device != self.device || visible != self.visible || glue != glueStatus
        self.device = device
        self.visible = visible
        glueStatus = glue
        resize(to: channelCount)
        if changed { reconfigure() }
    }

    func ingestGlue(_ frame: GlueProtocol.MeterFrame) {
        glueFrame = frame
    }

    private func reconfigure() {
        stop()
        guard visible, let device else { return }
        switch glueStatus {
        case .ready:
            source = .glue
            failed = false
            startTimer()
        case .unavailable:
            source = .tap
            startTap(device)
        case .idle, .connecting:
            // Wait for Glue before touching the microphone, so the system mic indicator doesn't flash.
            source = .none
        }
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
                    if granted, self.source == .tap { self.reconfigure() }
                }
            }
        }
    }

    private func startTimer() {
        lastTick = Date()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        tap.stop()
        source = .none
        glueFrame = GlueProtocol.MeterFrame(inputs: [], outputs: [])
        channels = channels.map { _ in MeterReading() }
        outputs = []
        publish()
    }

    private func publish() {
        let next = MeterLevels.Snapshot(inputs: channels, outputs: outputs)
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
        if source == .glue { tickOutputs(dt: dt) }
        publish()
    }

    private func tickOutputs(dt: Float) {
        let floor = Self.floorDB
        let fall = Self.fallRateDBPerSecond * dt
        func smoothed(_ raw: Float, _ previous: Float) -> Float {
            let db = raw.isNaN ? floor : min(max(raw, floor), 0)
            return max(db, previous - fall)
        }
        outputs = glueFrame.outputs.enumerated().map { index, raw in
            let previous = index < outputs.count ? outputs[index] : GlueProtocol.StereoLevel(left: floor, right: floor)
            return GlueProtocol.StereoLevel(left: smoothed(raw.left, previous.left), right: smoothed(raw.right, previous.right))
        }
    }

    private static func currentAccess() -> Access {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .granted
        case .notDetermined: return .unknown
        default: return .denied
        }
    }
}
