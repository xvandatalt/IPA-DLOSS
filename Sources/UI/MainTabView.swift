import SwiftUI

struct MainTabView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var downloadManager: IPADownloadManager

    var body: some View {
        ZStack {
            TabView {
                SearchView()
                    .tabItem {
                        Label(L10n.tr("tab.search"), systemImage: "magnifyingglass")
                    }

                DownloadsView()
                    .tabItem {
                        Label(L10n.tr("tab.downloads"), systemImage: "arrow.down.circle")
                    }
                    .badge(downloadManager.activeDownloads.count)

                AccountsView()
                    .tabItem {
                        Label(L10n.tr("tab.accounts"), systemImage: "person.crop.circle")
                    }

                SettingsView()
                    .tabItem {
                        Label(L10n.tr("tab.settings"), systemImage: "gearshape")
                    }
            }

            ToastOverlay(message: appState.toastMessage)
        }
        .alert(
            L10n.tr("common.error"),
            isPresented: Binding(
                get: { appState.errorMessage != nil },
                set: { if !$0 { appState.errorMessage = nil } }
            )
        ) {
            Button(L10n.tr("common.ok"), role: .cancel) {
                appState.errorMessage = nil
            }
        } message: {
            Text(appState.errorMessage ?? "")
        }
    }
}
