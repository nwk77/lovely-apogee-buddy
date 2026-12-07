import AppKit
import SwiftUI

/// Which arrangement of the meters the panel shows.
enum PanelLayout: String {
    case horizontal, vertical
}

/// Everything one output (Main or HP) needs to be drawn and controlled, independent of the panel layout.
struct OutputChannel: Identifiable {
    let id: String
    /// Used in the horizontal layout and for accessibility.
    let label: String
    /// Short label under the column in the vertical layout.
    let columnLabel: String
    let icon: String
    let gainDB: Double
    let range: ClosedRange<Double>
    /// Index into `MeterLevels.snapshot.outputs`; nil shows no level.
    let meterIndex: Int?
    /// The hardware knob is (probably) controlling this channel.
    let isActive: Bool
    let muted: Bool
    let canMute: Bool
    let canSetGain: Bool
    /// Explains why the channel is unavailable.
    let hint: String?
    let onMute: () -> Void
    let onGain: (Double) -> Void
}

/// What the input rows/columns need besides the meter readings themselves.
struct InputContext {
    let kinds: [GlueProtocol.InputKind]
    let glueUnavailable: Bool
    let activeInput: Int?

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

/// Column geometry shared by the output and input rows so icons, labels, meters and knobs line up.
enum Layout {
    static let panelWidth: CGFloat = 260
    static let panelPadding: CGFloat = 12
    static let iconWidth: CGFloat = 16
    static let labelWidth: CGFloat = 30
    static let knobSize: CGFloat = 30
    static let spacing: CGFloat = 6
    /// Vertical gap between the four meter rows (each is `knobSize` tall, so all meters share one pitch).
    static let rowSpacing: CGFloat = 2
}

struct PanelView: View {
    @EnvironmentObject private var duet: DuetController
    @EnvironmentObject private var meters: MeterModel
    @EnvironmentObject private var loginItem: LoginItem
    @EnvironmentObject private var glue: GlueClient
    @State private var isVisible = false
    @AppStorage("panelLayout") private var layout: PanelLayout = .horizontal

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            if duet.isConnected {
                switch layout {
                case .horizontal:
                    // All four meter rows share one pitch.
                    VStack(alignment: .leading, spacing: Layout.rowSpacing) {
                        outputRows
                        inputRows
                    }
                case .vertical:
                    VerticalMeters(
                        outputs: outputChannels,
                        inputs: inputContext,
                        inputCount: duet.inputChannels,
                        levels: meters.levels,
                        notice: meters.blockedByPermission ? .permission : meters.failed ? .unreadable : nil
                    )
                }
            } else {
                Text("Connect your Apogee Duet via USB.")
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
        .frame(width: layout == .vertical ? VerticalLayout.panelWidth : Layout.panelWidth)
        // SwiftUI defers view updates (incl. onChange) while the panel is hidden, so
        // start/stop live work directly from the window-visibility callback.
        .background(WindowVisibilityObserver { visible in
            isVisible = visible
            if visible {
                duet.reloadValues()
                loginItem.refresh()
            }
            applyActivity(visible: visible)
        })
        .onChange(of: duet.deviceID) { _ in syncActivity() }
        .onChange(of: duet.inputChannels) { _ in syncActivity() }
        .onChange(of: glue.status) { _ in syncActivity() }
    }

    private func applyActivity(visible: Bool) {
        glue.onMeterLevels = { [weak meters] in meters?.ingestGlue($0) }
        glue.setActive(visible && duet.isConnected)
        meters.update(device: duet.deviceID, channelCount: duet.inputChannels, visible: visible, glue: glue.status)
    }

