import SwiftData
import SwiftUI

/// The lists you start with. They're ordinary lists after that: rename, reorder or delete
/// any of them except Inbox, and add your own.
enum CaptureBucket: String, Codable, CaseIterable, Identifiable {
    case inbox, todo, shopping, idea, reminder

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inbox: "Inbox"
        case .todo: "To-do"
        case .shopping: "Shopping"
        case .idea: "Ideas"
        case .reminder: "Reminders"
        }
    }

    var symbol: String {
        switch self {
        case .inbox: "tray.fill"
        case .todo: "checklist"
        case .shopping: "cart.fill"
        case .idea: "lightbulb.fill"
        case .reminder: "bell.fill"
        }
    }

    /// What the list is for, so sorting knows where things go.
    var hint: String {
        switch self {
        case .inbox: "unclear"
        case .todo: "an action to do"
        case .shopping: "something to buy"
        case .idea: "a thought to keep"
        case .reminder: "has a time or date"
        }
    }
}

/// One capture list.
@Model
final class CaptureList {
    /// Stored on items; built-in lists keep their old keys ("inbox", "todo", ...).
    var key: String = "list." + UUID().uuidString.lowercased()
    var name: String = ""
    var symbol: String = "list.bullet"
    var order: Int = 0

    init(key: String? = nil, name: String, symbol: String, order: Int) {
        if let key { self.key = key }
        self.name = name
        self.symbol = symbol
        self.order = order
    }

    var isInbox: Bool { key == CaptureBucket.inbox.rawValue }

    /// Name plus what it's for, sent to Claude for sorting.
    var sortingName: String {
        if let b = CaptureBucket(rawValue: key), b.title == name { return "\(name) (\(b.hint))" }
        return name
    }

    static let symbols = ["list.bullet", "checklist", "cart.fill", "lightbulb.fill", "bell.fill", "gift.fill", "book.fill",
                          "film.fill", "fork.knife", "airplane", "house.fill", "briefcase.fill", "heart.fill", "star.fill",
                          "wrench.and.screwdriver.fill", "graduationcap.fill", "music.note", "gamecontroller.fill"]
}

enum CaptureLists {
    private static let flag = "capture.listsSeeded"

    /// Creates the starting lists once.
    @MainActor
    static func seedIfNeeded(_ context: ModelContext, force: Bool = false) {
        if !force, UserDefaults.standard.bool(forKey: flag) { return }
        let existing = (try? context.fetch(FetchDescriptor<CaptureList>())) ?? []
        let all = CaptureBucket.allCases
        for i in SyncLogic.listsToSeed(all.map(\.rawValue), existing: existing.map(\.key), inbox: CaptureBucket.inbox.rawValue) {
            let b = all[i]
            context.insert(CaptureList(key: b.rawValue, name: b.title, symbol: b.symbol, order: i))
        }
        try? context.save()
        if !force { UserDefaults.standard.set(true, forKey: flag) }
    }
}

@Model
final class CaptureItem {
    var id: UUID = UUID()
    var text: String = ""
    /// Key of the list it's in.
    var bucketRaw: String = CaptureBucket.inbox.rawValue
    var remindAt: Date?
    var done: Bool = false
    var createdAt: Date = Date()
    /// The note as written, until the server has said which list it belongs in.
    var unsorted: String?
    /// Siri read `remindAt` back to you: it stands, whatever the server makes of the note, and
    /// whichever device sorts it.
    var timePromised: Bool = false

    init(text: String, list: String = CaptureBucket.inbox.rawValue) {
        self.text = text
        self.bucketRaw = list
    }
}

