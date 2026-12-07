import SwiftUI

@main
struct ApogeeBuddyApp: App {
    @StateObject private var duet = DuetController()
    @StateObject private var meters = MeterModel()
    @StateObject private var loginItem = LoginItem()
    @StateObject private var glue = GlueClient()

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(duet)
                .environmentObject(meters)
                .environmentObject(loginItem)
                .environmentObject(glue)
        } label: {
            MenuBarLabel(duet: duet, glue: glue, meters: meters, icon: meters.icon)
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

    var body: some View {
        Image(nsImage: MenuBarIcon.image(for: duet.iconState, leds: icon.leds))
            .accessibilityLabel(duet.isConnected ? "\(duet.name)" : "Duet not connected")
            .onAppear(perform: sync)
            .onChange(of: duet.deviceID) { _ in sync() }
            .onChange(of: duet.inputChannels) { _ in sync() }
            .onChange(of: glue.status) { _ in sync() }
    }

    private func sync() {
        // Deferred so model changes are never published from inside a SwiftUI view update.
        DispatchQueue.main.async { LiveActivity.sync(duet: duet, glue: glue, meters: meters) }
    }
}
