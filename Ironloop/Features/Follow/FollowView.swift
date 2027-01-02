import SwiftUI

/// The followed subjects, those with news first.
struct FollowView: View {
    @ObservedObject private var store = FollowStore.shared
    @State private var adding = false
    @State private var leaving: FollowedSubject?
    @State private var refused: String?

    var body: some View {
        List {
            if store.subjects.isEmpty {
                Section { empty }.listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(store.subjects) { s in
                        NavigationLink { FollowSubjectView(id: s.id) } label: { row(s) }
                            .accessibilityIdentifier("follow.\(s.id)")
                            .swipeActions {
                                Button("Stop", systemImage: "xmark", role: .destructive) { leaving = s }
                            }
                    }
                } footer: {
                    Text(store.problem ?? "Looked at every morning.")
                }
            }
        }
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity)
        .moduleBackground()
        .scrollContentBackground(.hidden)
        .navigationTitle("Follow")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Follow a subject", systemImage: "plus") { adding = true }.accessibilityIdentifier("follow.add")
            }
        }
        .refreshable { await store.refresh() }
        .task(id: DayClock.shared.now) { await store.refreshIfOld() }
        // A new subject is ready after a few minutes: shown then without a pull.
        .task(id: store.busy) {
            while !Task.isCancelled, store.busy {
                try? await Task.sleep(for: .seconds(15))
                if !Task.isCancelled { await store.refresh() }
            }
        }
        .sheet(isPresented: $adding) { FollowAddSheet() }
        .stopFollowing($leaving, refused: $refused)
    }

    private func row(_ s: FollowedSubject) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle().fill(s.fresh.isEmpty ? .clear : Module.follow.tint).frame(width: 10, height: 10)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(s.name).font(.headline)
                Text(FollowLogic.line(s)).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            }
            Spacer(minLength: 0)
            if s.checking || s.starting { ProgressView() }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((s.fresh.isEmpty ? "" : "New. ") + s.name + ". " + FollowLogic.line(s))
    }

    private var empty: some View {
        VStack(spacing: 16) {
            IconBadge(symbol: Module.follow.symbol, tint: Module.follow.tint, size: 72)
            if store.loading {
                ProgressView()
            } else {
                Text(store.problem ?? "Name a subject, and each morning its page says what really changed. Every line comes with the words it stands on.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                Button(store.problem == nil ? "Follow a subject" : "Try again") {
                    if store.problem == nil { adding = true } else { Task { await store.refresh() } }
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(Module.follow.tint)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }
}

private extension View {
    func stopFollowing(_ leaving: Binding<FollowedSubject?>, refused: Binding<String?>, then: @escaping () -> Void = {}) -> some View {
        alert("Stop following?", isPresented: .init { leaving.wrappedValue != nil } set: { if !$0 { leaving.wrappedValue = nil } }, presenting: leaving.wrappedValue) { s in
            Button("Stop following", role: .destructive) {
                Task {
                    do {
                        try await FollowStore.shared.remove(s.id)
                        then()
                    } catch { refused.wrappedValue = error.localizedDescription }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { s in
            Text("\(s.name) and everything found out about it is deleted.")
        }
        .alert("That didn't work", isPresented: .init { refused.wrappedValue != nil } set: { if !$0 { refused.wrappedValue = nil } }) {
            Button("OK") {}
        } message: {
            Text(refused.wrappedValue ?? "")
        }
    }
}

/// One subject: what is new, where it stands, how it got there.
struct FollowSubjectView: View {
    let id: String
    @ObservedObject private var store = FollowStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var leaving: FollowedSubject?
    @State private var refused: String?
    @State private var page: FollowPage?

    var body: some View {
        ScrollView {
            if let s = store.subjects.first(where: { $0.id == id }) {
                content(s)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
        }
        .moduleBackground()
        .navigationTitle(store.subjects.first { $0.id == id }?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("More", systemImage: "ellipsis") {
                    Button("Stop following", systemImage: "xmark", role: .destructive) { leaving = store.subjects.first { $0.id == id } }
                }
                .accessibilityIdentifier("follow.more")
            }
        }
        .refreshable { await store.refresh() }
        .task(id: DayClock.shared.now) { await store.refreshIfOld() }
        .stopFollowing($leaving, refused: $refused) { dismiss() }
        .sheet(item: $page) { p in SafariPage(url: p.url).ignoresSafeArea() }
    }

    @ViewBuilder
    private func content(_ s: FollowedSubject) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 10) {
                Text(s.name).font(.system(.largeTitle, design: .serif, weight: .semibold))
                if let gist = s.gist, !gist.isEmpty {
                    Text(gist).font(.system(.title3, design: .serif))
                }
                Text(looked(s)).font(.footnote).foregroundStyle(.secondary)
            }
            if !s.fresh.isEmpty {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(s.fresh, id: \.at) { u in
                        part(FollowTime.date(u.at).map { "New, " + FollowTime.dayWithin($0) } ?? "New", u.lines, accent: true)
                    }
                    Button { withAnimation { store.markRead(s.id) } } label: { Text("I've read this").frame(minWidth: 140) }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                        .tint(Module.follow.tint)
                        .accessibilityIdentifier("follow.read")
                }
            }
            part("What to watch for", s.rest(s.watch))
            part("Disputed", s.rest(s.disputed))
            part("The story so far", s.rest(s.story))
            if !s.older.isEmpty {
                DisclosureGroup("Earlier changes") {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(s.older, id: \.at) { u in
                            part(FollowTime.date(u.at).map { FollowTime.day($0) } ?? "Earlier", u.lines)
                        }
                    }
                    .padding(.top, 14)
                }
                .font(.headline)
                .tint(Module.follow.tint)
            }
        }
    }

    private func looked(_ s: FollowedSubject) -> String {
        if s.checking || s.starting { return "Looking now. It takes a few minutes." }
        if let e = s.error, !e.isEmpty { return e }
        guard let at = FollowTime.date(s.checked) else { return "Not looked at yet" }
        return "Looked \(FollowTime.dayWithin(at)), \(at.formatted(date: .omitted, time: .shortened))" + (s.fresh.isEmpty ? ". Nothing new." : "")
    }

    @ViewBuilder
    private func part(_ title: String, _ lines: [FollowedSubject.Line], accent: Bool = false) -> some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(title).font(.headline).foregroundStyle(accent ? Module.follow.tint : .primary)
                VStack(spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.element.key) { i, line in
                        FollowLineView(line: line) { page = $0 }
                        if i < lines.count - 1 { Divider().padding(.leading, 18) }
                    }
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        }
    }
}

