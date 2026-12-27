import SwiftUI

@main
struct ApogeeBuddyApp: App {
    @StateObject private var device = DeviceController()
    @StateObject private var meters = MeterModel()
    @StateObject private var loginItem = LoginItem()
    @StateObject private var glue = GlueClient()
    @StateObject private var keys = VolumeKeys()
    @StateObject private var readout = VolumeReadout()
    @StateObject private var recovery = GlueRecovery()
    @StateObject private var limits = OutputLimits()

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(device)
                .environmentObject(meters)
                .environmentObject(loginItem)
                .environmentObject(glue)
                .environmentObject(keys)
                .environmentObject(readout)
                .environmentObject(recovery)
                .environmentObject(limits)
        } label: {
            MenuBarLabel(
                device: device, glue: glue, meters: meters, icon: meters.icon, keys: keys, readout: readout,
                recovery: recovery, limits: limits)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar icon. It is always on screen, so it also keeps the meters running while the panel is closed.
private struct MenuBarLabel: View {
    @ObservedObject var device: DeviceController
    @ObservedObject var glue: GlueClient
    let meters: MeterModel
    @ObservedObject var icon: IconMeterState
    let keys: VolumeKeys
    @ObservedObject var readout: VolumeReadout
    let recovery: GlueRecovery
    let limits: OutputLimits

    var body: some View {
        Image(nsImage: MenuBarIcon.image(for: iconState, model: device.displayModel, leds: leds, readout: readout.text, ring: ring))
            .accessibilityLabel(device.isConnected ? "\(device.name)" : "Apogee interface not connected")
            .onAppear {
                keys.attach(glue: glue, device: device)
                recovery.attach(device: device, glue: glue)
                limits.attach(device: device, glue: glue)
                observeLevels()
                sync()
            }
            .onChange(of: device.volumeDB) { _ in observeLevels() }
            .onChange(of: glue.headphone) { _ in observeLevels() }
            .onChange(of: device.deviceID) { _ in
                observeLevels()
                sync()
            }
            .onChange(of: device.inputChannels) { _ in sync() }
            .onChange(of: glue.status) { _ in sync() }
    }

    /// The icon meter follows SP; while SP is muted it follows HP, and it is dark when both are muted.
    /// Models without Glue have no output levels, so their icon meter stays dark.
    private var leds: IconLEDs {
        if !device.isMuted { return icon.sp }
        if let hp = glue.headphone, !hp.muted { return icon.hp }
        return IconLEDs()
    }

    /// The ring's dot shows SP's volume, or HP's after HP was the last one changed. JAM Plus has a single output.
    private var ring: MenuBarIcon.Ring? {
        guard device.isConnected else { return nil }
        if readout.lastChannel == .headphone, device.model?.usesGlue == true, let hp = glue.headphone {
            return MenuBarIcon.Ring(db: hp.gainDB, range: GlueClient.gainRange, muted: hp.muted)
        }
        return MenuBarIcon.Ring(
            db: Double(device.volumeDB),
            range: Double(device.volumeRangeDB.lowerBound)...Double(device.volumeRangeDB.upperBound),
            muted: device.isMuted)
    }

    /// Shown as muted only when both SP and HP are silent. If HP can't be read (no Glue), SP decides alone.
    private var iconState: MenuBarIcon.State {
        guard device.isConnected else { return .disconnected }
        guard device.model?.usesGlue == true, glue.status != .unavailable else { return device.isSilent ? .muted : .normal }
        guard let hp = glue.headphone else { return .normal }
        let hpSilent = hp.muted || hp.gainDB <= GlueClient.gainRange.lowerBound
        return device.isSilent && hpSilent ? .muted : .normal
    }

    private func observeLevels() {
        readout.observe(device: device.deviceID, spDB: device.volumeDB, hpDB: glue.headphone?.gainDB)
    }

    private func sync() {
        // Deferred so model changes are never published from inside a SwiftUI view update.
        DispatchQueue.main.async { LiveActivity.sync(device: device, glue: glue, meters: meters) }
    }
}
