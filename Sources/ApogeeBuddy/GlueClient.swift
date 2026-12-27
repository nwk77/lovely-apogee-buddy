import Foundation
import Network

/// Controls the Duet's headphone output through Apogee's local ApogeeGlue service,
/// which owns the device's private control channel. Connected only while `isActive`
/// because Glue streams meter data to every connected client.
@MainActor
final class GlueClient: ObservableObject {
    enum Status: Equatable { case idle, connecting, ready, unavailable }

    struct OutputState: Equatable {
        var gainDB: Double
        var muted: Bool
    }

    static let gainRange: ClosedRange<Double> = -64...0

    @Published private(set) var status: Status = .idle
    @Published private(set) var headphone: OutputState?
    /// IN 1, IN 2 analog level setting (mic / instrument / line); empty until known.
    @Published private(set) var inputKinds: [GlueProtocol.InputKind] = []

    /// Preamp gain of an analog input in its current mode.
    struct InputGainState: Equatable {
        var gainDB: Double
        var range: ClosedRange<Double>
    }

    /// Per analog input: the gain of the active mode; nil for line level (no preamp gain) or while unknown.
    @Published private(set) var inputGains: [InputGainState?] = []
    static let micGainRange: ClosedRange<Double> = 0...65
    static let instrumentGainRange: ClosedRange<Double> = 0...45

    /// The channel the hardware knob is assumed to be controlling.
    enum KnobTarget: Hashable { case main, headphone, input(Int) }

    /// Inferred, not read: Duet 3 doesn't report which channel the knob has selected, but turning it pushes
    /// that channel's gain. nil until the knob is turned while connected, and reset when the connection closes
    /// (the selection could change while we aren't listening).
    @Published private(set) var knobTarget: KnobTarget?

    /// The loudest HP level allowed. A louder level, from whatever raised it, is pulled back to this value.
    var headphoneLimitDB: Double? {
        didSet { if headphoneLimitDB != oldValue { enforceHeadphoneLimit() } }
    }

    /// Called on the main actor with input and output peak levels (dBFS) as Glue streams them.
    var onMeterLevels: ((GlueProtocol.MeterFrame) -> Void)?

    private var connection: NWConnection?
    private var reader = GlueProtocol.FrameReader()
    private var portIndex = 0
    private var isActive = false
    private var retryWork: DispatchWorkItem?
    private var deviceUID: String?
    private var gainIndex: UInt32 = 0
    private var muteIndex: UInt32 = 0
    private var inputKindChannels: [UInt32: Int] = [:]
    private var knobIndices: [UInt32: KnobTarget] = [:]

    /// The two preamp gains of an input; which one applies depends on its analog level setting.
    private enum GainSlot: Hashable { case mic(Int), instrument(Int) }
    private var gainSlotByIndex: [UInt32: GainSlot] = [:]
    private var gainPathBySlot: [GainSlot: String] = [:]
    private var gainBySlot: [GainSlot: Double] = [:]
    private var meterSeen = false
    private var wakeAttempted = false
    /// While a planned ApogeeGlue restart is under way, losing the connection is expected: the status stays
    /// `.connecting` (so meters don't fall back to the microphone) until Glue is back.
    private var restartExpectedUntil = Date.distantPast
    private static let restartGrace: TimeInterval = 30
    private var meterCheckWork: DispatchWorkItem?
    /// How long a ready connection may stay without meter data before we wake the stream up.
    private static let meterCheckDelay: TimeInterval = 1.5
    /// Time to let Glue process the registration before reconnecting (which removes the registration).
    private static let wakeSettleDelay: TimeInterval = 1.0
    private var localChangeUntil: [KnobTarget: Date] = [:]
    private static let localChangeQuietPeriod: TimeInterval = 1
    private static let analogInputCount = 2

    private var gainPath: String? { deviceUID.map { "/dev/\($0)/hwout/hwout1/gain" } }
    private var mutePath: String? { deviceUID.map { "/dev/\($0)/hwout/hwout1/mute" } }