struct FollowPage: Identifiable {
    let url: URL
    var id: URL { url }
}

/// A fact. Tapped, it shows the words it stands on and the page they are from.
private struct FollowLineView: View {
    let line: FollowedSubject.Line
    let open: (FollowPage) -> Void
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.snappy) { shown.toggle() } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let w = line.when, !w.isEmpty { Text(w).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary) }
                        Text(line.text).font(.body).foregroundStyle(.primary).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(shown ? 180 : 0)).accessibilityHidden(true)
                }
                .padding(18)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(shown ? "Hides where this is from" : "Shows where this is from")
            .accessibilityIdentifier("follow.line")
            if shown {
                VStack(alignment: .leading, spacing: 10) {
                    Text("“\(line.quote)”").font(.system(.callout, design: .serif)).italic().foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    if let url = URL(string: line.source.url), ["http", "https"].contains(url.scheme?.lowercased()) {
                        Button { open(FollowPage(url: url)) } label: {
                            Label(where_, systemImage: "safari").font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                        }
                        .tint(Module.follow.tint)
                        .accessibilityIdentifier("follow.source")
                    }
                }
                .padding([.horizontal, .bottom], 18)
                .padding(.top, -8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var where_: String {
        let name = line.source.title.isEmpty ? FollowTime.host(line.source.url) : line.source.title
        guard let d = FollowTime.date(line.source.published) else { return name }
        return name + ", " + d.formatted(.dateTime.day().month().year())
    }
}

private struct FollowAddSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var busy = false
    @State private var problem: String?
    @FocusState private var typing: Bool

    private var words: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("The new metro line to the airport", text: $name, axis: .vertical)
                        .focused($typing)
                        .onChange(of: name) { _, v in if v.count > 200 { name = String(v.prefix(200)) } }
                        .accessibilityIdentifier("follow.name")
                } footer: {
                    Text(problem ?? "Something that goes on for weeks: a case, a law, a building, a launch. The first look takes a few minutes, and you can close the app.")
                        .foregroundStyle(problem == nil ? Color.secondary : .red)
                }
            }
            .navigationTitle("Follow a subject")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", role: .cancel) { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button("Follow") { add() }.disabled(words.count < 3).accessibilityIdentifier("follow.save")
                    }
                }
            }
            .onAppear { typing = true }
        }
        .presentationDetents([.medium, .large])
        .interactiveDismissDisabled(busy)
    }

    private func add() {
        busy = true
        problem = nil
        Task {
            do {
                try await FollowStore.shared.add(words)
                dismiss()
            } catch { problem = error.localizedDescription }
            busy = false
        }
    }
}