struct CaptureView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \CaptureItem.createdAt, order: .reverse) private var items: [CaptureItem]
    @Query(sort: \CaptureList.order) private var lists: [CaptureList]
    @State private var selected = CaptureBucket.inbox.rawValue
    @State private var draft = ""
    @State private var warning: String?
    @State private var filed: String?
    @State private var editingLists = false
    @State private var justDone: CaptureItem?
    @FocusState private var typing: Bool

    private let tint = Color.pink

    /// Items whose list was deleted show in Inbox.
    private func listKey(of item: CaptureItem) -> String {
        lists.contains { $0.key == item.bucketRaw } ? item.bucketRaw : CaptureBucket.inbox.rawValue
    }

    private var shown: [CaptureItem] { items.filter { listKey(of: $0) == selected && !$0.done } }

    private func name(_ key: String) -> String { lists.first { $0.key == key }?.name ?? "Inbox" }
    private func symbol(_ key: String) -> String { lists.first { $0.key == key }?.symbol ?? "tray.fill" }

    var body: some View {
        let _ = DayClock.shared.now
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(lists) { l in
                            let count = items.filter { listKey(of: $0) == l.key && !$0.done }.count
                            Button { selected = l.key } label: {
                                Label("\(l.name)\(count > 0 ? " \(count)" : "")", systemImage: l.symbol)
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .background(selected == l.key ? tint : Color(.secondarySystemGroupedBackground), in: Capsule())
                                    .foregroundStyle(selected == l.key ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                            .id(l.key)
                            .accessibilityAddTraits(selected == l.key ? .isSelected : [])
                            .accessibilityIdentifier("capture.list.\(l.key)")
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                }
                .onChange(of: selected, initial: true) { _, key in
                    withAnimation { proxy.scrollTo(key, anchor: .center) }
                }
            }
            List {
                RemindersOffNote(plain: true)
                if items.contains(where: { !$0.done && ($0.remindAt ?? .distantPast) > .now }) { PermissionNote(kind: .notifications, plain: true) }
                if shown.isEmpty {
                    Text(selected == CaptureBucket.inbox.rawValue ? "Inbox zero." : "Nothing here.")
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                ForEach(shown) { item in
                    CaptureRow(item: item, tint: tint) { markDone(item) }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { context.delete(item) } label: { Label("Delete", systemImage: "trash") }
                        }
                        .swipeActions(edge: .leading) {
                            Button { markDone(item) } label: { Label("Done", systemImage: "checkmark") }.tint(.green)
                        }
                        .contextMenu {
                            Menu("Remind me", systemImage: "bell") {
                                ForEach(RemindChoice.options(now: .now), id: \.title) { choice in
                                    Button(choice.title) {
                                        item.unsorted = nil // your choice stands
                                        item.remindAt = choice.date
                                    }
                                }
                                if item.remindAt != nil {
                                    Button("No reminder", systemImage: "bell.slash") {
                                        item.unsorted = nil
                                        item.remindAt = nil
                                    }
                                }
                            }
                            ForEach(lists.filter { $0.key != listKey(of: item) }) { l in
                                Button("Move to \(l.name)", systemImage: l.symbol) {
                                    item.unsorted = nil // your choice stands
                                    item.bucketRaw = l.key
                                }
                            }
                        }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let item = justDone {
                    // A mis-swipe is one tap to put back.
                    HStack {
                        Label("Done: \(item.text)", systemImage: "checkmark.circle.fill").lineLimit(1)
                        Spacer()
                        Button("Undo") {
                            item.done = false
                            withAnimation { justDone = nil }
                        }
                        .fontWeight(.semibold)
                        .accessibilityIdentifier("capture.undo")
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                composer
            }
        }
        .moduleBackground()
        .navigationTitle("Capture")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editingLists = true } label: { Label("Lists", systemImage: "slider.horizontal.3") }
                    .accessibilityIdentifier("capture.editLists")
            }
        }
        .sheet(isPresented: $editingLists) { CaptureListsEditor() }
        .onAppear { CaptureLists.seedIfNeeded(context) }
        // Any change to what's open or when it's due re-plans the reminders.
        .onChange(of: items.map { "\($0.id)\($0.done)\($0.remindAt?.timeIntervalSince1970 ?? 0)" }) {
            try? context.save()
            CaptureNotifier.reschedule(context: context)
        }
        .onChange(of: lists.map(\.key)) {
            if !lists.contains(where: { $0.key == selected }) { selected = CaptureBucket.inbox.rawValue }
        }
        // Opened from a list widget: show that list.
        .onChange(of: DeepLink.shared.captureList, initial: true) { _, key in
            guard let key else { return }
            if lists.contains(where: { $0.key == key }) { selected = key }
            DeepLink.shared.captureList = nil
        }
    }

    private func markDone(_ item: CaptureItem) {
        item.done = true
        withAnimation { justDone = item }
        let id = item.id
        Task {
            try? await Task.sleep(for: .seconds(5))
            if justDone?.id == id { withAnimation { justDone = nil } }
        }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if let warning {
                Text(warning).font(.footnote).foregroundStyle(.orange).padding(.horizontal)
            } else if let filed, filed != selected {
                Button {
                    selected = filed
                } label: {
                    Label("Added to \(name(filed)) — show", systemImage: symbol(filed))
                        .font(.footnote.weight(.semibold))
                }
                .transition(.opacity)
            }
            HStack(spacing: 10) {
                TextField("Dump a thought…", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($typing)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityIdentifier("capture.field")
                    .onSubmit(add)
                    .onReturnSubmit(add)
                Button(action: add) {
                    Image(systemName: "arrow.up").font(.headline).frame(width: 42, height: 42)
                        .background(draft.isEmpty ? Color(.tertiarySystemFill) : tint, in: Circle())
                        .foregroundStyle(.white)
                }
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("capture.send")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }

    private func add() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if CaptureRules.looksLikeCardNumber(text) {
            warning = "That looks like a card number. Keep it in the Vault's hidden section, not here."
            return
        }
        warning = nil
        let keys = lists.map(\.key)
        let item = CaptureItem(text: text, list: CaptureRules.guessKey(text, available: keys))
        item.unsorted = text
        item.remindAt = CaptureRules.remindDate(text)
        if item.remindAt != nil { item.text = CaptureRules.withoutDate(text) }
        context.insert(item)
        try? context.save()
        draft = ""
        withAnimation { filed = item.bucketRaw }
        Task {
            // Better sorting from the server when it answers; the local guess stays until then.
            await CaptureSorter.run(context: context)
            if item.modelContext != nil { withAnimation { filed = item.bucketRaw } }
        }
    }
}