    /// Call right before ApogeeGlue is restarted on purpose. A freshly started Glue streams no meters until
    /// Control 2 has registered, so the wake-up registration is allowed to run again.
    func expectRestart() {
        restartExpectedUntil = Date().addingTimeInterval(Self.restartGrace)
        wakeAttempted = false
    }

    func cancelExpectedRestart() {
        restartExpectedUntil = .distantPast
    }

    private func markUnavailable() {
        status = Date() < restartExpectedUntil ? .connecting : .unavailable
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        if active {
            portIndex = 0
            meterSeen = false
            wakeAttempted = false
            connect()
        } else {
            disconnect()
            status = .idle
        }
    }

    func setHeadphoneGain(_ db: Double) {
        guard let path = gainPath, var state = headphone, status == .ready else { return }
        let clamped = OutputLimits.clamp(min(max(db, Self.gainRange.lowerBound), Self.gainRange.upperBound), limit: headphoneLimitDB)
        guard clamped.isFinite else { return }
        state.gainDB = clamped
        headphone = state
        noteLocalChange(.headphone)
        send(GlueProtocol.setPropertyFrame(path: path, double: clamped))
        if state.muted, let mutePath {
            headphone?.muted = false
            send(GlueProtocol.setPropertyFrame(path: mutePath, bool: false))
        }
    }

    private func enforceHeadphoneLimit() {
        guard status == .ready, let path = gainPath, var state = headphone, let limit = headphoneLimitDB,
              OutputLimits.exceeds(state.gainDB, limit: limit) else { return }
        state.gainDB = limit
        headphone = state
        send(GlueProtocol.setPropertyFrame(path: path, double: limit))
    }

    /// Call when this app changes a channel's gain, so the echo isn't mistaken for the hardware knob.
    func noteLocalChange(_ target: KnobTarget) {
        localChangeUntil[target] = Date().addingTimeInterval(Self.localChangeQuietPeriod)
    }

    private func registerKnobActivity(_ target: KnobTarget) {
        if let until = localChangeUntil[target], Date() < until { return }
        if knobTarget != target { knobTarget = target }
    }

    func setInputGain(channel: Int, _ db: Double) {
        guard status == .ready, channel < inputGains.count, let state = inputGains[channel], db.isFinite,
              let slot = gainSlot(channel: channel), let path = gainPathBySlot[slot] else { return }
        let clamped = min(max(db, state.range.lowerBound), state.range.upperBound)
        gainBySlot[slot] = clamped
        publishInputGains()
        noteLocalChange(.input(channel))
        send(GlueProtocol.setPropertyFrame(path: path, double: clamped))
    }

    private func gainSlot(channel: Int) -> GainSlot? {
        guard channel < inputKinds.count else { return nil }
        switch inputKinds[channel] {
        case .mic: return .mic(channel)
        case .instrument: return .instrument(channel)
        case .line, .unknown: return nil
        }
    }

    private func publishInputGains() {
        let gains: [InputGainState?] = (0..<Self.analogInputCount).map { channel in
            guard let slot = gainSlot(channel: channel), let db = gainBySlot[slot] else { return nil }
            let range: ClosedRange<Double>
            if case .mic = slot { range = Self.micGainRange } else { range = Self.instrumentGainRange }
            return InputGainState(gainDB: db, range: range)
        }
        if gains != inputGains { inputGains = gains }
    }

    func toggleHeadphoneMute() {
        guard let path = mutePath, var state = headphone, status == .ready else { return }
        state.muted.toggle()
        headphone = state
        send(GlueProtocol.setPropertyFrame(path: path, bool: state.muted))
    }

    // MARK: Connection

