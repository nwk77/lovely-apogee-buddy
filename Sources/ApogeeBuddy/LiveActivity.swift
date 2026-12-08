import Foundation

/// Keeps the meters (and, for Glue models, the Glue connection) running whenever the interface is connected,
/// so the menu bar icon can show the SP level even while the panel is closed.
@MainActor
enum LiveActivity {
    static func sync(device: DeviceController, glue: GlueClient, meters: MeterModel) {
        glue.onMeterLevels = { [weak meters] in meters?.ingestGlue($0) }
        let usesGlue = device.model?.usesGlue ?? false
        glue.setActive(device.isConnected && usesGlue)
        // Without Glue, meters take the same input-stream path as when Glue is unavailable, and the output is
        // metered by tapping what apps play to the device.
        meters.update(
            device: device.deviceID, channelCount: device.inputChannels,
            glue: usesGlue ? glue.status : .unavailable,
            outputTapUID: usesGlue ? nil : device.deviceUID
        )
    }
}
