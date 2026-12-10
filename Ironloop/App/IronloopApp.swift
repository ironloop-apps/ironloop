import SwiftUI

@main
struct IronloopApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            TodayView()
                .tabItem { Label("Today", systemImage: "sun.max") }
                .accessibilityIdentifier("tab.today")
            GymView()
                .tabItem { Label("Gym", systemImage: "dumbbell") }
            MedsView()
                .tabItem { Label("Meds", systemImage: "pills") }
            DuesView()
                .tabItem { Label("Dues", systemImage: "calendar.badge.clock") }
            VaultView()
                .tabItem { Label("Vault", systemImage: "lock.shield") }
        }
    }
}
