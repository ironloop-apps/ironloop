import SwiftData
import LocalAuthentication
import SwiftUI

private enum SettingsRoute: Hashable { case tiles }

struct SettingsView: View {
    @ObservedObject private var backup = BackupManager.shared
    @State private var url = ServerConfig.url?.absoluteString ?? ""
    @State private var token = ServerConfig.token ?? ""
    @State private var showCode = false
    @State private var restoreCode = ""
    @State private var confirmRestore = false
    @State private var confirmCancelRestore = false
    /// When the backup on the server was made, asked for just before restoring it.
    @State private var backupMade: Date?
    @State private var asking = false
    @State private var testResult: String?
    @State private var testing = false
    @State private var confirmReplace = false
    @AppStorage(Module.hiddenKey) private var hiddenRaw = ""
    @AppStorage(DeviceSettings.remindersKey) private var remindersHere = DeviceSettings.defaultRemindersHere
    @ObservedObject private var sync = CloudSync.shared
    @AppStorage(HealthWorkouts.enabledKey) private var saveToHealth = false
    @AppStorage(MealHealth.enabledKey) private var saveMealsToHealth = false
    @AppStorage(WeightUnit.key) private var weightUnit = WeightUnit.lb.rawValue
    @AppStorage(WeightHealth.enabledKey) private var syncWeight = false
    @State private var healthNote: String?
    @State private var addingToHealth = false
    @Environment(\.modelContext) private var context

    private var shownSummary: String {
        let hidden = Module.hidden(hiddenRaw).intersection(Module.live).count
        return hidden == 0 ? "All sections" : "\(Module.live.count - hidden) of \(Module.live.count) shown"
    }

    /// A switch is on, but Health no longer allows it (or, after a restore, not yet).
    private var healthOff: Bool {
        (saveToHealth && !HealthWorkouts.isOn) || (!Hardware.isPad && ((saveMealsToHealth && !MealHealth.isOn) || (syncWeight && !WeightHealth.isOn)))
    }

    private func askHealthAgain() async {
        healthNote = nil
        var problem: String?
        if saveToHealth, !HealthWorkouts.isOn { problem = await HealthWorkouts.turnOn() }
        if !Hardware.isPad, saveMealsToHealth, !MealHealth.isOn { problem = await MealHealth.turnOn() ?? problem }
        if !Hardware.isPad, syncWeight, !WeightHealth.isOn { problem = await WeightHealth.turnOn() ?? problem }
        healthNote = problem ?? "Apple Health is on again."
        guard problem == nil else { return }
        _ = await MealHealth.sync()
        _ = await WeightHealth.sync()
    }