/// Rename, reorder, add and delete capture lists. Inbox always stays.
struct CaptureListsEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CaptureList.order) private var lists: [CaptureList]
    @Query private var items: [CaptureItem]
    @State private var saving = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(lists) { l in
                        ListRow(list: l)
                            .deleteDisabled(l.isInbox)
                    }
                    .onMove(perform: move)
                    .onDelete(perform: delete)
                } footer: {
                    Text("Deleting a list moves what's in it to Inbox.")
                }
                Section {
                    Button { add() } label: { Label("New list", systemImage: "plus.circle.fill") }
                        .accessibilityIdentifier("lists.add")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Lists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { save() }
                    .fontWeight(.semibold)
                    .keyboardShortcut(.save)
                }
            }
        }
        .tint(.pink)
    }

    private func save() {
        guard !saving else { return }
        saving = true
        try? context.save()
        dismiss()
    }

    private struct ListRow: View {
        @Bindable var list: CaptureList

        var body: some View {
            HStack(spacing: 12) {
                Menu {
                    ForEach(CaptureList.symbols, id: \.self) { s in
                        Button { list.symbol = s } label: { Label(s, systemImage: s).labelStyle(.iconOnly) }
                    }
                } label: {
                    Image(systemName: list.symbol)
                        .frame(width: 32, height: 32)
                        .background(Color.pink.opacity(0.15), in: Circle())
                        .foregroundStyle(.pink)
                }
                TextField("List name", text: $list.name)
            }
        }
    }

    private func add() {
        context.insert(CaptureList(name: "New list", symbol: "list.bullet", order: (lists.map(\.order).max() ?? -1) + 1))
        try? context.save()
    }

    private func move(_ from: IndexSet, _ to: Int) {
        var l = lists
        l.move(fromOffsets: from, toOffset: to)
        for (i, x) in l.enumerated() { x.order = i }
        try? context.save()
    }

    private func delete(_ offsets: IndexSet) {
        for i in offsets where !lists[i].isInbox {
            let key = lists[i].key
            for item in items where item.bucketRaw == key { item.bucketRaw = CaptureBucket.inbox.rawValue }
            context.delete(lists[i])
        }
        try? context.save()
    }
}

private struct CaptureRow: View {
    @Bindable var item: CaptureItem
    let tint: Color
    var onDone: () -> Void = {}

    var body: some View {
        let _ = DayClock.shared.now
        HStack(alignment: .top, spacing: 12) {
            Button { if item.done { item.done = false } else { onDone() } } label: {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(item.done ? tint : .secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    // The row keeps its old size; only the tap area grows.
                    .padding(.horizontal, -10).padding(.vertical, -10)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.text)
                if let at = item.remindAt, !item.done {
                    // not a Label: a list gives its icon a wide column of its own
                    HStack(spacing: 4) {
                        Image(systemName: "bell.fill").accessibilityHidden(true)
                        Text(RemindChoice.label(at))
                    }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(at < .now ? Color.red : tint)
                } else {
                    Text(item.createdAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
