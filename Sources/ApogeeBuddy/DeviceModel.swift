import Foundation

/// The Apogee interface families the app knows how to drive, and what each one offers.
enum DeviceModel: String, Equatable {
    case duet
    /// Class-compliant USB interface that ApogeeGlue doesn't know, so everything goes through Core Audio.
    case jamPlus

    /// Returns nil for anything that isn't a supported Apogee interface.
    static func match(manufacturer: String, name: String, modelUID: String) -> DeviceModel? {
        guard manufacturer.localizedCaseInsensitiveContains("Apogee") else { return nil }
        if name.localizedCaseInsensitiveContains("Duet") { return .duet }
        // The model UID carries "vendor:product" (0C60:0028), which survives a renamed device.
        if name.localizedCaseInsensitiveContains("JAM Plus") || modelUID.localizedCaseInsensitiveContains(":0C60:0028") {
            return .jamPlus
        }
        return nil
    }

    var fallbackName: String {
        switch self {
        case .duet: "Duet"
        case .jamPlus: "JAM Plus"
        }
    }

    /// Headphone control, output meters, input types and meters come from ApogeeGlue (Apogee Control 2).
    var usesGlue: Bool { self == .duet }

    /// The input gain is a Core Audio control rather than something Glue provides.
    var hasCoreAudioInputGain: Bool { self == .jamPlus }

    var outputLabel: String {
        switch self {
        case .duet: "SP"
        case .jamPlus: "OUT"
        }
    }

    var outputIcon: String {
        switch self {
        case .duet: "hifispeaker"
        case .jamPlus: "speaker.wave.2"
        }
    }

    /// Analog level of each input when Glue can't report it.
    var fixedInputKinds: [GlueProtocol.InputKind] {
        switch self {
        case .duet: []
        case .jamPlus: [.instrument]
        }
    }

    /// Template image in the app bundle for the panel header; the SF Symbol is the fallback.
    var headerImage: String {
        switch self {
        case .duet: "Duet3Icon"
        case .jamPlus: "JamPlusIcon"
        }
    }

    var headerSymbol: String {
        switch self {
        case .duet: "hifispeaker.fill"
        case .jamPlus: "guitars.fill"
        }
    }
}
