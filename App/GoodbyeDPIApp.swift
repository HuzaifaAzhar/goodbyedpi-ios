import SwiftUI

@main
struct GoodbyeDPIApp: App {
    @StateObject private var tunnel = TunnelController()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(tunnel)
                .tint(Theme.pine)
        }
    }
}
