import SwiftUI

/// Geometry of the vertical layout: equally spaced columns (IN 1, IN 2, SP, HP on a Duet), sized for four.
/// Each column, top to bottom: knob (inputs: it also shows clipping), meter, icon, name.
enum VerticalLayout {
    static let columnWidth: CGFloat = 46
    static let iconRowHeight: CGFloat = 18
    static let meterHeight: CGFloat = 112
    static let labelHeight: CGFloat = 12
    static let gap: CGFloat = 6
    /// A single input bar is as wide as the two thin output bars plus their gap.
    static let meterWidth: CGFloat = 9
    static let channelBarWidth: CGFloat = 4
    static let channelBarGap: CGFloat = 1

    static var panelWidth: CGFloat { columnWidth * 4 + 2 * Layout.panelPadding }
}

/// Why input levels are unavailable, shown under the columns.
enum InputNotice {
    case permission, unreadable
}

struct VerticalMeters: View {
    let outputs: [OutputChannel]
    let inputs: InputContext
    let inputCount: Int
    let levels: MeterLevels
    let notice: InputNotice?

    var body: some View {
        VStack(alignment: .leading, spacing: VerticalLayout.gap) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(0..<inputCount, id: \.self) { index in
                    InputColumn(
                        levels: levels, index: index, label: inputCount == 1 ? "IN" : "IN \(index + 1)", kind: inputs.kind(at: index),
                        isActive: inputs.activeInput == index, gain: inputs.gain(at: index)
                    )
                }
                ForEach(outputs) { channel in
                    OutputColumn(channel: channel, levels: levels)
                }
            }
            // Models with fewer than four columns stay centred in the panel.
            .frame(maxWidth: .infinity)
            switch notice {
            case .permission: MicrophonePermissionNotice()
            case .unreadable:
                Text("Unable to read input levels.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case nil: EmptyView()
            }
        }
    }
}

private struct InputColumn: View {
    @ObservedObject var levels: MeterLevels
    let index: Int
    /// "IN" for a single-input interface, otherwise "IN 1", "IN 2", ...
    let label: String
    let kind: GlueProtocol.InputKind?
    let isActive: Bool
    let gain: InputGainControl?

    private var reading: MeterReading {
        index < levels.snapshot.inputs.count ? levels.snapshot.inputs[index] : MeterReading()
    }

    var body: some View {
        VStack(spacing: VerticalLayout.gap) {
            // The knob slot doubles as the clip indicator: the dial turns red while the input clips. Inputs without
            // a gain control get a read-only dial.
            GainKnob(
                value: gain?.gainDB ?? 0,
                range: gain?.range ?? -64...0,
                isEnabled: gain?.canSet ?? false,
                muted: false,
                clipped: reading.clipped,
                showsValue: gain != nil,
                accessibilityLabel: "\(label) gain",
                onChange: gain?.onChange ?? { _ in }
            )
            .frame(width: Layout.knobSize, height: Layout.knobSize)
            .help(reading.clipped ? "Clipping" : "")
            .accessibilityValue(reading.clipped ? "Clipping" : "")
            MeterBar(reading: reading)
                .frame(width: VerticalLayout.meterWidth, height: VerticalLayout.meterHeight)
            // Fixed height so a taller glyph (the guitar) can't change the column's layout.
            InputIcon(kind: kind, isActive: isActive)
                .frame(width: Layout.iconWidth, height: VerticalLayout.iconRowHeight)
            Text(label)
                .font(.caption)
                .foregroundStyle(isActive ? Color.activeChannel : Color.secondary)
                .frame(height: VerticalLayout.labelHeight)
        }
        .frame(width: VerticalLayout.columnWidth)
    }
}

private struct OutputColumn: View {
    let channel: OutputChannel
    @ObservedObject var levels: MeterLevels

    /// The output hit full scale recently (pre-fader level, like the meter); a muted output shows no level.
    private var isClipping: Bool {
        guard !channel.muted, let index = channel.meterIndex else { return false }
        let clips = levels.snapshot.outputClips
        return index < clips.count && clips[index]
    }

    var body: some View {
        VStack(spacing: VerticalLayout.gap) {
            GainKnob(
                value: channel.gainDB,
                range: channel.range,
                isEnabled: channel.canSetGain,
                muted: channel.muted,
                clipped: isClipping,
                accessibilityLabel: "\(channel.label) level",
                onChange: channel.onGain
            )
            .frame(width: Layout.knobSize, height: Layout.knobSize)
            .help(isClipping ? "Clipping" : "")

            if channel.showsMeter {
                OutputColumnMeters(levels: levels, meterIndex: channel.meterIndex, muted: channel.muted)
            } else {
                Color.clear.frame(height: VerticalLayout.meterHeight)
            }

            Button(action: channel.onMute) {
                Image(systemName: channel.muted ? "speaker.slash.fill" : channel.icon)
                    .frame(width: Layout.iconWidth, height: VerticalLayout.iconRowHeight)
                    .foregroundStyle(channel.muted ? Color.red : channel.isActive ? Color.activeChannel : Color.primary)
            }
            .buttonStyle(.borderless)
            .disabled(!channel.canMute)
            .help(channel.muted ? "Unmute \(channel.label)" : "Mute \(channel.label)")
            .accessibilityLabel(channel.muted ? "Unmute \(channel.label)" : "Mute \(channel.label)")

            Text(channel.label)
                .font(.caption)
                .foregroundStyle(channel.isActive ? Color.activeChannel : Color.secondary)
                .frame(height: VerticalLayout.labelHeight)
        }
        .frame(width: VerticalLayout.columnWidth)
        .help(channel.hint ?? "")
    }
}

/// Pre-fader stereo level: left and right bars side by side, empty while the output is muted. Observes the meter stream on its own so a tick
/// re-renders just these bars.
private struct OutputColumnMeters: View {
    @ObservedObject var levels: MeterLevels
    let meterIndex: Int?
    let muted: Bool

    var body: some View {
        let outputs = levels.snapshot.outputs
        let level = muted ? nil : meterIndex.flatMap { $0 < outputs.count ? outputs[$0] : nil }
        HStack(spacing: VerticalLayout.channelBarGap) {
            MeterBar(reading: .output(level?.left)).frame(width: VerticalLayout.channelBarWidth)
            MeterBar(reading: .output(level?.right)).frame(width: VerticalLayout.channelBarWidth)
        }
        .frame(height: VerticalLayout.meterHeight)
    }
}
