import SwiftUI

struct GymView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Gym", systemImage: "hammer", description: Text("Workouts, form guides and progress"))
                .navigationTitle("Gym")
        }
    }
}
