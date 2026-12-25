import ContactsUI
import SwiftData
import SwiftUI

/// The single emergency profile. Synced with your other devices through iCloud, if that's on.
@Model
final class EmergencyInfo {
    var id: UUID = UUID()
    var fullName: String = ""
    var bloodGroup: String = ""
    var allergies: String = ""
    var conditions: String = ""
    var doctor: String = ""
    var insurance: String = ""
    var notes: String = ""
    var contacts: [EmergencyContact] = []
    /// Anything else you want on the card, e.g. "Organ donor: Yes".
    var extraFields: [EmergencyField] = []

    init() {}

    var isEmpty: Bool {
        [fullName, bloodGroup, allergies, conditions, doctor, insurance, notes].allSatisfy(\.isEmpty) && contacts.isEmpty && extraFields.isEmpty
    }

    /// Takes over what another card has and this one doesn't: one filled in on each device becomes one.
    func absorb(_ other: EmergencyInfo) {
        fullName = SyncLogic.filled(fullName, other.fullName)
        bloodGroup = SyncLogic.filled(bloodGroup, other.bloodGroup)
        allergies = SyncLogic.joined(allergies, other.allergies)
        conditions = SyncLogic.joined(conditions, other.conditions)
        doctor = SyncLogic.joined(doctor, other.doctor)
        insurance = SyncLogic.joined(insurance, other.insurance)
        notes = SyncLogic.joined(notes, other.notes)
        for c in other.contacts where !contacts.contains(where: { $0.name == c.name && $0.phone == c.phone }) { contacts.append(c) }
        for f in other.extraFields where !extraFields.contains(where: { $0.label == f.label && $0.value == f.value }) { extraFields.append(f) }
    }
}

struct EmergencyField: Codable, Hashable, Identifiable {
    var id = UUID()
    var label: String
    var value: String
}

struct EmergencyContact: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var relation: String
    var phone: String
}

struct EmergencyView: View {
    @Environment(\.modelContext) private var context
    @Query private var infos: [EmergencyInfo]
    @Query(filter: #Predicate<Medication> { $0.isActive }, sort: \Medication.name) private var meds: [Medication]
    @State private var editing = false

    private let tint = Module.emergency.tint
    private var info: EmergencyInfo? { infos.first }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let info, !info.isEmpty {
                    header(info)
                    if !info.allergies.isEmpty { field("Allergies", info.allergies, symbol: "allergens", highlight: true) }
                    if !info.conditions.isEmpty { field("Conditions", info.conditions, symbol: "heart.text.square.fill") }
                    medsCard
                    if !info.contacts.isEmpty { contactsCard(info.contacts) }
                    if !info.doctor.isEmpty { field("Doctor", info.doctor, symbol: "stethoscope") }
                    if !info.insurance.isEmpty { field("Insurance", info.insurance, symbol: "doc.text.fill") }
                    ForEach(info.extraFields) { f in field(f.label, f.value, symbol: "info.circle.fill") }
                    if !info.notes.isEmpty { field("Notes", info.notes, symbol: "note.text") }
                } else {
                    emptyState
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .moduleBackground()
        .navigationTitle("Emergency")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Edit") { editing = true }
                    .accessibilityIdentifier("emergency.edit")
            }
        }
        .sheet(isPresented: $editing) { EmergencyEditView(info: info) }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            IconBadge(symbol: Module.emergency.symbol, tint: tint, size: 72)
            Text("Your emergency card").font(.title2.bold())
            Text("Blood group, allergies, conditions and who to call — one screen to show a doctor. Your current medicines are added automatically from Meds.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button { editing = true } label: {
                Text("Fill it in").font(.headline).padding(.horizontal, 24).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
        .padding(.top, 60)
    }

