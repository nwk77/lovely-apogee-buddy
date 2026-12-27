import Combine
import Foundation

/// A maximum volume per output, set by dragging the marker beside a fader and kept per interface model.
/// Software cannot stop the hardware knob from moving, so a level above the limit is pulled back as soon as it
/// is reported: the limit protects against slips, it is not a hardware guarantee.
@MainActor
final class OutputLimits: ObservableObject {
    enum Channel: String {
        case main, headphone
    }

    /// A reading this far above the limit still counts as at the limit (the device rounds its steps).
    nonisolated static let tolerance = 0.5
    /// The limit can't be dragged lower than this far above the bottom of the range, so it never mutes an output.
    nonisolated static let floorMargin = 4.0

    @Published private(set) var values: [String: Double]
    private let defaults: UserDefaults
    private static let defaultsKey = "outputLimits"
    private var cancellables: Set<AnyCancellable> = []
    private weak var device: DeviceController?
    private weak var glue: GlueClient?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        values = (defaults.dictionary(forKey: Self.defaultsKey) as? [String: Double]) ?? [:]
    }

    nonisolated static func key(_ model: DeviceModel, _ channel: Channel) -> String {
        "\(model.rawValue).\(channel.rawValue)"
    }

    /// `value` held at or below `limit`; a nil limit leaves it alone.
    nonisolated static func clamp(_ value: Double, limit: Double?) -> Double {
        guard let limit else { return value }
        return min(value, limit)
    }

    nonisolated static func exceeds(_ value: Double, limit: Double?) -> Bool {
        guard let limit else { return false }
        return value > limit + tolerance
    }

    func limit(_ model: DeviceModel, _ channel: Channel) -> Double? {
        values[Self.key(model, channel)]
    }

    /// nil removes the limit.
    func set(_ db: Double?, model: DeviceModel, channel: Channel) {
        var next = values
        if let db, db.isFinite { next[Self.key(model, channel)] = db.rounded() } else { next.removeValue(forKey: Self.key(model, channel)) }
        guard next != values else { return }
        values = next
        defaults.set(next, forKey: Self.defaultsKey)
        apply(model: device?.model)
    }

    /// Hands the limits of the connected model to the controllers that enforce them, and keeps doing so when the
    /// connected interface changes.
    func attach(device: DeviceController, glue: GlueClient) {
        guard self.device == nil else { return }
        self.device = device
        self.glue = glue
        device.$model
            .sink { [weak self] model in self?.apply(model: model) }
            .store(in: &cancellables)
        apply(model: device.model)
    }

    private func apply(model: DeviceModel?) {
        device?.volumeLimitDB = model.flatMap { limit($0, .main) }.map(Float.init)
        glue?.headphoneLimitDB = model.flatMap { limit($0, .headphone) }
    }
}
