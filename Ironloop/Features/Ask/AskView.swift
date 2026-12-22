import SwiftData
import SwiftUI

/// One question over everything you've logged, answered by Claude through your server, with the
/// entries it used. The Vault is never part of it.
struct AskView: View {
    @Environment(\.modelContext) private var context

    private struct Reply: Identifiable {
        let id = UUID()
        var question: String
        var answer: String
        var used: [AskEntry]
    }

    @State private var question = ""
    @State private var replies: [Reply] = []
    @State private var asking = false
    @State private var error: String?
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
                        TextField("Ask about anything you've logged…", text: $question, axis: .vertical)
                            .lineLimit(2...5)
                            .focused($focused)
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
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange).padding(.horizontal, 4)
                }
                if replies.isEmpty {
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
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
    }

    private func reply(_ r: Reply) -> some View {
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
        return NavigationLink {
            if let module { ModuleScreen(module: module) } else { CaptureView() }
        } label: {
            HStack(spacing: 12) {
                IconBadge(symbol: module?.symbol ?? "tray.full.fill", tint: module?.tint ?? .pink, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(e.text).font(.footnote).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading)
                    if let d = e.date { Text(d.formatted(.dateTime.day().month(.abbreviated).year())).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func ask() async {
        let q = typed
        guard !q.isEmpty, !asking else { return }
        focused = false
        asking = true
        error = nil
        defer { asking = false }
        let all = AskSource.entries(context)
        let sent = AskLogic.fit(all)
        do {
            let a = try await ServerAPI.ask(q, entries: sent, coverage: AskLogic.coverage(all: all, sent: sent, areas: AskSource.areas, stamp: AskStamp.day))
            let used = a.used.compactMap { id in sent.first { $0.id == id } }
            withAnimation { replies.insert(Reply(question: q, answer: a.answer, used: Array(used.prefix(8))), at: 0) }
            question = ""
        } catch {
            self.error = error.localizedDescription
        }
    }
}
