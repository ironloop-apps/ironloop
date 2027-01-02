import SwiftUI

/// The shelf: this week's issue large, the earlier ones under it.
struct MagazineView: View {
    @ObservedObject private var store = MagazineStore.shared
    @State private var open: MagazineIssue?
    @State private var width: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    private var wide: Bool { width > 640 && !typeSize.isAccessibilitySize }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                if let latest = store.issues.first {
                    current(latest)
                    let earlier = store.issues.dropFirst()
                    if !earlier.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Earlier").font(.title2.bold())
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 190 : 150), spacing: 18, alignment: .top)], alignment: .leading, spacing: 24) {
                                ForEach(earlier) { issue in small(issue) }
                            }
                        }
                    }
                    if let problem = store.problem {
                        Text(problem).font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    empty
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { width = g.size.width }
                    .onChange(of: g.size.width) { _, w in width = w }
            })
        }
        .moduleBackground()
        .navigationTitle("Magazine")
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await store.refresh() }
        .task(id: DayClock.shared.now) { await store.refreshIfOld() }
        .fullScreenCover(item: $open) { MagazineReader(issue: $0) }
    }

    @ViewBuilder
    private func current(_ issue: MagazineIssue) -> some View {
        let cover = Button { open = issue } label: { MagazineCover(issue: issue, large: true) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("magazine.current")
        if wide {
            HStack(alignment: .top, spacing: 32) {
                cover.frame(width: min(380, width * 0.46))
                about(issue).padding(.top, 8)
            }
        } else {
            VStack(alignment: .leading, spacing: 20) {
                cover.frame(maxWidth: 420)
                about(issue)
            }
        }
    }

    private func about(_ issue: MagazineIssue) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if wide || typeSize.isAccessibilitySize {
                Text(issue.title).font(.system(.largeTitle, design: .serif, weight: .semibold))
                Text(issue.deck).font(.system(.title3, design: .serif)).foregroundStyle(.secondary)
            }
            Text("Also inside").font(.headline).padding(.top, wide ? 12 : 0)
            Text(issue.inside).foregroundStyle(.secondary)
            Text("About \(issue.minutes) minutes").font(.subheadline).foregroundStyle(.secondary)
            Button { open = issue } label: {
                Text(issue.started ? "Continue" : issue.read ? "Read again" : "Read").frame(minWidth: 120)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(Module.magazine.tint)
            .padding(.top, 8)
            .accessibilityIdentifier("magazine.read")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func small(_ issue: MagazineIssue) -> some View {
        Button { open = issue } label: {
            VStack(alignment: .leading, spacing: 8) {
                MagazineCover(issue: issue, large: false)
                if let day = issue.day {
                    Text(day, format: .dateTime.day().month(.wide)).font(.subheadline.weight(.medium))
                }
                Text(issue.started ? "Half read" : issue.read ? "Read" : "Not read yet").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("magazine.issue.\(issue.number)")
    }

    private var empty: some View {
        VStack(spacing: 16) {
            IconBadge(symbol: Module.magazine.symbol, tint: Module.magazine.tint, size: 72)
            if store.loading {
                ProgressView()
            } else {
                Text(store.problem ?? "A new issue comes every Sunday. The first one will be here then.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                if store.problem != nil {
                    Button("Try again") { Task { await store.refresh() } }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

/// An issue's front, in its own colours.
struct MagazineCover: View {
    let issue: MagazineIssue
    let large: Bool

    var body: some View {
        let ink = Color(magazine: issue.ink)
        Color(magazine: issue.color)
            .aspectRatio(0.75, contentMode: .fit)
            .overlay {
                VStack(alignment: .leading, spacing: large ? 12 : 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Sunday").font(.system(size: large ? 30 : 16, weight: .bold, design: .serif))
                        Spacer(minLength: 4)
                        Text("No. \(issue.number)").font(.system(size: large ? 15 : 11, weight: .medium))
                    }
                    Rectangle().frame(height: large ? 2 : 1).opacity(0.5)
                    Spacer(minLength: 0)
                    Text(issue.title)
                        .font(.system(size: large ? 42 : 20, weight: .semibold, design: .serif))
                        .minimumScaleFactor(0.6)
                    if large {
                        Text(issue.deck).font(.system(size: 18, design: .serif)).opacity(0.85).minimumScaleFactor(0.7)
                    }
                }
                .multilineTextAlignment(.leading)
                .foregroundStyle(ink)
                .padding(large ? 24 : 14)
            }
            .clipShape(RoundedRectangle(cornerRadius: large ? 14 : 9, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: large ? 14 : 6, y: large ? 8 : 3)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("No. \(issue.number), \(issue.title)" + (large ? ". \(issue.deck)" : ""))
    }
}

extension Color {
    init(magazine hex: String) {
        let c = MagazineShelf.rgb(hex) ?? (0.2, 0.2, 0.2)
        self.init(red: c.0, green: c.1, blue: c.2)
    }
}
