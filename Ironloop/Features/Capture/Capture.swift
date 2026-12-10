import SwiftData
import SwiftUI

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
}

@Model
final class CaptureItem {
    var id: UUID = UUID()
    var text: String = ""
    var bucketRaw: String = CaptureBucket.inbox.rawValue
    var remindAt: Date?
    var done: Bool = false
    var createdAt: Date = Date()

    init(text: String, bucket: CaptureBucket = .inbox) {
        self.text = text
        self.bucketRaw = bucket.rawValue
    }

    var bucket: CaptureBucket {
        get { CaptureBucket(rawValue: bucketRaw) ?? .inbox }
        set { bucketRaw = newValue.rawValue }
    }
}

/// Simple on-device sorting until the Claude endpoint exists. Never guesses on sensitive text.
enum CaptureRules {
    /// Card-like digit runs (13–19 digits, spaces or dashes allowed) — refuse to file these.
    static func looksLikeCardNumber(_ s: String) -> Bool {
        s.range(of: #"(?<!\d)(?:\d[ -]?){12,18}\d(?!\d)"#, options: .regularExpression) != nil
    }

    static func guess(_ text: String) -> CaptureBucket {
        let t = text.lowercased()
        let starts = { (words: [String]) in words.contains { t.hasPrefix($0 + " ") || t == $0 } }
        if starts(["buy", "get", "order", "pick up"]) { return .shopping }
        if starts(["remind", "remember"]) || t.contains(" tomorrow") || t.contains(" tonight") { return .reminder }
        if starts(["idea", "maybe", "what if"]) || t.hasPrefix("idea:") { return .idea }
        if starts(["call", "pay", "book", "email", "fix", "send", "renew", "clean", "finish"]) { return .todo }
        return .inbox
    }
}

struct CaptureView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \CaptureItem.createdAt, order: .reverse) private var items: [CaptureItem]
    @State private var bucket: CaptureBucket = .inbox
    @State private var draft = ""
    @State private var warning: String?
    @State private var filed: CaptureBucket?
    @FocusState private var typing: Bool

    private let tint = Color.pink

    private var shown: [CaptureItem] { items.filter { $0.bucket == bucket && !$0.done } }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CaptureBucket.allCases) { b in
                        let count = items.filter { $0.bucket == b && !$0.done }.count
                        Button { bucket = b } label: {
                            Label("\(b.title)\(count > 0 ? " \(count)" : "")", systemImage: b.symbol)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(bucket == b ? tint : Color(.secondarySystemGroupedBackground), in: Capsule())
                                .foregroundStyle(bucket == b ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
            List {
                if shown.isEmpty {
                    Text(bucket == .inbox ? "Inbox zero." : "Nothing here.")
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                ForEach(shown) { item in
                    CaptureRow(item: item, tint: tint)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { context.delete(item) } label: { Label("Delete", systemImage: "trash") }
                        }
                        .swipeActions(edge: .leading) {
                            Button { item.done = true } label: { Label("Done", systemImage: "checkmark") }.tint(.green)
                        }
                        .contextMenu {
                            ForEach(CaptureBucket.allCases.filter { $0 != item.bucket }) { b in
                                Button("Move to \(b.title)", systemImage: b.symbol) { item.bucket = b }
                            }
                        }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
        .safeAreaInset(edge: .bottom) { composer }
        .moduleBackground()
        .navigationTitle("Capture")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if let warning {
                Text(warning).font(.footnote).foregroundStyle(.orange).padding(.horizontal)
            } else if let filed, filed != bucket {
                Button {
                    bucket = filed
                } label: {
                    Label("Added to \(filed.title) — show", systemImage: filed.symbol)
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
        let item = CaptureItem(text: text, bucket: CaptureRules.guess(text))
        context.insert(item)
        try? context.save()
        draft = ""
        withAnimation { filed = item.bucket }
        guard ServerConfig.isConfigured else { return }
        Task {
            // Better sorting from Claude when available; the local guess stays if this fails.
            guard let sorted = try? await ServerAPI.sortCapture(text),
                  let bucket = CaptureBucket(rawValue: sorted.bucket) else { return }
            item.bucket = bucket
            if !sorted.title.isEmpty { item.text = sorted.title }
            if let r = sorted.remind_at, let date = try? Date(r, strategy: .iso8601) { item.remindAt = date }
            try? context.save()
            withAnimation { filed = bucket }
        }
    }
}

private struct CaptureRow: View {
    @Bindable var item: CaptureItem
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button { item.done.toggle() } label: {
                Image(systemName: item.done ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(item.done ? tint : .secondary)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.text)
                Text(item.createdAt, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
