import SwiftUI

struct DuesView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Dues", systemImage: "hammer", description: Text("Bills, renewals and warranties"))
                .navigationTitle("Dues")
        }
    }
}
