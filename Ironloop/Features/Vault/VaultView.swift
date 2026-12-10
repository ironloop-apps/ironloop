import SwiftUI

struct VaultView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Vault", systemImage: "hammer", description: Text("Documents, locked to you"))
                .navigationTitle("Vault")
        }
    }
}