    private func header(_ info: EmergencyInfo) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("EMERGENCY INFO").font(.caption.weight(.heavy)).opacity(0.85)
                Text(info.fullName.isEmpty ? "—" : info.fullName).font(.title.bold()).lineLimit(2)
            }
            Spacer()
            if !info.bloodGroup.isEmpty {
                VStack(spacing: 0) {
                    Text(info.bloodGroup).font(.system(size: 34, weight: .heavy, design: .rounded))
                    Text("BLOOD").font(.caption2.weight(.bold)).opacity(0.85)
                }
                .padding(12)
                .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .foregroundStyle(.white)
        .padding(22)
        .background(
            LinearGradient(colors: [tint, .pink.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
    }

    private func field(_ title: String, _ value: String, symbol: String, highlight: Bool = false) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(highlight ? tint : .secondary)
                Text(value)
                    .font(highlight ? .title3.weight(.semibold) : .body)
                    .textSelection(.enabled)
            }
        }
    }

    private var medsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("Current medicines", systemImage: "pills.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                if meds.isEmpty {
                    Text("None listed").foregroundStyle(.secondary)
                } else {
                    ForEach(meds) { m in
                        HStack {
                            Text(m.name).font(.body.weight(.medium))
                            Spacer()
                            Text(m.dose).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func contactsCard(_ contacts: [EmergencyContact]) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label("Call", systemImage: "phone.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(contacts) { c in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name)
                                .font(.body.weight(.semibold))
                            Text([c.relation, c.phone].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let url = URL(string: "tel:\(c.phone.filter { $0.isNumber || $0 == "+" })"), !c.phone.isEmpty {
                            Link(destination: url) {
                                Image(systemName: "phone.fill")
                                    .frame(width: 40, height: 40)
                                    .background(Color.green, in: Circle())
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .contextMenu {
                        if !c.phone.isEmpty {
                            Button("Copy number", systemImage: "doc.on.doc") { UIPasteboard.general.string = c.phone }
                        }
                    }
                }
            }
        }
    }
}

struct EmergencyEditView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let info: EmergencyInfo?

    @State private var fullName = ""
    @State private var bloodGroup = ""
    @State private var allergies = ""
    @State private var conditions = ""
    @State private var doctor = ""
    @State private var insurance = ""
    @State private var notes = ""
    @State private var contacts: [EmergencyContact] = []
    @State private var extraFields: [EmergencyField] = []
    @State private var confirmDiscard = false
    @State private var loaded = false
    /// There was no card yet when this opened.
    @State private var startedEmpty = false
    @State private var initial: Snapshot?

    private struct Snapshot: Equatable {
        let fullName: String
        let bloodGroup: String
        let allergies: String
        let conditions: String
        let doctor: String
        let insurance: String
        let notes: String
        let contacts: [EmergencyContact]
        let extraFields: [EmergencyField]
    }

    private var currentSnapshot: Snapshot {
        Snapshot(
            fullName: fullName,
            bloodGroup: bloodGroup,
            allergies: allergies,
            conditions: conditions,
            doctor: doctor,
            insurance: insurance,
            notes: notes,
            contacts: contacts,
            extraFields: extraFields
        )
    }

    private var hasChanges: Bool { initial.map { currentSnapshot != $0 } ?? false }

    private let groups = ["", "A+", "A−", "B+", "B−", "AB+", "AB−", "O+", "O−"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Full name", text: $fullName).accessibilityIdentifier("emergency.name")
                    Picker("Blood group", selection: $bloodGroup) {
                        ForEach(groups, id: \.self) { Text($0.isEmpty ? "Not set" : $0).tag($0) }
                    }
                }
                Section("Health") {
                    TextField("Allergies (medicines, food)", text: $allergies, axis: .vertical)
                    TextField("Conditions, e.g. asthma", text: $conditions, axis: .vertical)
                }
                Section("Emergency contacts") {
                    ForEach($contacts) { $c in
                        VStack(spacing: 6) {
                            TextField("Name", text: $c.name)
                            TextField("Relation", text: $c.relation)
                            TextField("Phone", text: $c.phone).keyboardType(.phonePad)
                        }
                    }
                    .onDelete { contacts.remove(atOffsets: $0) }
                    Button("Choose from Contacts", systemImage: "person.crop.circle.badge.plus") {
                        ContactPicker.present { name, phone in
                            contacts.append(EmergencyContact(name: name, relation: "", phone: phone))
                        }
                    }
                    Button("Type one in", systemImage: "plus.circle.fill") {
                        contacts.append(EmergencyContact(name: "", relation: "", phone: ""))
                    }
                }
                Section("Other") {
                    TextField("Doctor & phone", text: $doctor, axis: .vertical)
                    TextField("Health insurance (company, policy no.)", text: $insurance, axis: .vertical)
                    TextField("Notes", text: $notes, axis: .vertical)
                }
                Section {
                    ForEach($extraFields) { $f in
                        VStack(spacing: 6) {
                            TextField("Label, e.g. Organ donor", text: $f.label)
                                .font(.subheadline.weight(.semibold))
                            TextField("Value", text: $f.value, axis: .vertical)
                        }
                    }
                    .onDelete { extraFields.remove(atOffsets: $0) }
                    Button("Add a field", systemImage: "plus.circle.fill") {
                        extraFields.append(EmergencyField(label: "", value: ""))
                    }
                } header: {
                    Text("Your own fields")
                } footer: {
                    Text("For anything else a first responder should know: implants, organ donor, languages, a guardian.")
                }
                Section {
                    Text("Medicines are filled in automatically from Meds.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .tint(Module.emergency.tint)
            .navigationTitle("Emergency card")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: hasChanges, confirming: $confirmDiscard) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .shortcut(.save, when: !confirmDiscard)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let info {
                    fullName = info.fullName
                    bloodGroup = info.bloodGroup
                    allergies = info.allergies
                    conditions = info.conditions
                    doctor = info.doctor
                    insurance = info.insurance
                    notes = info.notes
                    contacts = info.contacts
                    extraFields = info.extraFields
                }
                startedEmpty = info == nil
                initial = currentSnapshot
            }
        }
    }

    private func save() {
        // A card that arrived from your other device since this opened empty is added to, never written over.
        let arrived = startedEmpty ? info : nil
        let edits = FormEdits(was: info == nil || arrived != nil ? nil : initial, now: currentSnapshot)
        let target = (arrived == nil ? info : nil) ?? {
            let i = EmergencyInfo()
            if arrived == nil { context.insert(i) }
            return i
        }()
        let t = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if edits.changed(\.fullName) { target.fullName = t(fullName) }
        if edits.changed(\.bloodGroup) { target.bloodGroup = bloodGroup }
        if edits.changed(\.allergies) { target.allergies = t(allergies) }
        if edits.changed(\.conditions) { target.conditions = t(conditions) }
        if edits.changed(\.doctor) { target.doctor = t(doctor) }
        if edits.changed(\.insurance) { target.insurance = t(insurance) }
        if edits.changed(\.notes) { target.notes = t(notes) }
        if edits.changed(\.contacts) { target.contacts = contacts.filter { !t($0.name).isEmpty || !t($0.phone).isEmpty } }
        if edits.changed(\.extraFields) { target.extraFields = extraFields
            .map { EmergencyField(id: $0.id, label: t($0.label), value: t($0.value)) }
            .filter { !$0.label.isEmpty || !$0.value.isEmpty }
            // Half filled in still counts: nothing you typed for an emergency is thrown away.
            .map { EmergencyField(id: $0.id, label: $0.label.isEmpty || $0.value.isEmpty ? "Note" : $0.label, value: $0.value.isEmpty ? $0.label : $0.value) }
        }
        arrived?.absorb(target)
        try? context.save()
        dismiss()
    }
}

