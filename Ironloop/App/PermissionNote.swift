import EventKit
import SwiftUI
import UserNotifications

/// Whether iOS lets reminders through. Checked again whenever the app comes to the front.
@MainActor
@Observable
final class Permissions {
    static let shared = Permissions()

    enum Status { case fine, ask, off }

    private(set) var notifications = Status.fine
    private(set) var calendar = Status.fine

    private init() { refresh() }

    func refresh() {
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: calendar = .fine
        case .notDetermined: calendar = .ask
        default: calendar = .off
        }
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            notifications = settings.authorizationStatus == .denied ? .off : .fine
        }
    }
}

/// Says so when iOS isn't letting reminders through, where you'd otherwise trust them to come.
/// Nothing is shown while they work, or on a device you turned reminders off for.
struct PermissionNote: View {
    enum Kind { case notifications, calendar }

    let kind: Kind
    /// In a list or form, which draw their own card.
    var plain = false
    /// Hide on devices with "Reminders on this device" off (false for device-local alerts like rest timers).
    var onlyIfRemindersHere = true
    var message: String? = nil
    /// Asks for it, when iOS hasn't asked yet.
    var onAllow: () async -> Void = {}

    @Environment(\.openURL) private var openURL

    private var status: Permissions.Status {
        kind == .notifications ? Permissions.shared.notifications : Permissions.shared.calendar
    }

    var body: some View {
        if status != .fine, !onlyIfRemindersHere || DeviceSettings.remindersHere {
            if plain { row } else {
                row
                    .padding(16)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "bell.slash.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                Button(status == .ask ? "Allow" : "Open Settings", action: act)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
            }
            Spacer(minLength: 0)
        }
        .accessibilityIdentifier("permission.note")
    }

    private var text: String {
        if let message { return message }
        switch kind {
        case .notifications: return "Notifications are off for Ironloop, so no reminders will come."
        case .calendar: return status == .ask ? "Ironloop needs your calendar to remind you of bills and warranties."
            : "Ironloop can't use your calendar, so bills and warranties have no reminders."
        }
    }

    private func act() {
        guard status == .ask else {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            return
        }
        Task {
            await onAllow()
            Permissions.shared.refresh()
        }
    }
}

/// Shown in Meds, Habits and Capture when reminders are turned off on this device.
struct RemindersOffNote: View {
    var plain = false
    /// Where a reminder is being set it can't be put away: that one wouldn't come here.
    var stays = false

    @AppStorage(DeviceSettings.remindersKey) private var remindersHere = DeviceSettings.defaultRemindersHere
    /// Read once is enough, until they are turned off again: the switch is in Settings.
    @AppStorage(DeviceSettings.remindersNoteKey) private var read = false
    @Environment(\.modelContext) private var context

    var body: some View {
        if !remindersHere, stays || !read {
            if plain {
                // Of its own, or in a list it takes the first row's round corners.
                Section { row }
            } else {
                row
                    .padding(16)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
    }

    private var row: some View {
        HStack(spacing: 12) {
            Image(systemName: "bell.slash.fill").foregroundStyle(.secondary)
            Text(SyncLogic.remindersOffNote(syncAvailable: CloudSync.isAvailable))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(SyncLogic.remindersOnButton(syncAvailable: CloudSync.isAvailable)) {
                remindersHere = true
                Reminders.refreshAll(context: context)
                Task { await DueCalendar.sync(context: context, ask: false) }
            }
            .font(.subheadline.weight(.semibold))
            .buttonStyle(.borderless)
            .accessibilityIdentifier("reminders.turnOn")
            if !stays {
                Button { withAnimation { read = true } } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Hide this note")
                .accessibilityIdentifier("reminders.hideNote")
            }
        }
    }
}
