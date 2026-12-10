import SwiftUI

/// Geometry of the vertical layout: equally spaced columns (IN 1, IN 2, SP, HP on a Duet), sized for four.
/// Each column, top to bottom: the track (meter bars and the fader thumb), icon, name.
enum VerticalLayout {
    static let columnWidth: CGFloat = 46
    static let iconRowHeight: CGFloat = 18
    static let labelHeight: CGFloat = 12
    /// Slightly open letter spacing for the column names, like the print on a hardware panel.
    static let labelTracking: CGFloat = 0.3
    static let gap: CGFloat = 6
    /// A single input bar is as wide as the two thin output bars plus their gap.
    static let meterWidth: CGFloat = 9
    static let channelBarWidth: CGFloat = 4
    static let channelBarGap: CGFloat = 1

    static let trackWidth: CGFloat = 28
    static let trackHeight: CGFloat = 140
    static let thumbDiameter: CGFloat = 24
    static let thumbBottomInset: CGFloat = 4
    /// Room above the thumb's travel for the clip tick.
    static let thumbTopInset: CGFloat = 12
    static let barsTopInset: CGFloat = 12
    static let barsBottomInset: CGFloat = 7
    /// The hairline between the input and output columns.
    static let groupDividerHeight: CGFloat = 96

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
                if inputCount > 0, !outputs.isEmpty {
                    // Zero width, so the columns keep their spacing and the panel its width.
                    Rectangle()
                        .fill(Color.primary.opacity(0.12))
                        .frame(width: 1, height: VerticalLayout.groupDividerHeight)
                        .padding(.top, (VerticalLayout.trackHeight - VerticalLayout.groupDividerHeight) / 2)
                        .frame(width: 0)
                        .accessibilityHidden(true)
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

/// What a fader thumb needs; nil on a channel without a gain control.
struct FaderSpec {
    let value: Double
    let range: ClosedRange<Double>
    let isEnabled: Bool
    let muted: Bool
    let label: String
    let onChange: (Double) -> Void
}

/// A translucent capsule holding the meter bars, a small clip tick at its top end and, over the bars, the fader
/// thumb. The tick lights red while the channel clips.
private struct ChannelTrack<Bars: View>: View {
    let clipped: Bool
    let fader: FaderSpec?
    @ViewBuilder let bars: Bars

    var body: some View {
        ZStack(alignment: .top) {
            // Fill only: a hairline stroke around the rounded ends renders stray lines across them. Slightly darker
            // at the top with a soft inner shadow, so the track reads as a groove.
            RoundedRectangle(cornerRadius: VerticalLayout.trackWidth / 2).fill(
                LinearGradient(colors: [Color.primary.opacity(0.12), Color.primary.opacity(0.07)],
                               startPoint: .top, endPoint: .bottom)
                    .shadow(.inner(color: .black.opacity(0.18), radius: 1.5, y: 1))
            )
            bars
                .padding(.top, VerticalLayout.barsTopInset)
                .padding(.bottom, VerticalLayout.barsBottomInset)
            Capsule()
                .fill(clipped ? Color.red : Color.primary.opacity(0.2))
                .frame(width: VerticalLayout.meterWidth, height: 3)
                .padding(.top, 4)
            if let fader {
                GainFader(
                    value: fader.value, range: fader.range, isEnabled: fader.isEnabled, muted: fader.muted,
                    accessibilityLabel: fader.label, onChange: fader.onChange
                )
            }
        }
        .frame(width: VerticalLayout.trackWidth, height: VerticalLayout.trackHeight)
        .help(clipped ? "Clipping" : "")
        .accessibilityValue(clipped ? "Clipping" : "")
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
            // No thumb where the input has no gain control (line level, or unknown).
            ChannelTrack(
                clipped: reading.clipped,
                fader: gain.map {
                    FaderSpec(value: $0.gainDB, range: $0.range, isEnabled: $0.canSet, muted: false,
                              label: "\(label) gain", onChange: $0.onChange)
                }
            ) {
                MeterBar(reading: reading, drawsBackground: false)
                    .frame(width: VerticalLayout.meterWidth)
            }
            // Fixed height so a taller glyph (the guitar) can't change the column's layout.
            InputIcon(kind: kind, isActive: isActive)
                .frame(width: Layout.iconWidth, height: VerticalLayout.iconRowHeight)
            Text(label)
                .font(.caption.weight(.medium))
                .tracking(VerticalLayout.labelTracking)
                .foregroundStyle(isActive ? Color.activeChannel : Color.secondary)
                .frame(height: VerticalLayout.labelHeight)
        }
        .frame(width: VerticalLayout.columnWidth)
    }
}

/// The output's own icon; muted, it turns red and gets a diagonal slash across it (like the menu bar icon), with a
/// gap cut around the slash so it stays legible over the glyph.
private struct OutputIcon: View {
    let name: String
    let muted: Bool
    let tint: Color

    private struct Slash: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: rect.minX + 1, y: rect.minY + 1))
            path.addLine(to: CGPoint(x: rect.maxX - 1, y: rect.maxY - 1))
            return path
        }
    }

    var body: some View {
        if muted {
            ZStack {
                Image(systemName: name)
                    .foregroundStyle(Color.red)
                    .mask {
                        ZStack {
                            Color.white
                            Slash().stroke(Color.black, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                    }
                Slash().stroke(Color.red, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }
        } else {
            Image(systemName: name).foregroundStyle(tint)
        }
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
            ChannelTrack(
                clipped: isClipping,
                fader: FaderSpec(
                    value: channel.gainDB, range: channel.range, isEnabled: channel.canSetGain, muted: channel.muted,
                    label: "\(channel.label) level", onChange: channel.onGain
                )
            ) {
                if channel.showsMeter {
                    OutputColumnMeters(levels: levels, meterIndex: channel.meterIndex, muted: channel.muted)
                }
            }

            Button(action: channel.onMute) {
                OutputIcon(name: channel.icon, muted: channel.muted,
                           tint: channel.isActive ? Color.activeChannel : Color.primary)
                    .frame(width: Layout.iconWidth, height: VerticalLayout.iconRowHeight)
            }
            .buttonStyle(.borderless)
            .disabled(!channel.canMute)
            .help(channel.muted ? "Unmute \(channel.label)" : "Mute \(channel.label)")
            .accessibilityLabel(channel.muted ? "Unmute \(channel.label)" : "Mute \(channel.label)")

            Text(channel.label)
                .font(.caption.weight(.medium))
                .tracking(VerticalLayout.labelTracking)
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
            MeterBar(reading: .output(level?.left), drawsBackground: false).frame(width: VerticalLayout.channelBarWidth)
            MeterBar(reading: .output(level?.right), drawsBackground: false).frame(width: VerticalLayout.channelBarWidth)
        }
    }
}
