import AppKit
import SwiftUI

/// Column geometry shared by the output and input rows so icons, labels, tracks and values line up.
private enum Layout {
    static let panelWidth: CGFloat = 260
    static let panelPadding: CGFloat = 12
    static let iconWidth: CGFloat = 16
    static let labelWidth: CGFloat = 30
    static let valueWidth: CGFloat = 42
    static let spacing: CGFloat = 6
}

struct PanelView: View {
    @EnvironmentObject private var duet: DuetController
    @EnvironmentObject private var meters: MeterModel
    @EnvironmentObject private var loginItem: LoginItem
    @EnvironmentObject private var glue: GlueClient
    @State private var isVisible = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            if duet.isConnected {
                outputSection
                inputSection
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
        .frame(width: Layout.panelWidth)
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
            Image(systemName: "hifispeaker.fill")
                .foregroundStyle(.secondary)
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

    private var outputSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Outputs")
            OutputRow(
                label: "Main",
                icon: "hifispeaker",
                gainDB: Double(duet.volumeDB),
                range: Double(duet.volumeRangeDB.lowerBound)...Double(duet.volumeRangeDB.upperBound),
                levels: meters.levels,
                meterIndex: 0,
                isActive: glue.knobTarget == .main,
                muted: duet.isMuted,
                canMute: duet.canMute,
                canSetGain: duet.canSetVolume,
                onMute: duet.toggleMute,
                onGain: { duet.setVolumeDB(Float($0)); glue.noteLocalChange(.main) }
            )
            if let hp = glue.headphone, glue.status == .ready {
                OutputRow(
                    label: "HP",
                    icon: "headphones",
                    gainDB: hp.gainDB,
                    range: GlueClient.gainRange,
                    levels: meters.levels,
                    meterIndex: 1,
                    isActive: glue.knobTarget == .headphone,
                    muted: hp.muted,
                    canMute: true,
                    canSetGain: true,
                    onMute: glue.toggleHeadphoneMute,
                    onGain: glue.setHeadphoneGain
                )
            } else {
                OutputRow(
                    label: "HP", icon: "headphones", gainDB: GlueClient.gainRange.lowerBound,
                    range: GlueClient.gainRange, levels: meters.levels, meterIndex: nil, isActive: false, muted: false, canMute: false, canSetGain: false,
                    onMute: {}, onGain: { _ in }
                )
                .help(glue.status == .unavailable
                      ? "Headphone control needs Apogee's background service (installed with Apogee Control 2)."
                      : "Connecting…")
            }
        }
    }

    @ViewBuilder
    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Inputs")
            if meters.blockedByPermission {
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
            } else {
                if meters.failed {
                    Text("Unable to read input levels.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                InputMeters(
                    levels: meters.levels,
                    kinds: glue.inputKinds,
                    glueUnavailable: glue.status == .unavailable,
                    activeInput: { if case .input(let channel) = glue.knobTarget { channel } else { nil } }()
                )
                MeterScale()
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle("Auto Run", isOn: Binding(
                    get: { loginItem.isEnabled },
                    set: { loginItem.set($0) }
                ))
                .toggleStyle(.checkbox)
                .font(.caption)
                Spacer()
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
    let label: String
    let icon: String
    let gainDB: Double
    let range: ClosedRange<Double>
    let levels: MeterLevels
    /// Index into `levels.snapshot.outputs`; nil shows no level.
    let meterIndex: Int?
    /// The hardware knob is (probably) controlling this channel.
    let isActive: Bool
    let muted: Bool
    let canMute: Bool
    let canSetGain: Bool
    let onMute: () -> Void
    let onGain: (Double) -> Void

    var body: some View {
        HStack(spacing: Layout.spacing) {
            Button(action: onMute) {
                Image(systemName: muted ? "speaker.slash.fill" : icon)
                    .frame(width: Layout.iconWidth)
                    .foregroundStyle(muted ? Color.red : isActive ? Color.accentColor : Color.primary)
            }
            .buttonStyle(.borderless)
            .disabled(!canMute)
            .help(muted ? "Unmute \(label)" : "Mute \(label)")
            .accessibilityLabel(muted ? "Unmute \(label)" : "Mute \(label)")

            Text(label)
                .font(.caption)
                .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                .frame(width: Layout.labelWidth, alignment: .leading)

            LevelSlider(
                levels: levels,
                meterIndex: meterIndex,
                gainDB: gainDB,
                range: range,
                isEnabled: canSetGain,
                accessibilityLabel: "\(label) level",
                onGain: onGain
            )

            Text(!canSetGain ? "—" : muted ? "Muted" : "\(Int(gainDB.rounded())) dB")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: Layout.valueWidth, alignment: .trailing)
        }
    }
}

