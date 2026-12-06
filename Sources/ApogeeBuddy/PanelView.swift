import AppKit
import SwiftUI

/// Column geometry shared by the output and input rows so icons, labels, meters and knobs line up.
private enum Layout {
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            if duet.isConnected {
                // One block: outputs, the shared dB scale as the divider, then inputs.
                VStack(alignment: .leading, spacing: Layout.rowSpacing) {
                    outputRows
                    MeterScale()
                    inputRows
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

    @ViewBuilder
    private var outputRows: some View {
        Group {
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
    private var inputRows: some View {
        Group {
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

            OutputMeters(levels: levels, meterIndex: meterIndex)

            GainKnob(
                value: gainDB,
                range: range,
                isEnabled: canSetGain,
                muted: muted,
                accessibilityLabel: "\(label) level",
                onChange: onGain
            )
            .frame(width: Layout.knobSize, height: Layout.knobSize)
        }
    }
}

/// Pre-fader stereo level (left over right) on the same -60…0 dBFS scale as the input meters, so it ignores
/// gain and mute. The only part of an output row that observes the meter stream, so a tick re-renders just this.
private struct OutputMeters: View {
    @ObservedObject var levels: MeterLevels
    let meterIndex: Int?

    private func reading(_ db: Float?) -> MeterReading {
        // hold at the floor hides the peak-hold marker; outputs show the level only.
        MeterReading(level: db ?? MeterModel.floorDB, hold: MeterModel.floorDB, clipped: false)
    }

    var body: some View {
        let outputs = levels.snapshot.outputs
        let level = meterIndex.flatMap { $0 < outputs.count ? outputs[$0] : nil }
        VStack(spacing: 1) {
            MeterBar(reading: reading(level?.left)).frame(height: 4)
            MeterBar(reading: reading(level?.right)).frame(height: 4)
        }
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

/// dB ruler shared by the output and input meters, aligned to the meter bars. It is symmetric: a hairline above
/// the numbers with ticks pointing up (away from them), and the same hairline mirrored below with ticks pointing down.
private struct MeterScale: View {
    /// Every tick carries a number.
    private static let labelled: [Float] = [-60, -40, -20, -12, -6, 0]
    private static let majorTick: CGFloat = 4
    private static let labelHeight: CGFloat = 9
    private static let height: CGFloat = 2 * (majorTick + 0.5) + labelHeight

    var body: some View {
        HStack(spacing: Layout.spacing) {
            Color.clear.frame(width: Layout.iconWidth + Layout.spacing + Layout.labelWidth, height: 1)
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        var rules = Path()
                        // Top rule: ticks rise from the line. Bottom rule: the mirror image, ticks fall from the line.
                        let edge = Self.majorTick + 0.5
                        for (lineY, direction) in [(edge, CGFloat(-1)), (size.height - edge, CGFloat(1))] {
                            rules.move(to: CGPoint(x: 0, y: lineY))
                            rules.addLine(to: CGPoint(x: size.width, y: lineY))
                            for mark in Self.labelled {
                                // Keep the end ticks fully inside the bar's extent.
                                let x = min(max(size.width * MeterBar.fraction(mark), 0.5), size.width - 0.5)
                                rules.move(to: CGPoint(x: x, y: lineY))
                                rules.addLine(to: CGPoint(x: x, y: lineY + direction * Self.majorTick))
                            }
                        }
                        context.stroke(rules, with: .color(.secondary.opacity(0.5)), lineWidth: 1)
                    }
                    ForEach(Self.labelled, id: \.self) { mark in
                        Text(mark == 0 ? "0" : "\(Int(mark))")
                            .font(.system(size: 7).monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                            .position(x: width * MeterBar.fraction(mark), y: Self.height / 2)
                    }
                }
            }
            .frame(height: Self.height)
            Color.clear.frame(width: Layout.knobSize, height: 1)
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
