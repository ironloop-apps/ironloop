import SwiftData
import SwiftUI

@main
struct IronloopApp: App {
    @UIApplicationDelegateAdaptor(ReminderDelegate.self) private var reminderDelegate
    @Environment(\.scenePhase) private var phase
    let container: ModelContainer

    init() {
        let testing = ProcessInfo.processInfo.arguments.contains("-uiTesting")
        // On CI, XCTest logs heavily from inside the app to a slowly drained terminal; the main
        // thread then blocks on the write and UI queries time out. Log to a file instead.
        if testing {
            let log = NSTemporaryDirectory() + "ironloop-uitest.log"
            freopen(log, "a", stderr)
            freopen(log, "a", stdout)
        }
        SharedFile.clear()
        // UI test runs share the simulator's defaults: always start with every section shown.
        if testing { UserDefaults.standard.removeObject(forKey: Module.hiddenKey) }
        if !testing {
            BackupManager.applyPendingRestore()
            _ = AnswerCenter.shared
            // After the restore above: a backup the system went on sending without the app.
            BackupManager.shared.resumeUpload()
        }
        container = testing ? AppStore.makeContainer(uiTesting: true) : IntentStore.container
        TapToCloseKeyboard.shared.start()
        WidgetSync.start(container: container)
        MealHealth.start(container: container)
        WeightHealth.start(container: container)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .commands { IronloopCommands() }
        .modelContainer(container)
        .onChange(of: phase) { _, now in
            if now == .background { CloudSync.shared.left() } else { CloudSync.shared.cameToFront() }
            // Re-plan reminders whenever the app comes forward, so they never run out.
            // Widgets: apply taps made while the app was away and refresh what they show.
            if now != .inactive { WidgetSync.refresh() }
            guard now == .active else { return }
            Reminders.refreshAll(context: container.mainContext)
            // Notes that never got their list: written offline, through Siri, or just before leaving.
            Task { await CaptureSorter.run(context: container.mainContext) }
            // Anything shared to the server's inbox while the app was away.
            Task { await HomeInbox.shared.refresh(context: container.mainContext) }
            // What was said offline, or just before iOS closed the app.
            Task { await SayEngine.shared.sendWaiting() }
            // Meals whose estimate never came, for the same reasons.
            Task { await MealEstimator.shared.retryWaiting(context: container.mainContext) }
            // A paid bill's next cycle needs its calendar alarm even if Dues is never opened.
            Task { await DueCalendar.sync(context: container.mainContext, ask: false) }
        }
        .backgroundTask(.appRefresh(Reminders.refreshTask)) {
            await MainActor.run {
                Reminders.refreshAll(context: IntentStore.container.mainContext)
                WidgetSync.refresh()
            }
            await DueCalendar.sync(context: IntentStore.container.mainContext, ask: false)
            await SayEngine.shared.sendWaiting()
        }
    }
}

@MainActor
enum AppStore {
    static let models: [any PersistentModel.Type] = [WorkoutSession.self, LoggedSet.self, Medication.self, DoseLog.self, DoseUndo.self, CabinetItem.self, DueItem.self, Habit.self, HabitCheck.self, HabitUndo.self, Countdown.self, EmergencyInfo.self, Goal.self, CaptureItem.self, WorkoutDay.self, DaySlot.self, CustomExercise.self, ExercisePreference.self, CaptureList.self, LabReport.self, LabResult.self, BodyReading.self, Recipe.self, Meal.self, MealProfile.self, GymWeekRecord.self]

    /// Where the records are, known without opening them. SwiftData picks the folder: the App Group's
    /// when the app is signed with one.
    static var storeURL: URL { ModelConfiguration(schema: Schema(models), cloudKitDatabase: .none).url }

