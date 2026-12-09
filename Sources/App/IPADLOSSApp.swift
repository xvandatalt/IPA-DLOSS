import SwiftUI

@main
struct IPADLOSSApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(appState)
                .environmentObject(appState.downloadManager)
                .environmentObject(appState.installService)
                .preferredColorScheme(appState.appearance.colorScheme)
        }
    }
}