    private func connect() {
        disconnect()
        // Whether meters flow is a property of this connection: the old Glue may keep streaming until it is
        // restarted, and those frames must not count for the new one.
        meterSeen = false
        guard isActive else { return }
        guard portIndex < GlueProtocol.ports.count else {
            markUnavailable()
            scheduleRetry()
            return
        }
        status = .connecting
        let port = NWEndpoint.Port(rawValue: GlueProtocol.ports[portIndex])!
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        let connection = NWConnection(host: "127.0.0.1", port: port, using: parameters)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            MainActor.assumeIsolated {
                guard let self, let connection, connection === self.connection else { return }
                self.handle(state)
            }
        }
        connection.start(queue: .main)
    }

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .ready:
            reader = GlueProtocol.FrameReader()
            send(GlueProtocol.helloFrame)
            receive()
        case .waiting, .failed:
            portIndex += 1
            connect()
        case .cancelled, .setup, .preparing:
            break
        @unknown default:
            break
        }
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self, weak connection] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, let connection, connection === self.connection else { return }
                if let data, !data.isEmpty {
                    guard let messages = self.reader.append(data) else {
                        self.dropConnection()
                        return
                    }
                    messages.forEach(self.handle)
                }
                if isComplete || error != nil {
                    self.dropConnection()
                } else {
                    self.receive()
                }
            }
        }
    }

    private func send(_ frame: Data) {
        connection?.send(content: frame, completion: .contentProcessed { _ in })
    }

    private func dropConnection() {
        disconnect()
        guard isActive else { return }
        // Glue went away (restart, crash, sleep): whatever it comes back as may need waking again.
        wakeAttempted = false
        markUnavailable()
        scheduleRetry()
    }

    private func disconnect() {
        retryWork?.cancel()
        retryWork = nil
        meterCheckWork?.cancel()
        meterCheckWork = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        headphone = nil
        knobTarget = nil
        knobIndices = [:]
        // inputKinds is kept on purpose: it is the last known setting, shown immediately when the panel
        // reopens until fresh values arrive, so the icons don't flicker through a placeholder.
        deviceUID = nil
    }

    private func scheduleRetry() {
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isActive else { return }
                self.portIndex = 0
                self.connect()
            }
        }
        retryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    // MARK: Messages

    private func handle(_ message: GlueProtocol.Message) {
        switch GlueProtocol.MessageType(rawValue: message.type) {
        case .setEntireTree:
            if let root = GlueProtocol.tree(fromZlib: message.body) { load(root) }
        case .setProperty:
            guard deviceUID != nil, let update = GlueProtocol.propertyUpdate(message.body) else { return }
            if let target = knobIndices[update.index] { registerKnobActivity(target) }
            if let channel = inputKindChannels[update.index], channel < inputKinds.count, let raw = update.value.double {
                inputKinds[channel] = GlueProtocol.InputKind(analogRefLevel: Int(raw))
                publishInputGains()
                return
            }
            if let slot = gainSlotByIndex[update.index], let db = update.value.double {
                gainBySlot[slot] = db
                publishInputGains()
                return
            }
            guard var state = headphone else { return }
            if update.index == gainIndex, let db = update.value.double {
                state.gainDB = db
            } else if update.index == muteIndex, let muted = update.value.bool {
                state.muted = muted
            } else {
                return
            }
            headphone = state
            enforceHeadphoneLimit()
        case .meters:
            if let uid = deviceUID, let levels = GlueProtocol.meterLevels(message.body, deviceUID: uid) {
                meterSeen = true
                onMeterLevels?(levels)
            }
        case .setTree:
            // A subtree was replaced; refresh if it may belong to our device.
            if let uid = deviceUID, let path = String(data: message.body.prefix { $0 != 0 }, encoding: .utf8),
               path.hasPrefix("/dev/\(uid)") || path == "/dev" {
                send(GlueProtocol.helloFrame)
            }
        default:
            break
        }
    }

    private func load(_ root: GlueProtocol.Node) {
        let duet = root.child("dev")?.children.first { device in
            let name = device.properties["name"]?.string ?? ""
            let outputs = device.child("hwout")
            return name.localizedCaseInsensitiveContains("Duet")
                && outputs?.child("hwout1")?.properties["name"]?.string == "HP"
        }
        guard let duet, let hp = duet.child("hwout")?.child("hwout1"),
              let gain = hp.properties["gain"]?.double, let muted = hp.properties["mute"]?.bool
        else {
            deviceUID = nil
            headphone = nil
            inputKinds = []
            inputGains = []
            if Date() < restartExpectedUntil {
                // A restarted Glue publishes its tree before it has found the device again.
                status = .connecting
                scheduleRetry()
            } else {
                status = .unavailable
            }
            return
        }
        deviceUID = duet.type
        knobTarget = nil
        gainIndex = GlueProtocol.propertyIndex("/dev/\(duet.type)/hwout/hwout1/gain")
        muteIndex = GlueProtocol.propertyIndex("/dev/\(duet.type)/hwout/hwout1/mute")
        headphone = OutputState(gainDB: gain, muted: muted)

        let inputs = duet.child("hwin")
        inputKindChannels = [:]
        inputKinds = (0..<Self.analogInputCount).map { channel in
            inputKindChannels[GlueProtocol.propertyIndex("/dev/\(duet.type)/hwin/hwin\(channel)/analogRefLevel")] = channel
            guard let raw = inputs?.child("hwin\(channel)")?.properties["analogRefLevel"]?.double else { return .unknown }
            return GlueProtocol.InputKind(analogRefLevel: Int(raw))
        }

        // Gain properties the knob can change: Main, HP, and each input's mic/instrument preamp gain.
        knobIndices = [
            GlueProtocol.propertyIndex("/dev/\(duet.type)/hwout/hwout0/gain"): .main,
            gainIndex: .headphone,
        ]
        gainSlotByIndex = [:]
        gainPathBySlot = [:]
        gainBySlot = [:]
        for channel in 0..<Self.analogInputCount {
            for settings in ["micSettings", "instSettings"] {
                guard let node = inputs?.child("hwin\(channel)")?.child(settings) else { continue }
                for model in node.children where model.properties["gain"] != nil {
                    let path = "/dev/\(duet.type)/hwin/hwin\(channel)/\(settings)/\(model.type)/gain"
                    let index = GlueProtocol.propertyIndex(path)
                    knobIndices[index] = .input(channel)
                    let slot: GainSlot = settings == "micSettings" ? .mic(channel) : .instrument(channel)
                    gainSlotByIndex[index] = slot
                    gainPathBySlot[slot] = path
                    if let db = model.properties["gain"]?.double { gainBySlot[slot] = db }
                }
            }
        }
        publishInputGains()
        restartExpectedUntil = .distantPast
        status = .ready
        // After a wake ApogeeGlue starts again at 0 dB: pull HP back to its limit at once.
        enforceHeadphoneLimit()
        scheduleMeterCheck(apps: root.child("Apps"))
    }

    // MARK: Meter wake-up

    /// A freshly started ApogeeGlue (e.g. after a reboot) streams no meter data until Control 2 has registered.
    /// If none arrives shortly after connecting and no real Control 2 is around, register once the way Control 2
    /// does, then reconnect so the temporary registration disappears. The stream then stays on.
    private func scheduleMeterCheck(apps: GlueProtocol.Node?) {
        guard !meterSeen, !wakeAttempted, meterCheckWork == nil else { return }
        guard apps?.child(GlueProtocol.controlAppName) == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.wakeMeterStream() }
        }
        meterCheckWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.meterCheckDelay, execute: work)
    }

    private func wakeMeterStream() {
        meterCheckWork = nil
        guard isActive, status == .ready, !meterSeen, !wakeAttempted, let uid = deviceUID else { return }
        wakeAttempted = true
        for frame in GlueProtocol.controlRegistrationFrames(deviceUID: uid, pid: ProcessInfo.processInfo.processIdentifier) {
            send(frame)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.wakeSettleDelay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isActive else { return }
                self.portIndex = 0
                self.connect()
            }
        }
    }
}
