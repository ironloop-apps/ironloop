import SwiftUI

struct TodayView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Today", systemImage: "hammer", description: Text("Your day at a glance"))
                .navigationTitle("Today")
        }
    }
}