    private func syncActivity() {
        // Deferred so model changes are never published from inside a SwiftUI view update.
        DispatchQueue.main.async { [isVisible] in applyActivity(visible: isVisible) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            DeviceIcon()
                .frame(width: Layout.iconWidth)
            Text(duet.isConnected ? duet.name : "Duet")
                .font(.headline)
            Spacer()
            if duet.isConnected, duet.sampleRate > 0 {
                Text(Self.formatRate(duet.sampleRate))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Circle()
                .fill(duet.isConnected ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 8, height: 8)
                .help(duet.isConnected ? "Connected" : "Not connected")
        }
    }

    /// Main and HP, shared by both layouts.
    private var outputChannels: [OutputChannel] {
        var channels = [OutputChannel(
            id: "main", label: "SP", columnLabel: "SP", icon: "hifispeaker",
            gainDB: Double(duet.volumeDB),
            range: Double(duet.volumeRangeDB.lowerBound)...Double(duet.volumeRangeDB.upperBound),
            meterIndex: 0, isActive: glue.knobTarget == .main,
            muted: duet.isMuted, canMute: duet.canMute, canSetGain: duet.canSetVolume, hint: nil,
            onMute: duet.toggleMute,
            onGain: { [duet, glue] in duet.setVolumeDB(Float($0)); glue.noteLocalChange(.main) }
        )]
        if let hp = glue.headphone, glue.status == .ready {
            channels.append(OutputChannel(
                id: "hp", label: "HP", columnLabel: "HP", icon: "headphones",
                gainDB: hp.gainDB, range: GlueClient.gainRange,
                meterIndex: 1, isActive: glue.knobTarget == .headphone,
                muted: hp.muted, canMute: true, canSetGain: true, hint: nil,
                onMute: glue.toggleHeadphoneMute, onGain: glue.setHeadphoneGain
            ))
        } else {
            channels.append(OutputChannel(
                id: "hp", label: "HP", columnLabel: "HP", icon: "headphones",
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
        InputContext(
            kinds: glue.inputKinds,
            glueUnavailable: glue.status == .unavailable,
            activeInput: { if case .input(let channel) = glue.knobTarget { channel } else { nil } }()
        )
    }

    @ViewBuilder
    private var outputRows: some View {
        ForEach(outputChannels) { channel in
            OutputRow(channel: channel, levels: meters.levels)
        }
    }

    @ViewBuilder
    private var inputRows: some View {
        Group {
            if meters.blockedByPermission {
                MicrophonePermissionNotice()
            } else {
                if meters.failed {
                    Text("Unable to read input levels.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                InputMeters(levels: meters.levels, context: inputContext)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("Autostart", isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { loginItem.set($0) }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
                Spacer()
                Button {
                    layout = layout == .horizontal ? .vertical : .horizontal
                } label: {
                    Image(systemName: layout == .horizontal ? "chart.bar.fill" : "line.3.horizontal")
                }
                .buttonStyle(.borderless)
                .help(layout == .horizontal ? "Switch to the vertical layout" : "Switch to the horizontal layout")
                .accessibilityLabel(layout == .horizontal ? "Vertical layout" : "Horizontal layout")
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
                    .controlSize(.small)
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

private struct OutputRow: View {
    let channel: OutputChannel
    let levels: MeterLevels

    var body: some View {
        HStack(spacing: Layout.spacing) {
            Button(action: channel.onMute) {
                Image(systemName: channel.muted ? "speaker.slash.fill" : channel.icon)
                    .frame(width: Layout.iconWidth)
                    .foregroundStyle(channel.muted ? Color.red : channel.isActive ? Color.accentColor : Color.primary)
            }
            .buttonStyle(.borderless)
            .disabled(!channel.canMute)
            .help(channel.muted ? "Unmute \(channel.label)" : "Mute \(channel.label)")
            .accessibilityLabel(channel.muted ? "Unmute \(channel.label)" : "Mute \(channel.label)")

            Text(channel.label)
                .font(.caption)
                .foregroundStyle(channel.isActive ? Color.accentColor : Color.secondary)
                .frame(width: Layout.labelWidth, alignment: .leading)

            OutputMeters(levels: levels, meterIndex: channel.meterIndex)

            GainKnob(
                value: channel.gainDB,
                range: channel.range,
                isEnabled: channel.canSetGain,
                muted: channel.muted,
                accessibilityLabel: "\(channel.label) level",
                onChange: channel.onGain
            )
            .frame(width: Layout.knobSize, height: Layout.knobSize)
        }
        .help(channel.hint ?? "")
    }
}

/// Pre-fader stereo level (left over right) on the same -60…0 dBFS scale as the input meters, so it ignores
/// gain and mute. The only part of an output row that observes the meter stream, so a tick re-renders just this.
private struct OutputMeters: View {
    @ObservedObject var levels: MeterLevels
    let meterIndex: Int?

    var body: some View {
        let outputs = levels.snapshot.outputs
        let level = meterIndex.flatMap { $0 < outputs.count ? outputs[$0] : nil }
        VStack(spacing: 1) {
            MeterBar(reading: .output(level?.left)).frame(height: 4)
            MeterBar(reading: .output(level?.right)).frame(height: 4)
        }
    }
}

private struct InputMeters: View {
    @ObservedObject var levels: MeterLevels
    let context: InputContext

    var body: some View {
        ForEach(Array(levels.snapshot.inputs.enumerated()), id: \.offset) { index, reading in
            MeterRow(label: "IN \(index + 1)", kind: context.kind(at: index), isActive: context.activeInput == index, reading: reading)
        }
    }
}

/// Icon for an input's analog level setting, tinted like the SF Symbols used for the outputs.
/// All three use template images from the app bundle, with an SF Symbol as fallback.
/// The Duet 3 mark shown in the header: a template image from the app bundle (tinted like the other icons),
/// with an SF Symbol as fallback.
private struct DeviceIcon: View {
    var body: some View {
        if let image = NSImage(named: "Duet3Icon") {
            Image(nsImage: image)
                .renderingMode(.template)
                .foregroundStyle(.secondary)
        } else {
            Image(systemName: "hifispeaker.fill")
                .foregroundStyle(.secondary)
        }
    }
}

struct InputIcon: View {
    let kind: GlueProtocol.InputKind?
    var isActive = false

    private var tint: Color { isActive ? .accentColor : .primary }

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

private struct MeterRow: View {
    let label: String
    let kind: GlueProtocol.InputKind?
    let isActive: Bool
    let reading: MeterReading

    var body: some View {
        HStack(spacing: Layout.spacing) {
            // Fixed height so a taller glyph (the guitar) can't change the row spacing.
            InputIcon(kind: kind, isActive: isActive).frame(width: Layout.iconWidth, height: Layout.iconWidth)
            Text(label)
                .font(.caption)
                .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                .frame(width: Layout.labelWidth, alignment: .leading)
            MeterBar(reading: reading)
                .frame(height: 8)
            // Centred in the same column as the output knobs.
            Circle()
                .fill(reading.clipped ? Color.red : Color.secondary.opacity(0.25))
                .frame(width: 8, height: 8)
                .frame(width: Layout.knobSize)
                .help("Clip")
        }
        // Same height as an output row so the four meters are evenly spaced.
        .frame(height: Layout.knobSize)
    }
}

struct MeterBar: View {
    let reading: MeterReading
    /// `.horizontal` fills from the left, `.vertical` from the bottom.
    var axis: Axis = .horizontal

    static func fraction(_ db: Float) -> CGFloat {
        CGFloat((db - MeterModel.floorDB) / -MeterModel.floorDB).clamped(to: 0...1)
    }

    var body: some View {
        GeometryReader { geo in
            let vertical = axis == .vertical
            let length = vertical ? geo.size.height : geo.size.width
            ZStack(alignment: vertical ? .bottom : .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.2))
                LinearGradient(
                    stops: [
                        .init(color: .green, location: 0),
                        .init(color: .green, location: Self.fraction(-18)),
                        .init(color: .yellow, location: Self.fraction(-6)),
                        .init(color: .red, location: 1),
                    ],
                    startPoint: vertical ? .bottom : .leading, endPoint: vertical ? .top : .trailing
                )
                .mask(alignment: vertical ? .bottom : .leading) {
                    Rectangle().frame(
                        width: vertical ? nil : length * Self.fraction(reading.level),
                        height: vertical ? length * Self.fraction(reading.level) : nil
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 2))
                if reading.hold > MeterModel.floorDB {
                    let travel = max(length * Self.fraction(reading.hold) - 2, 0)
                    Rectangle()
                        .fill(Color.primary.opacity(0.8))
                        .frame(width: vertical ? nil : 2, height: vertical ? 2 : nil)
                        .offset(x: vertical ? 0 : travel, y: vertical ? -travel : 0)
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
