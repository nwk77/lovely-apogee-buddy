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

/// What the input columns need besides the meter readings themselves.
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

extension Color {
    /// Colour of the channel the hardware knob controls. The plain accent colour is too faint for small text and
    /// icons on a light panel, so it is darkened there; on a dark panel the accent colour is used as is.
    static let activeChannel = Color(nsColor: NSColor(name: nil) { appearance in
        let accent = NSColor.controlAccentColor
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark ? accent : (accent.blended(withFraction: 0.4, of: .black) ?? accent)
    })
}

/// An empty circle with a dot in the middle that lights up green while the option is on.
struct RadioToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 5) {
                ZStack {
                    Circle().strokeBorder(Color.secondary, lineWidth: 1)
                    Circle()
                        .fill(configuration.isOn ? Color.green : Color.secondary.opacity(0.25))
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
    static let knobSize: CGFloat = 30
}

struct PanelView: View {
    @EnvironmentObject private var duet: DuetController
    @EnvironmentObject private var meters: MeterModel
    @EnvironmentObject private var loginItem: LoginItem
    @EnvironmentObject private var glue: GlueClient
    @EnvironmentObject private var keys: VolumeKeys
    @EnvironmentObject private var readout: VolumeReadout

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            if duet.isConnected {
                VerticalMeters(
                    outputs: outputChannels,
                    inputs: inputContext,
                    inputCount: duet.inputChannels,
                    levels: meters.levels,
                    notice: meters.blockedByPermission ? .permission : meters.failed ? .unreadable : nil
                )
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
        .frame(width: VerticalLayout.panelWidth)
        // SwiftUI defers view updates (incl. onChange) while the panel is hidden, so
        // panel visibility is applied directly from the window-visibility callback.
        .background(WindowVisibilityObserver { visible in
            if visible {
                duet.reloadValues()
                loginItem.refresh()
                keys.refresh()
            }
            readout.panelVisible = visible
            applyActivity(visible: visible)
        })
        .onChange(of: duet.deviceID) { _ in syncActivity() }
        .onChange(of: duet.inputChannels) { _ in syncActivity() }
        .onChange(of: glue.status) { _ in syncActivity() }
    }

    private func applyActivity(visible: Bool) {
        meters.setPanelVisible(visible)
        LiveActivity.sync(duet: duet, glue: glue, meters: meters)
    }

    private func syncActivity() {
        // Deferred so model changes are never published from inside a SwiftUI view update.
        DispatchQueue.main.async { LiveActivity.sync(duet: duet, glue: glue, meters: meters) }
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

    /// SP and HP.
    private var outputChannels: [OutputChannel] {
        var channels = [OutputChannel(
            id: "main", label: "SP", icon: "hifispeaker",
            gainDB: Double(duet.volumeDB),
            range: Double(duet.volumeRangeDB.lowerBound)...Double(duet.volumeRangeDB.upperBound),
            meterIndex: 0, isActive: glue.knobTarget == .main,
            muted: duet.isMuted, canMute: duet.canMute, canSetGain: duet.canSetVolume, hint: nil,
            onMute: duet.toggleMute,
            onGain: { [duet, glue] in duet.setVolumeDB(Float($0)); glue.noteLocalChange(.main) }
        )]
        if let hp = glue.headphone, glue.status == .ready {
            channels.append(OutputChannel(
                id: "hp", label: "HP", icon: "headphones",
                gainDB: hp.gainDB, range: GlueClient.gainRange,
                meterIndex: 1, isActive: glue.knobTarget == .headphone,
                muted: hp.muted, canMute: true, canSetGain: true, hint: nil,
                onMute: glue.toggleHeadphoneMute, onGain: glue.setHeadphoneGain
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
        InputContext(
            kinds: glue.inputKinds,
            glueUnavailable: glue.status == .unavailable,
            activeInput: { if case .input(let channel) = glue.knobTarget { channel } else { nil } }()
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
                    .controlSize(.small)
            }
            if keys.status == .needsPermission {
                Button("Allow in Accessibility Settings…", action: keys.openAccessibilitySettings)
                    .buttonStyle(.link)
                    .font(.caption)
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

/// Icon for an input's analog level setting, tinted like the SF Symbols used for the outputs.
/// All three use template images from the app bundle, with an SF Symbol as fallback.
struct InputIcon: View {
    let kind: GlueProtocol.InputKind?
    var isActive = false

    private var tint: Color { isActive ? .activeChannel : .primary }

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

    static func fraction(_ db: Float) -> CGFloat {
        CGFloat((db - MeterModel.floorDB) / -MeterModel.floorDB).clamped(to: 0...1)
    }

    var body: some View {
        GeometryReader { geo in
            let length = geo.size.height
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.2))
                LinearGradient(
                    stops: [
                        .init(color: .green, location: 0),
                        .init(color: .green, location: Self.fraction(-18)),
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
