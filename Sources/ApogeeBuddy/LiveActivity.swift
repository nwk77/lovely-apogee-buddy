import Foundation

/// Keeps the Glue connection and the meters running whenever the Duet is connected, so the menu bar icon
/// can show the SP level even while the panel is closed.
@MainActor
enum LiveActivity {
    static func sync(duet: DuetController, glue: GlueClient, meters: MeterModel) {
        glue.onMeterLevels = { [weak meters] in meters?.ingestGlue($0) }
        glue.setActive(duet.isConnected)
        meters.update(device: duet.deviceID, channelCount: duet.inputChannels, glue: glue.status)
    }
}