    static func makeContainer(uiTesting: Bool) -> ModelContainer {
        let schema = Schema(models)
        if uiTesting {
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            do {
                let container = try ModelContainer(for: schema, configurations: config)
                SampleData.seed(container.mainContext)
                return container
            } catch {
                fatalError("Could not open the data store: \(error)")
            }
        }
        // Synced through your private iCloud database when the app is signed with an iCloud
        // container; otherwise, or if iCloud can't open the store, it stays on this device.
        func open() throws -> (ModelContainer, cloud: Bool) {
            do {
                return (try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, cloudKitDatabase: .automatic)), CloudSync.isAvailable)
            } catch {
                return (try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, cloudKitDatabase: .none)), false)
            }
        }
        // Without a database an empty one would be made. With it back, the app opens, and the rest goes on at the next launch.
        if BackupManager.puttingBack, !BackupManager.putOldDataBack(), !BackupManager.databaseIsBack { fatalError("Could not put the old data back") }
        let container: ModelContainer, cloud: Bool
        do {
            (container, cloud) = try open()
        } catch {
            // A backup this version can't read: this phone's own data comes back.
            guard BackupManager.putOldDataBack(), let old = try? open() else { fatalError("Could not open the data store: \(error)") }
            (container, cloud) = old
        }
        BackupManager.databaseOpened()
        let context = container.mainContext
        // With iCloud, a new device waits for your own plan to arrive (CloudSync seeds after
        // the first import if there's still none); without it, the starter plan goes in now.
        // The same for the Capture lists, so one you deleted doesn't come back with a new device;
        // opening Capture before that makes them.
        if !cloud {
            GymSeed.seedPlanIfNeeded(context)
            CaptureLists.seedIfNeeded(context)
        }
        CloudSync.shared.start(container, mirrors: cloud)
        return container
    }
}

struct RootView: View {
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var backup = BackupManager.shared

    var body: some View {
        Group {
            if ProcessInfo.processInfo.arguments.contains("-widgetGallery") {
                WidgetGallery()
            } else if Hardware.isPad || ProcessInfo.processInfo.isiOSAppOnMac {
                // By device, not by width: narrowing the window would otherwise swap the whole screen
                // and lose what is open in it. The sidebar folds itself away in a narrow window.
                SplitHomeView()
            } else {
                HomeView()
            }
        }
        .modifier(GymRegistry())
        .overlay { if backup.restoreReady { RestoreReadyView() } }
        // Widget taps and links: ironloop://open/<section>, ironloop://capture.
        .onOpenURL { DeepLink.handle($0) }
        .onChange(of: phase) { _, new in
            if new == .background { BackupManager.shared.backUpIfDue() }
        }
    }
}

/// Covers everything once a restore is ready: whatever is entered now would be replaced by it.
private struct RestoreReadyView: View {
    @ObservedObject private var backup = BackupManager.shared
    @State private var confirmCancel = false

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "arrow.clockwise.circle.fill").font(.system(size: 64)).foregroundStyle(.tint)
            Text("One more step").font(.title.bold())
            Text(SyncLogic.restoreReadyMessage(
                syncAvailable: CloudSync.isAvailable,
                dateText: backup.restoreDate?.formatted(date: .long, time: .shortened)
            ))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                // The restore goes in before the records are opened, so only a fresh start will do.
                exit(0)
            } label: {
                Text("Close Ironloop").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("restore.close")
            Button("Cancel the restore", role: .destructive) { confirmCancel = true }
                .frame(minHeight: 44)
                .confirmationDialog("Cancel the restore?", isPresented: $confirmCancel, titleVisibility: .visible) {
                    Button("Cancel the restore", role: .destructive) { backup.cancelRestore() }
                    Button("Keep it", role: .cancel) {}
                } message: {
                    Text("This \(Hardware.deviceWord) keeps the data it has now. The backup on your server stays.")
                }
            if let message = backup.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        }
        .padding(28)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
        .accessibilityAddTraits(.isModal)
    }
}

/// Mirrors your own exercises and weight steps into `ExerciseLibrary` so lookups by id see them.
struct GymRegistry: ViewModifier {
    @Query private var custom: [CustomExercise]
    @Query private var prefs: [ExercisePreference]

    func body(content: Content) -> some View {
        content
            .onAppear(perform: sync)
            .onChange(of: custom.map { [$0.id, $0.name, $0.categoryRaw, $0.measureRaw, $0.equipment, $0.notes, "\($0.photo?.count ?? 0)"] }) { sync() }
            .onChange(of: prefs.map { "\($0.exerciseID)=\($0.increment)" }) { sync() }
    }

    private func sync() {
        ExerciseLibrary.custom = Dictionary(custom.map { ($0.id, $0.exercise) }, uniquingKeysWith: { a, _ in a })
        ExerciseLibrary.customPhotos = Dictionary(custom.compactMap { c in c.photo.map { (c.id, $0) } }, uniquingKeysWith: { a, _ in a })
        ExerciseLibrary.incrementOverrides = Dictionary(prefs.map { ($0.exerciseID, $0.increment) }, uniquingKeysWith: { _, b in b })
    }
}
