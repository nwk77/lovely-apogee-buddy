import SwiftUI

@main
struct ApogeeBuddyApp: App {
    @StateObject private var duet = DuetController()
    @StateObject private var meters = MeterModel()
    @StateObject private var loginItem = LoginItem()

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environmentObject(duet)
                .environmentObject(meters)
                .environmentObject(loginItem)
        } label: {
            Image(systemName: duet.statusSymbol)
                .accessibilityLabel(duet.isConnected ? "\(duet.name) volume" : "Duet not connected")
        }
        .menuBarExtraStyle(.window)
    }
}
