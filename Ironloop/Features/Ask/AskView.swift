import SwiftData
import SwiftUI

@MainActor
@Observable
final class AskViewState {
    static let shared = AskViewState()

    struct Reply: Identifiable {
        let id = UUID()
        var question: String
        var answer: String
        var used: [AskEntry]
    }

    var question = ""
    var replies: [Reply] = []
    var error: String?
    var entries: [AskEntry] = []
    var found: [AskEntry] = []

    private init() {}
}

private enum AskRoute: Hashable {
    case module(Module)
    case capture
}

/// One question over everything you've logged, answered by Claude through your server, with the
/// entries it used. The Vault is never part of it.
struct AskView: View {
    @Environment(\.modelContext) private var context
    @Bindable private var state = AskViewState.shared
    private var question: String {
        get { state.question }
        nonmutating set { state.question = newValue }
    }
    private var replies: [AskViewState.Reply] {
        get { state.replies }
        nonmutating set { state.replies = newValue }
    }
    private var error: String? {
        get { state.error }
        nonmutating set { state.error = newValue }
    }
    private var entries: [AskEntry] {
        get { state.entries }
        nonmutating set { state.entries = newValue }
    }
    private var found: [AskEntry] {
        get { state.found }
        nonmutating set { state.found = newValue }
    }
    @State private var asking = false
    @State private var isVisible = false
    @State private var resumeTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    private let tint = Color.indigo
    private let suggestions = [
        "What's due before the end of the month?",
        "Did I miss any medicines this week?",
        "Is my bench press going up?",
        "How much protein have I been eating?",
        "When did I last cook dal?",
    ]
    private var typed: String { question.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("Search or ask about anything you've logged…", text: $state.question, axis: .vertical)
                            .lineLimit(2...5)
                            .focused($focused)
                            .onReturnSubmit { Task { await ask() } }
                            .accessibilityIdentifier("ask.field")
                        HStack {
                            Text("Vault is never included.").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button { Task { await ask() } } label: {
                                if asking { ProgressView() } else { Text("Ask").fontWeight(.semibold) }
                            }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .disabled(typed.isEmpty || asking)
                            .accessibilityIdentifier("ask.go")
                        }
                    }
                }
                if asking {
                    CarryOnNote().padding(.horizontal, 4)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange).padding(.horizontal, 4)
                }
                if !found.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("In your entries").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            ForEach(found.prefix(12)) { source($0) }
                            if found.count > 12 { Text("Type more to narrow it down.").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    .accessibilityIdentifier("ask.found")
                }
                if replies.isEmpty, found.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Try").font(.headline).padding(.leading, 4)
                        ForEach(suggestions, id: \.self) { s in
                            Button { question = s; Task { await ask() } } label: {
                                Text(s).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(14)
                                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(asking)
                        }
                    }
                }
                ForEach(replies) { reply($0) }
                Text("Sends your entries (gym, body, habits, medicines, lab results, dues, meals, lists and the rest, not the Vault) to Claude through your server. For medical decisions, ask your doctor.")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
        .scrollDismissesKeyboard(.interactively)
        .moduleBackground()
        .navigationTitle("Ask")
        .onChange(of: question) { _, q in
            if entries.isEmpty, !q.isEmpty { entries = AskSource.entries(context) }
            found = AskLogic.search(q, in: entries)
        }
        .onAppear {
            isVisible = true
            // Something may have changed on the screen you came back from.
            entries = question.isEmpty ? [] : AskSource.entries(context)
            found = AskLogic.search(question, in: entries)
            restoreOrResume()
        }
        .onDisappear {
            isVisible = false
            resumeTask?.cancel()
            resumeTask = nil
        }
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .navigationDestination(for: AskRoute.self) { route in
            switch route {
            case .module(let m): ModuleScreen(module: m)
            case .capture: CaptureView()
            }
        }
    }

    private func reply(_ r: AskViewState.Reply) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(r.question).font(.headline).padding(.horizontal, 4).padding(.top, 6)
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text(r.answer).textSelection(.enabled).accessibilityIdentifier("ask.answer")
                    if !r.used.isEmpty {
                        Divider()
                        Text("From").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(r.used) { source($0) }
                    }
                }
            }
        }
    }

    private func source(_ e: AskEntry) -> some View {
        let module = Module(rawValue: e.area)
        return NavigationLink(value: module.map(AskRoute.module) ?? .capture) {
            HStack(spacing: 12) {
                IconBadge(symbol: module?.symbol ?? "tray.full.fill", tint: module?.tint ?? .pink, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(AskLogic.shown(e.text)).font(.footnote).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading)
                    if let d = e.date { Text(d.formatted(.dateTime.day().month(.abbreviated).year())).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func restoreOrResume() {
        guard !asking else { return }
        if let record = AnswerCenter.shared.takeFinished(kind: .ask),
           let data = record.responseData,
           let decoded = try? ServerAPI.decodeResponse(data: data, statusCode: 200) as ServerAPI.AskAnswer {
            let resolved = AskSource.resolve(decoded, context: context)
            withAnimation {
                replies.insert(Reply(question: record.question ?? "", answer: resolved.answer, used: Array(resolved.used.prefix(8))), at: 0)
            }
            return
        }
        guard let pending = AnswerCenter.shared.inProgress(kind: .ask) else { return }
        let q = pending.question ?? ""
        if question.isEmpty { question = q }
        asking = true
        error = nil
        resumeTask?.cancel()
        resumeTask = Task {
            defer {
                asking = false
                resumeTask = nil
            }
            do {
                let data = try await AnswerCenter.shared.resume(record: pending, cancelOnTaskCancel: false)
                guard isVisible else { return }
                let decoded: ServerAPI.AskAnswer = try ServerAPI.decodeResponse(data: data, statusCode: 200)
                let resolved = AskSource.resolve(decoded, context: context)
                AnswerCenter.shared.consumeFinished(id: pending.id)
                withAnimation {
                    replies.insert(Reply(question: q, answer: resolved.answer, used: Array(resolved.used.prefix(8))), at: 0)
                }
                if typed == q { question = "" }
            } catch is CancellationError {
            } catch {
                guard isVisible else { return }
                self.error = error.localizedDescription
            }
        }
    }

    private func ask() async {
        let q = typed
        guard !q.isEmpty, !asking else { return }
        focused = false
        asking = true
        error = nil
        defer { asking = false }
        do {
            let a = try await AskSource.ask(q, context: context)
            guard isVisible else { return }
            _ = AnswerCenter.shared.takeFinished(kind: .ask)
            withAnimation { replies.insert(Reply(question: q, answer: a.answer, used: Array(a.used.prefix(8))), at: 0) }
            // keep a follow-up typed while it was answering
            if typed == q { question = "" }
        } catch {
            guard isVisible else { return }
            self.error = error.localizedDescription
        }
    }
}
