import AppKit
import SwiftUI

/// Everything one output (SP or HP) needs to be drawn and controlled.
struct OutputChannel: Identifiable {
    let id: String
    let label: String
    let icon: String
    let gainDB: Double
    let range: ClosedRange<Double>
    /// Index into `MeterLevels.snapshot.outputs`; nil shows no level.
    let meterIndex: Int?
    /// False for outputs that have no level source at all, which leaves the meter area empty instead of drawing dead bars.
    var showsMeter = true
    /// The hardware knob is (probably) controlling this channel.
    let isActive: Bool
    let muted: Bool
    let canMute: Bool
    let canSetGain: Bool
    /// Explains why the channel is unavailable.
    let hint: String?
    let onMute: () -> Void
    let onGain: (Double) -> Void
    /// Volume limit (nil = none) and how to set it; the closure is nil where no limit can be set.
    var limit: Double?
    var onLimit: ((Double?) -> Void)?
}

/// A Core Audio input gain knob for one input column.
struct InputGainControl {
    let gainDB: Double
    let range: ClosedRange<Double>
    let canSet: Bool
    let onChange: (Double) -> Void
}

/// What the input columns need besides the meter readings themselves.
struct InputContext {
    let kinds: [GlueProtocol.InputKind]
    let glueUnavailable: Bool
    let activeInput: Int?
    /// Gain knob per input; nil where the input has no gain control (line level, or unknown).
    var gains: [InputGainControl?] = []

    func gain(at index: Int) -> InputGainControl? { index < gains.count ? gains[index] : nil }

    /// nil = not known yet: leave the icon blank rather than guess, so it never flips from a wrong icon.
    /// Without Apogee's service the setting can't be read at all, so fall back to the mic icon.
    func kind(at index: Int) -> GlueProtocol.InputKind? {
        if index < kinds.count { return kinds[index] }
        return glueUnavailable ? .unknown : nil
    }
}

extension MeterReading {
    /// Output meters show the level only: holding at the floor hides the peak-hold marker.
    static func output(_ db: Float?) -> MeterReading {
        MeterReading(level: db ?? MeterModel.floorDB, hold: MeterModel.floorDB, clipped: false)
    }
}

/// Explains why input levels are unavailable when the microphone fallback is blocked.
struct MicrophonePermissionNotice: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Microphone access is required to show input levels.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Open Privacy Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                    NSWorkspace.shared.open(url)
                }
            }
            .controlSize(.small)
        }
    }
}

extension Color {
    /// The meters' normal-level green: the system green toned down a little, so a full panel of bars is calmer and
    /// the yellow and red at the top stand out more.
    static let meterGreen = Color(nsColor: NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 0.24, green: 0.76, blue: 0.40, alpha: 1)
            : NSColor(srgbRed: 0.26, green: 0.72, blue: 0.40, alpha: 1)
    })
}

/// An empty circle with a dot in the middle that fills in while the option is on. Neutral rather than green, so it
/// doesn't compete with the meters.
struct RadioToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 5) {
                ZStack {
                    Circle().strokeBorder(Color.secondary, lineWidth: 1)
                    Circle()
                        .fill(configuration.isOn ? Color.primary.opacity(0.8) : Color.clear)
                        .padding(3)
                }
                .frame(width: 12, height: 12)
                configuration.label
            }
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

/// Geometry shared by the input and output columns.
enum Layout {
    static let panelPadding: CGFloat = 12
    static let iconWidth: CGFloat = 16
}

struct PanelView: View {
    @EnvironmentObject private var device: DeviceController
    @EnvironmentObject private var meters: MeterModel
    @EnvironmentObject private var loginItem: LoginItem
    @EnvironmentObject private var glue: GlueClient
    @EnvironmentObject private var keys: VolumeKeys
    @EnvironmentObject private var readout: VolumeReadout
    @EnvironmentObject private var recovery: GlueRecovery
    @EnvironmentObject private var limits: OutputLimits

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            if device.isConnected {
                VerticalMeters(
                    outputs: outputChannels,
                    inputs: inputContext,
                    inputCount: device.inputChannels,
                    levels: meters.levels,
                    notice: meters.blockedByPermission ? .permission : meters.failed ? .unreadable : nil
                )
            } else {
                Text("Connect your Apogee Duet or JAM Plus via USB.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            }
            Divider()
            footer
        }
        .padding(Layout.panelPadding)
        .frame(width: VerticalLayout.panelWidth)
        // SwiftUI defers view updates (incl. onChange) while the panel is hidden, so
        // panel visibility is applied directly from the window-visibility callback.
        .background(WindowVisibilityObserver { visible in
            if visible {
                device.reloadValues()
                loginItem.refresh()
                keys.refresh()
                recovery.refresh()
            }
            readout.panelVisible = visible
            applyActivity(visible: visible)
        })
        .onChange(of: device.deviceID) { _ in syncActivity() }
        .onChange(of: device.inputChannels) { _ in syncActivity() }
        .onChange(of: glue.status) { _ in syncActivity() }
    }