/// The only part of an output row that observes the meter stream, so a tick re-renders just the slider.
private struct LevelSlider: View {
    @ObservedObject var levels: MeterLevels
    let meterIndex: Int?
    let gainDB: Double
    let range: ClosedRange<Double>
    let isEnabled: Bool
    let accessibilityLabel: String
    let onGain: (Double) -> Void

    /// Pre-fader stereo signal on the same -60…0 dBFS scale as the input meters, so it ignores gain and mute.
    private var outputLevel: (left: CGFloat, right: CGFloat)? {
        let outputs = levels.snapshot.outputs
        guard let index = meterIndex, index < outputs.count else { return nil }
        return (MeterBar.fraction(outputs[index].left), MeterBar.fraction(outputs[index].right))
    }

    var body: some View {
        // Quantised to whole dB here; `step:` would draw tick marks on the slider.
        MeterSlider(
            value: gainDB,
            range: range,
            isEnabled: isEnabled,
            meter: outputLevel,
            accessibilityLabel: accessibilityLabel,
            onChange: { let step = $0.rounded(); if step != gainDB { onGain(step) } }
        )
    }
}

private struct InputMeters: View {
    @ObservedObject var levels: MeterLevels
    let kinds: [GlueProtocol.InputKind]
    let glueUnavailable: Bool
    let activeInput: Int?

    /// nil = not known yet: leave the icon blank rather than guess, so it never flips from a wrong icon.
    /// Without Apogee's service the setting can't be read at all, so fall back to the mic icon.
    private func kind(at index: Int) -> GlueProtocol.InputKind? {
        if index < kinds.count { return kinds[index] }
        return glueUnavailable ? .unknown : nil
    }

    var body: some View {
        ForEach(Array(levels.snapshot.inputs.enumerated()), id: \.offset) { index, reading in
            MeterRow(label: "IN \(index + 1)", kind: kind(at: index), isActive: activeInput == index, reading: reading)
        }
    }
}

private struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

/// Icon for an input's analog level setting, tinted like the SF Symbols used for the outputs.
/// All three use template images from the app bundle, with an SF Symbol as fallback.
private struct InputIcon: View {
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
            // Sits under the number of the output rows' "-53 dB" readout; the hidden text takes the same space.
            HStack(spacing: 0) {
                Text("-53").hidden().overlay {
                    Circle().fill(reading.clipped ? Color.red : Color.secondary.opacity(0.25)).frame(width: 8, height: 8)
                }
                Text(" dB").hidden()
            }
            .font(.caption.monospacedDigit())
            .frame(width: Layout.valueWidth, alignment: .trailing)
            .help("Clip")
        }
    }
}

private struct MeterBar: View {
    let reading: MeterReading

    static func fraction(_ db: Float) -> CGFloat {
        CGFloat((db - MeterModel.floorDB) / -MeterModel.floorDB).clamped(to: 0...1)
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.2))
                LinearGradient(
                    stops: [
                        .init(color: .green, location: 0),
                        .init(color: .green, location: Self.fraction(-18)),
                        .init(color: .yellow, location: Self.fraction(-6)),
                        .init(color: .red, location: 1),
                    ],
                    startPoint: .leading, endPoint: .trailing
                )
                .mask(alignment: .leading) {
                    Rectangle().frame(width: width * Self.fraction(reading.level))
                }
                .clipShape(RoundedRectangle(cornerRadius: 2))
                if reading.hold > MeterModel.floorDB {
                    Rectangle()
                        .fill(Color.primary.opacity(0.8))
                        .frame(width: 2)
                        .offset(x: max(width * Self.fraction(reading.hold) - 2, 0))
                }
            }
        }
    }
}

private struct MeterScale: View {
    private let marks: [Float] = [-60, -40, -20, -6, 0]

    var body: some View {
        HStack(spacing: Layout.spacing) {
            Color.clear.frame(width: Layout.iconWidth + Layout.spacing + Layout.labelWidth, height: 1)
            GeometryReader { geo in
                ForEach(marks, id: \.self) { mark in
                    Text(mark == 0 ? "0" : "\(Int(mark))")
                        .font(.system(size: 8).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                        .position(x: geo.size.width * MeterBar.fraction(mark), y: 5)
                }
            }
            .frame(height: 10)
            Color.clear.frame(width: Layout.valueWidth, height: 1)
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