    var body: some View {
        // Read again on coming back from the Health app.
        let _ = DayClock.shared.now
        Form {
            Section {
                NavigationLink(value: SettingsRoute.tiles) {
                    LabeledContent("Home screen", value: shownSummary)
                }
                .accessibilityIdentifier("settings.tiles")
            }

            Section {
                LabeledContent("iCloud sync") {
                    if CloudSync.isAvailable, sync.lastError == nil, let last = sync.lastSynced {
                        Text("Synced \(last, format: .relative(presentation: .named))")
                    } else {
                        Text(sync.status)
                    }
                }
                if let error = sync.lastError {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                }
                Toggle("Reminders on this device", isOn: $remindersHere)
                    .accessibilityIdentifier("settings.remindersHere")
                    .onChange(of: remindersHere) {
                        // Turned off once more: Meds and Capture say so again.
                        UserDefaults.standard.removeObject(forKey: DeviceSettings.remindersNoteKey)
                        Reminders.refreshAll(context: context)
                        Task { await DueCalendar.sync(context: context, ask: false) }
                    }
                if remindersHere {
                    WeekReminderRows()
                    PermissionNote(kind: .notifications, plain: true)
                    if (try? context.fetchCount(FetchDescriptor<DueItem>())) ?? 0 > 0 {
                        PermissionNote(kind: .calendar, plain: true) { await DueCalendar.sync(context: context) }
                    }
                }
            } header: {
                Text("This device")
            } footer: {
                Text(SyncLogic.settingsDeviceFooter(syncAvailable: CloudSync.isAvailable, remindersHere: remindersHere))
            }

            Section {
                Picker("Weights in", selection: $weightUnit) {
                    ForEach(WeightUnit.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.weightUnit")
            } header: {
                Text("Gym")
            } footer: {
                Text(weightUnit == WeightUnit.lb.rawValue
                     ? "Weights go up 5 lb at a time. Your log is kept as is; switching only changes how it's shown."
                     : "Weights go up by each exercise's step, set in Exercises. Your log is kept as is; switching only changes how it's shown.")
            }

            Section {
                Toggle("Save workouts to Apple Health", isOn: $saveToHealth)
                    .accessibilityIdentifier("settings.health")
                    .onChange(of: saveToHealth) { _, on in
                        // Turning it back off after a failure keeps the note on screen.
                        guard on else { return }
                        healthNote = nil
                        Task {
                            healthNote = await HealthWorkouts.turnOn()
                            if healthNote != nil { saveToHealth = false; return }
                            await addEarlierToHealth()
                        }
                    }
                if saveToHealth {
                    Button("Add earlier workouts") {
                        Task {
                            // Also asks to read back Ironloop's own workouts, if not asked before.
                            if let problem = await HealthWorkouts.turnOn() { healthNote = problem; return }
                            await addEarlierToHealth()
                        }
                    }
                    .disabled(addingToHealth)
                    .accessibilityIdentifier("settings.healthEarlier")
                }
                Toggle("Save meals to Apple Health", isOn: $saveMealsToHealth)
                    .accessibilityIdentifier("settings.healthMeals")
                    .onChange(of: saveMealsToHealth) { _, on in
                        guard on else { return }
                        healthNote = nil
                        Task {
                            healthNote = await MealHealth.turnOn()
                            if healthNote != nil { saveMealsToHealth = false; return }
                            let n = await MealHealth.sync()
                            healthNote = n == 0 ? "Meals you eat from now on go to Health." : "Added \(n) meal\(n == 1 ? "" : "s") to Health."
                        }
                    }
                Toggle("Sync weight with Apple Health", isOn: $syncWeight)
                    .accessibilityIdentifier("settings.healthWeight")
                    .onChange(of: syncWeight) { _, on in
                        guard on else { return }
                        healthNote = nil
                        Task {
                            healthNote = await WeightHealth.turnOn()
                            if healthNote != nil { syncWeight = false; return }
                            let n = await WeightHealth.sync()
                            healthNote = n.added + n.sent == 0 ? "New weights sync from now on."
                                : "Added \(n.added) from Health to Body, sent \(n.sent) from Body to Health."
                        }
                    }
                if healthOff {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Apple Health isn't letting Ironloop save, so nothing is added there.").font(.subheadline)
                        Button("Allow again") { Task { await askHealthAgain() } }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.borderless)
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("settings.healthOff")
                }
                if let healthNote {
                    Text(healthNote).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Apple Health")
            } footer: {
                Text("Each finished gym workout appears in Health and Fitness as strength training, with its time and estimated calories from your weight in Body (or Health). Each meal you've eaten appears under Nutrition with its estimated calories, protein, carbs and fat; editing or deleting the meal updates Health too. Weights you log in Body go to Health, and weights from the last year in Health, such as from a smart scale, appear in Body.")
            }

            Section {
                TextField("Server address", text: $url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Access token", text: $token)
                Button { Task { await saveAndTest() } } label: {
                    HStack {
                        Text("Save and test")
                        if testing { Spacer(); ProgressView() }
                    }
                }
                .disabled(testing)
                if let testResult {
                    Text(testResult).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Your server")
            } footer: {
                Text("Used for Claude features, scanning, air quality and the encrypted backup. Only this device has the token.")
            }

            Section {
                LabeledContent("Last backup") {
                    if let last = backup.lastBackup {
                        Text(last, format: .relative(presentation: .named))
                    } else {
                        Text("Never")
                    }
                }
                if let note = BackupUploadLogic.staleNote(last: backup.lastBackup, now: .now, automatic: ServerConfig.isConfigured) {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("backup.stale")
                }
                Button {
                    Task {
                        switch await backup.wouldReplace() {
                        case true?: confirmReplace = true
                        case false?: await backup.backUp()
                        case nil: backup.message = "Couldn't ask your server whether it already has a backup, so nothing was sent. Try again."
                        }
                    }
                } label: {
                    HStack {
                        Text("Back up now")
                        if backup.busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(!ServerConfig.isConfigured || backup.running)
                .confirmationDialog("Replace the backup on your server?", isPresented: $confirmReplace, titleVisibility: .visible) {
                    Button("Replace it", role: .destructive) { Task { await backup.backUp() } }
                } message: {
                    Text("The backup on your server wasn't made by this \(Hardware.deviceWord) as it is now. If this is a new \(Hardware.deviceWord), restore that one first.")
                }
                if let message = backup.message, restoreCode.isEmpty {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Backup")
            } footer: {
                Text("Everything is encrypted on this device before upload. Your server stores it but can't read it. Backs up automatically when you leave the app, at most once a day.")
            }

            Section {
                if showCode {
                    Text(backup.recoveryCode ?? "None yet. It is made with this \(Hardware.deviceWord)'s first backup.")
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                    if backup.codeUnused {
                        Text("This \(Hardware.deviceWord) hasn't backed up with this code yet. Tap Back up now first.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    Text("Write this down and keep it somewhere safe, away from your \(Hardware.deviceWord). Without it, a backup can't be opened on a new \(Hardware.deviceWord) — by anyone, including you.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Button("Show recovery code") { Task { await revealCode() } }
                }
            } header: {
                Text("Recovery code")
            }

            Section {
                TextField("Recovery code", text: $restoreCode, axis: .vertical)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                Button(role: .destructive) {
                    Task {
                        asking = true
                        backupMade = await backup.newestBackup()
                        asking = false
                        confirmRestore = true
                    }
                } label: {
                    HStack {
                        Text("Restore from backup")
                        if backup.busy || asking { Spacer(); ProgressView() }
                    }
                }
                    .disabled(restoreCode.filter(\.isLetter).count + restoreCode.filter(\.isNumber).count < 52 || !ServerConfig.isConfigured || backup.running || asking)
                    .confirmationDialog(SyncLogic.restoreConfirmTitle(syncAvailable: CloudSync.isAvailable), isPresented: $confirmRestore, titleVisibility: .visible) {
                        Button("Restore", role: .destructive) { Task { _ = await backup.restore(code: restoreCode) } }
                    } message: {
                        Text(SyncLogic.restoreConfirmMessage(
                            syncAvailable: CloudSync.isAvailable,
                            deviceWord: Hardware.deviceWord,
                            backupDateText: backupMade?.formatted(date: .complete, time: .shortened)
                        ))
                    }
                if backup.canCancelRestore {
                    Button("Cancel the waiting restore", role: .destructive) { confirmCancelRestore = true }
                        .confirmationDialog("Cancel the restore?", isPresented: $confirmCancelRestore, titleVisibility: .visible) {
                            Button("Cancel the restore", role: .destructive) { backup.cancelRestore() }
                            Button("Keep it", role: .cancel) {}
                        } message: {
                            Text("This \(Hardware.deviceWord) keeps the data it has now. The backup on your server stays.")
                        }
                }
                if let message = backup.message, !restoreCode.isEmpty {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Restore on a new \(Hardware.deviceWord)")
            } footer: {
                Text(SyncLogic.restoreFooter(syncAvailable: CloudSync.isAvailable, deviceWord: Hardware.deviceWord))
            }

            Section {
                Text("Ironloop keeps your data on your devices, your private iCloud and your own server. Claude features send only what you ask about (the text, or the photos you scan) to your server, which asks Claude using your subscription. What you say in Capture goes with the names of your medicines, habits, bills, exercises and lists, so it knows what you mean. Nothing from the Vault is ever sent.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Settings")
        // It opens every backup, the vault's too: whoever picks this up later is asked again.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in showCode = false }
        .navigationDestination(for: SettingsRoute.self) { _ in
            HomeTilesView(hiddenRaw: $hiddenRaw)
        }
    }

    /// Sends every finished workout that isn't in Health yet.
    private func addEarlierToHealth() async {
        addingToHealth = true
        defer { addingToHealth = false }
        let sessions = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        let days = ((try? context.fetch(FetchDescriptor<WorkoutDay>())) ?? []).map(\.program)
        let items = sessions.compactMap { HealthWorkouts.item(for: $0, days: days, context: context) }
        let added = await HealthWorkouts.addEarlier(items)
        healthNote = added == 0 ? "All your workouts are in Health." : "Saved \(added) earlier workout\(added == 1 ? "" : "s") to Health."
    }

    private func saveAndTest() async {
        testing = true
        defer { testing = false }
        testResult = nil
        let address = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let address, ["http", "https"].contains(address.scheme?.lowercased()), address.host() != nil else {
            testResult = "Start the address with http:// or https://."
            return
        }
        // An upload on its way was made for the old address and token.
        let newToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if address != ServerConfig.url || newToken != ServerConfig.token { backup.cancelUpload() }
        ServerConfig.url = address
        ServerConfig.token = newToken
        guard var req = ServerConfig.request("v1/backup/app/info") else {
            testResult = "Enter both the address and the token."
            return
        }
        req.timeoutInterval = 10
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            switch (resp as? HTTPURLResponse)?.statusCode {
            case 200: testResult = "Connected."
            case 401: testResult = "The server rejected the token."
            default: testResult = "The server answered, but not as expected."
            }
        } catch {
            testResult = "Couldn't reach the server. Is Tailscale on?"
        }
    }

    /// The recovery code unlocks every backup, so showing it needs Face ID or the passcode.
    private func revealCode() async {
        let ctx = LAContext()
        if (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Show your backup recovery code")) == true {
            showCode = true
        }
    }
}

/// Pick which sections appear on Home. Hidden ones keep their data and reminders.
struct HomeTilesView: View {
    @Binding var hiddenRaw: String

    var body: some View {
        Form {
            ForEach(HomeSection.allCases) { section in
                let modules = Module.live.filter { $0.section == section }
                if !modules.isEmpty {
                    Section(section.title) {
                        ForEach(modules) { module in
                            Toggle(isOn: binding(module)) {
                                Label { Text(module.title) } icon: { IconBadge(symbol: module.symbol, tint: module.tint, size: 30) }
                            }
                            .accessibilityIdentifier("tiles.\(module.rawValue)")
                        }
                    }
                }
            }
            Section {} footer: {
                Text("Hidden sections keep their data, and their reminders still come.")
            }
        }
        .navigationTitle("Home screen")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binding(_ module: Module) -> Binding<Bool> {
        Binding(
            get: { !Module.hidden(hiddenRaw).contains(module) },
            set: { show in
                var set = Module.hidden(hiddenRaw)
                if show { set.remove(module) } else { set.insert(module) }
                hiddenRaw = Module.hiddenRaw(set)
            }
        )
    }
}
