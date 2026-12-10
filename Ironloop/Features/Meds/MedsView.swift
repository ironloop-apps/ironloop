import SwiftUI

struct MedsView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Meds", systemImage: "hammer", description: Text("Doses, reminders and refills"))
                .navigationTitle("Meds")
        }
    }
}