/// The system contact picker. It needs no Contacts permission: only the person you pick is shared.
/// Presented from UIKit directly, because inside a SwiftUI sheet it closes itself and leaves a blank sheet.
@MainActor
enum ContactPicker {
    private static var delegate: Delegate?

    static func present(onPick: @escaping (_ name: String, _ phone: String) -> Void) {
        let picker = CNContactPickerViewController()
        let d = Delegate(onPick)
        delegate = d
        picker.delegate = d
        picker.displayedPropertyKeys = [CNContactPhoneNumbersKey]
        picker.predicateForEnablingContact = NSPredicate(format: "phoneNumbers.@count > 0")
        // One number: picked straight away. Several: you tap the number you want.
        picker.predicateForSelectionOfContact = NSPredicate(format: "phoneNumbers.@count == 1")
        var top = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let next = top?.presentedViewController { top = next }
        top?.present(picker, animated: true)
    }

    final class Delegate: NSObject, CNContactPickerDelegate {
        let onPick: (String, String) -> Void
        init(_ onPick: @escaping (String, String) -> Void) { self.onPick = onPick }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
            pick(contact, number: contact.phoneNumbers.first?.value)
        }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contactProperty: CNContactProperty) {
            pick(contactProperty.contact, number: contactProperty.value as? CNPhoneNumber)
        }

        private func pick(_ contact: CNContact, number: CNPhoneNumber?) {
            onPick(CNContactFormatter.string(from: contact, style: .fullName) ?? "", number?.stringValue ?? "")
        }
    }
}