    private func applyActivity(visible: Bool) {
        meters.setPanelVisible(visible)
        LiveActivity.sync(device: device, glue: glue, meters: meters)
    }

    private func syncActivity() {
        // Deferred so model changes are never published from inside a SwiftUI view update.
        DispatchQueue.main.async { LiveActivity.sync(device: device, glue: glue, meters: meters) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            DeviceIcon(model: device.displayModel)
                .frame(width: Layout.iconWidth)
            Text(device.isConnected ? device.name : "Apogee")
                .font(.headline)
            Spacer()
            if device.isConnected, device.sampleRate > 0 {
                Text(Self.formatRate(device.sampleRate))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            let statusColor = device.isConnected ? Color.green : Color.secondary.opacity(0.4)
            Circle()
                .fill(statusColor)
                .frame(width: 6, height: 6)
                .padding(2)
                .background(Circle().fill(statusColor.opacity(0.25)))
                .help(device.isConnected ? "Connected" : "Not connected")
        }
    }

    /// SP and HP (Glue models), or the single output of a Core Audio-only model.
    private var outputChannels: [OutputChannel] {
        let model = device.model ?? .duet
        var channels = [OutputChannel(
            id: "main", label: model.outputLabel, icon: model.outputIcon,
            gainDB: Double(device.volumeDB),
            range: Double(device.volumeRangeDB.lowerBound)...Double(device.volumeRangeDB.upperBound),
            meterIndex: 0, showsMeter: model.usesGlue || OutputPeakTap.isSupported, isActive: glue.knobTarget == .main,
            muted: device.isMuted, canMute: device.canMute, canSetGain: device.canSetVolume, hint: nil,
            onMute: device.toggleMute,
            onGain: { [device, glue] in device.setVolumeDB(Float($0)); glue.noteLocalChange(.main) },
            limit: limits.limit(model, .main),
            onLimit: { [limits] in limits.set($0, model: model, channel: .main) }
        )]
        guard model.usesGlue else { return channels }
        if let hp = glue.headphone, glue.status == .ready {
            channels.append(OutputChannel(
                id: "hp", label: "HP", icon: "headphones",
                gainDB: hp.gainDB, range: GlueClient.gainRange,
                meterIndex: 1, isActive: glue.knobTarget == .headphone,
                muted: hp.muted, canMute: true, canSetGain: true, hint: nil,
                onMute: glue.toggleHeadphoneMute, onGain: glue.setHeadphoneGain,
                limit: limits.limit(model, .headphone),
                onLimit: { [limits] in limits.set($0, model: model, channel: .headphone) }
            ))
        } else {
            channels.append(OutputChannel(
                id: "hp", label: "HP", icon: "headphones",
                gainDB: GlueClient.gainRange.lowerBound, range: GlueClient.gainRange,
                meterIndex: nil, isActive: false, muted: false, canMute: false, canSetGain: false,
                hint: glue.status == .unavailable
                    ? "Headphone control needs Apogee's background service (installed with Apogee Control 2)."
                    : "Connecting…",
                onMute: {}, onGain: { _ in }
            ))
        }
        return channels
    }

    private var inputContext: InputContext {
        let model = device.model ?? .duet
        let gain = device.inputGain.map { gain in
            InputGainControl(
                gainDB: Double(gain.dB),
                range: Double(gain.range.lowerBound)...Double(gain.range.upperBound),
                canSet: gain.canSet,
                onChange: { [device] in device.setInputGainDB(Float($0)) }
            )
        }
        guard model.usesGlue else {
            return InputContext(kinds: model.fixedInputKinds, glueUnavailable: false, activeInput: nil, gains: [gain])
        }
        let glueGains = glue.inputGains.enumerated().map { channel, state in
            state.map { state in
                InputGainControl(
                    gainDB: state.gainDB, range: state.range, canSet: glue.status == .ready,
                    onChange: { [glue] in glue.setInputGain(channel: channel, $0) }
                )
            }
        }
        return InputContext(
            kinds: glue.inputKinds,
            glueUnavailable: glue.status == .unavailable,
            activeInput: { if case .input(let channel) = glue.knobTarget { channel } else { nil } }(),
            gains: glueGains
        )
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("Autostart", isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { loginItem.set($0) }
                ))
                .toggleStyle(RadioToggleStyle())
                .font(.caption)
                Toggle("Hotkeys", isOn: $keys.isEnabled)
                    .toggleStyle(RadioToggleStyle())
                    .font(.caption)
                    .help("F10–F12 change the SP volume in 1 dB steps; hold Cmd to change the headphone level instead. Needs Accessibility access.")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if keys.status == .needsPermission {
                Button("Allow in Accessibility Settings…", action: keys.openAccessibilitySettings)
                    .buttonStyle(.link)
                    .font(.caption)
            }
            if device.model?.usesGlue == true, recovery.isInstalled == false {
                Button(recovery.commandCopied ? "Command copied: paste it in Terminal" : "Fix wrong level after sleep…",
                       action: recovery.copySetupCommand)
                    .buttonStyle(.link)
                    .font(.caption)
                    .help("After the Mac wakes, Apogee's service can forget the output state (level and mute) and report it wrongly. This copies a one-time setup command that lets Apogee Buddy restart that service after each wake.")
            }
            if loginItem.needsApproval {
                Button("Approve in Login Items Settings…", action: loginItem.openSettings)
                    .buttonStyle(.link)
                    .font(.caption)
            }
            if let error = loginItem.lastError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private static func formatRate(_ rate: Double) -> String {
        let khz = rate / 1000
        return khz.rounded() == khz ? "\(Int(khz)) kHz" : String(format: "%.1f kHz", khz)
    }
}

/// The device mark shown in the header: a template image from the app bundle (tinted like the other icons),
/// with an SF Symbol as fallback.
private struct DeviceIcon: View {
    let model: DeviceModel

