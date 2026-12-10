import SwiftData
import SwiftUI

@main
struct IronloopApp: App {
    let container: ModelContainer

    init() {
        let testing = ProcessInfo.processInfo.arguments.contains("-uiTesting")
        if !testing { BackupManager.applyPendingRestore() }
        container = testing ? AppStore.makeContainer(uiTesting: true) : IntentStore.container
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(container)
    }
}

@MainActor
enum AppStore {
    static let models: [any PersistentModel.Type] = [WorkoutSession.self, LoggedSet.self, Medication.self, DoseLog.self, CabinetItem.self, DueItem.self, Habit.self, HabitCheck.self, Countdown.self, EmergencyInfo.self, Goal.self, CaptureItem.self]

    static func makeContainer(uiTesting: Bool) -> ModelContainer {
        let schema = Schema(models)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: uiTesting)
        do {
            let container = try ModelContainer(for: schema, configurations: config)
            if uiTesting { SampleData.seed(container.mainContext) }
            return container
        } catch {
            fatalError("Could not open the data store: \(error)")
        }
    }
}

struct RootView: View {
    var body: some View {
        HomeView()
    }
}
