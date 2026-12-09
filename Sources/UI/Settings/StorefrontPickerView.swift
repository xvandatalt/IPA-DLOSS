import SwiftUI

struct StorefrontPickerView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var searchText: String = ""

    private var filtered: [Storefront] {
        StorefrontCatalog.filter(query: searchText)
    }

    var body: some View {
        List(filtered) { storefront in
            Button {
                appState.setStorefront(storefront)
                dismiss()
            } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text(storefront.name)
                            .foregroundColor(.primary)
                        Text("\(storefront.countryCode) • \(storefront.id)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if appState.selectedStorefront.id == storefront.id {
                        Image(systemName: "checkmark")
                            .foregroundColor(.accentColor)
                    }
                }
            }
        }
        .navigationTitle(L10n.tr("settings.storefront"))
        .searchable(text: $searchText, prompt: "Country, code, or Storefront ID")
    }
}
