import AppKit
import SwiftUI

struct PanelView: View {
    @EnvironmentObject private var duet: DuetController
    @EnvironmentObject private var meters: MeterModel
    @EnvironmentObject private var loginItem: LoginItem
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
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            }
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 300)
        .background(WindowVisibilityObserver { isVisible = $0 })
        .onChange(of: isVisible) { visible in
            if visible {
                duet.reloadValues()
                loginItem.refresh()
            }
            syncMeters()
        }
        .onChange(of: duet.deviceID) { _ in syncMeters() }
        .onChange(of: duet.inputChannels) { _ in syncMeters() }
        .onAppear { syncMeters() }
    }

    private func syncMeters() {
        meters.update(device: duet.deviceID, channelCount: duet.inputChannels, visible: isVisible)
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
            SectionLabel("Output")
            HStack(spacing: 8) {
                Button(action: duet.toggleMute) {
                    Image(systemName: duet.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .frame(width: 20)
                        .foregroundStyle(duet.isMuted ? Color.red : Color.primary)
                }
                .buttonStyle(.borderless)
                .disabled(!duet.canMute)
                .help(duet.isMuted ? "Unmute" : "Mute")

                Slider(value: Binding(
                    get: { Double(duet.volume) },
                    set: { duet.setVolume(Float($0)) }
                ), in: 0...1)
                .controlSize(.small)
                .disabled(!duet.canSetVolume)

                Text(duet.isMuted ? "Muted" : String(format: "%.1f dB", duet.volumeDB))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 58, alignment: .trailing)
            }
        }
    }

    @ViewBuilder
    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel("Input Levels")
            switch meters.access {
            case .denied:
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
            default:
                if meters.failed {
                    Text("Unable to read input levels.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(meters.channels.enumerated()), id: \.offset) { index, reading in
                    MeterRow(label: "In \(index + 1)", reading: reading)
                }
                MeterScale()
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Launch at Login", isOn: Binding(
                get: { loginItem.isEnabled },
                set: { loginItem.set($0) }
            ))
            .toggleStyle(.checkbox)
            if loginItem.needsApproval {
                Button("Approve in Login Items Settings…", action: loginItem.openSettings)
                    .buttonStyle(.link)
                    .font(.caption)
            }
            if let error = loginItem.lastError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Quit Apogee Buddy") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
                    .controlSize(.small)
            }
        }
    }

    private static func formatRate(_ rate: Double) -> String {
        let khz = rate / 1000
        return khz.rounded() == khz ? "\(Int(khz)) kHz" : String(format: "%.1f kHz", khz)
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

private struct MeterRow: View {
    let label: String
    let reading: MeterReading

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .leading)
            MeterBar(reading: reading)
                .frame(height: 8)
            Circle()
                .fill(reading.clipped ? Color.red : Color.secondary.opacity(0.25))
                .frame(width: 8, height: 8)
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
    private let marks: [Float] = [-60, -40, -20, -12, -6, 0]

    var body: some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: 28, height: 1)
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
            Color.clear.frame(width: 8, height: 1)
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