    var body: some View {
        if let image = NSImage(named: model.headerImage) {
            Image(nsImage: image)
                .renderingMode(.template)
                .foregroundStyle(.secondary)
        } else {
            Image(systemName: model.headerSymbol)
                .foregroundStyle(.secondary)
        }
    }
}

/// Icon for an input's analog level setting, tinted like the SF Symbols used for the outputs; on the active
/// channel's disc it takes the disc's glyph colour.
/// All three use template images from the app bundle, with an SF Symbol as fallback.
struct InputIcon: View {
    let kind: GlueProtocol.InputKind?
    var isActive = false

    private var tint: Color { isActive ? ActiveChip.glyph : .primary }

    var body: some View {
        switch kind {
        case .instrument: bundled("InputIconInst", fallback: "guitars")
        case .mic, .unknown: bundled("InputIconMic", fallback: "mic")
        case .line: bundled("InputIconLine", fallback: "cable.connector")
        case nil: Color.clear
        }
    }

    @ViewBuilder
    private func bundled(_ resource: String, fallback: String) -> some View {
        if let image = NSImage(named: resource) {
            Image(nsImage: image)
                .renderingMode(.template)
                .foregroundStyle(tint)
        } else {
            Image(systemName: fallback)
                .foregroundStyle(tint)
        }
    }
}

/// Vertical level bar, filling from the bottom.
struct MeterBar: View {
    let reading: MeterReading
    /// False inside a track, which is the bar's background.
    var drawsBackground = true

    static func fraction(_ db: Float) -> CGFloat {
        CGFloat((db - MeterModel.floorDB) / -MeterModel.floorDB).clamped(to: 0...1)
    }

    var body: some View {
        GeometryReader { geo in
            let length = geo.size.height
            ZStack(alignment: .bottom) {
                if drawsBackground { RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.2)) }
                LinearGradient(
                    stops: [
                        .init(color: .meterGreen, location: 0),
                        .init(color: .meterGreen, location: Self.fraction(-18)),
                        .init(color: .yellow, location: Self.fraction(-6)),
                        .init(color: .red, location: 1),
                    ],
                    startPoint: .bottom, endPoint: .top
                )
                .mask(alignment: .bottom) {
                    Rectangle().frame(height: length * Self.fraction(reading.level))
                }
                .clipShape(RoundedRectangle(cornerRadius: 2))
                if reading.hold > MeterModel.floorDB {
                    Rectangle()
                        .fill(Color.primary.opacity(0.8))
                        .frame(height: 2)
                        .offset(y: -max(length * Self.fraction(reading.hold) - 2, 0))
                }
            }
        }
    }
}

/// Reports whether the hosting MenuBarExtra panel is on screen, so meters only run while visible.
private struct WindowVisibilityObserver: NSViewRepresentable {
    let onChange: (Bool) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.onChange = onChange
    }

    final class ObserverView: NSView {
        var onChange: ((Bool) -> Void)?
        private var token: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let token { NotificationCenter.default.removeObserver(token) }
            token = nil
            guard let window else {
                report(false)
                return
            }
            token = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self, weak window] _ in
                self?.report(window?.occlusionState.contains(.visible) ?? false)
            }
            report(window.occlusionState.contains(.visible))
        }

        private func report(_ visible: Bool) {
            DispatchQueue.main.async { [weak self] in self?.onChange?(visible) }
        }

        deinit {
            if let token { NotificationCenter.default.removeObserver(token) }
        }
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
