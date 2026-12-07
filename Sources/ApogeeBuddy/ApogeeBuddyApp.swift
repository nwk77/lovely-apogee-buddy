import SwiftUI

@main
struct ApogeeBuddyApp: App {
    @StateObject private var duet = DuetController()
    @StateObject private var meters = MeterModel()
    @StateObject private var loginItem = LoginItem()
    @StateObject private var glue = GlueClient()
    @StateObject private var keys = VolumeKeys()
    @StateObject private var readout = VolumeReadout()

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(duet)
                .environmentObject(meters)
                .environmentObject(loginItem)
                .environmentObject(glue)
                .environmentObject(keys)
                .environmentObject(readout)
        } label: {
            MenuBarLabel(duet: duet, glue: glue, meters: meters, icon: meters.icon, keys: keys, readout: readout)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar icon. It is always on screen, so it also keeps the meters running while the panel is closed.
private struct MenuBarLabel: View {
    @ObservedObject var duet: DuetController
    @ObservedObject var glue: GlueClient
    let meters: MeterModel
    @ObservedObject var icon: IconMeterState
    let keys: VolumeKeys
    @ObservedObject var readout: VolumeReadout

    var body: some View {
        Image(nsImage: MenuBarIcon.image(for: iconState, leds: leds, readout: readout.text))
            .accessibilityLabel(duet.isConnected ? "\(duet.name)" : "Duet not connected")
            .onAppear {
                keys.attach(glue: glue, duet: duet)
                observeLevels()
                sync()
            }
            .onChange(of: duet.volumeDB) { _ in observeLevels() }
            .onChange(of: glue.headphone) { _ in observeLevels() }
            .onChange(of: duet.deviceID) { _ in
                observeLevels()
                sync()
            }
            .onChange(of: duet.inputChannels) { _ in sync() }
            .onChange(of: glue.status) { _ in sync() }
    }

    /// The icon meter follows SP; while SP is muted it follows HP, and it is dark when both are muted.
    private var leds: IconLEDs {
        if !duet.isMuted { return icon.sp }
        if let hp = glue.headphone, !hp.muted { return icon.hp }
        return IconLEDs()
    }

    /// Shown as muted only when both SP and HP are silent. If HP can't be read (no Glue), SP decides alone.
    private var iconState: MenuBarIcon.State {
        guard duet.isConnected else { return .disconnected }
        guard glue.status != .unavailable else { return duet.isSilent ? .muted : .normal }
        guard let hp = glue.headphone else { return .normal }
        let hpSilent = hp.muted || hp.gainDB <= GlueClient.gainRange.lowerBound
        return duet.isSilent && hpSilent ? .muted : .normal
    }

    private func observeLevels() {
        readout.observe(device: duet.deviceID, spDB: duet.volumeDB, hpDB: glue.headphone?.gainDB)
    }

    private func sync() {
        // Deferred so model changes are never published from inside a SwiftUI view update.
        DispatchQueue.main.async { LiveActivity.sync(duet: duet, glue: glue, meters: meters) }
    }
}
