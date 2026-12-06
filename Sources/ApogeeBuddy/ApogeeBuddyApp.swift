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
            Image(nsImage: MenuBarIcon.image(for: duet.iconState))
                .accessibilityLabel(duet.isConnected ? "\(duet.name)" : "Duet not connected")
        }
        .menuBarExtraStyle(.window)
    }
}
