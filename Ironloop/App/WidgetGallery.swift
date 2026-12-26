import SwiftData
import SwiftUI
import WidgetKit

/// Every widget at its real size, drawn from the same snapshot the widgets read. Only shown
/// for UI tests (-widgetGallery), so CI screenshots show the widgets without a Home Screen.
struct WidgetGallery: View {
    @Environment(\.modelContext) private var context
    @State private var snapshot: WidgetSnapshot?

    private let small = CGSize(width: 170, height: 170)
    private let medium = CGSize(width: 364, height: 170)
    private let large = CGSize(width: 364, height: 382)

    var body: some View {
        ScrollView {
            if let s = snapshot {
                let now = Date()
                VStack(alignment: .leading, spacing: 22) {
                    section("Today") {
                        tile(medium) { TodayWidgetView(snapshot: s, date: now, family: .systemMedium) }
                        tile(large) { TodayWidgetView(snapshot: s, date: now, family: .systemLarge) }
                    }
                    .accessibilityIdentifier("gallery.today")
                    section("Meds") {
                        HStack(spacing: 16) {
                            tile(small) { MedsWidgetView(snapshot: s, date: now, family: .systemSmall) }
                            tile(small) { GymWidgetView(snapshot: s, family: .systemSmall) }
                        }
                        tile(medium) { MedsWidgetView(snapshot: s, date: now, family: .systemMedium) }
                    }
                    .accessibilityIdentifier("gallery.meds")
                    section("Lists and habits") {
                        HStack(spacing: 16) {
                            tile(small) { ListWidgetView(snapshot: s, listKey: "shopping", family: .systemSmall) }
                            tile(small) { HabitsWidgetView(snapshot: s, date: now, family: .systemSmall) }
                        }
                        tile(medium) { ListWidgetView(snapshot: s, listKey: "todo", family: .systemMedium) }
                        tile(medium) { HabitsWidgetView(snapshot: s, date: now, family: .systemMedium) }
                    }
                    .accessibilityIdentifier("gallery.lists")
                    section("Workout, dues, countdown, air") {
                        tile(medium) { GymWidgetView(snapshot: s, family: .systemMedium) }
                        HStack(spacing: 16) {
                            tile(small) { DuesWidgetView(snapshot: s, date: now, family: .systemSmall) }
                            tile(small) { CountdownWidgetView(snapshot: s, date: now, family: .systemSmall) }
                        }
                        HStack(spacing: 16) {
                            tile(small) { AirWidgetView(snapshot: s, date: now, family: .systemSmall) }
                            tile(small) { ListWidgetView(snapshot: s, listKey: "todo", family: .systemSmall) }
                        }
                        tile(medium) { DuesWidgetView(snapshot: s, date: now, family: .systemMedium) }
                    }
                    .accessibilityIdentifier("gallery.more")
                    section("Meals") {
                        HStack(spacing: 16) {
                            tile(small) { MealsWidgetView(snapshot: s, date: now, family: .systemSmall) }
                            accessory(CGSize(width: 162, height: 72)) { MealsWidgetView(snapshot: s, date: now, family: .accessoryRectangular) }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(.black, in: RoundedRectangle(cornerRadius: 14))
                        }
                        tile(medium) { MealsWidgetView(snapshot: s, date: now, family: .systemMedium) }
                    }
                    .accessibilityIdentifier("gallery.meals")
                    section("Lock Screen") {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 14) {
                                accessory(CGSize(width: 72, height: 72)) { MedsWidgetView(snapshot: s, date: now, family: .accessoryCircular) }
                                accessory(CGSize(width: 72, height: 72)) { CountdownWidgetView(snapshot: s, date: now, family: .accessoryCircular) }
                                accessory(CGSize(width: 72, height: 72)) { AirWidgetView(snapshot: s, date: now, family: .accessoryCircular) }
                            }
                            HStack(spacing: 14) {
                                accessory(CGSize(width: 172, height: 76)) { MedsWidgetView(snapshot: s, date: now, family: .accessoryRectangular) }
                                accessory(CGSize(width: 172, height: 76)) { GymWidgetView(snapshot: s, family: .accessoryRectangular) }
                            }
                            HStack(spacing: 14) {
                                accessory(CGSize(width: 172, height: 76)) { DuesWidgetView(snapshot: s, date: now, family: .accessoryRectangular) }
                                accessory(CGSize(width: 172, height: 76)) { CountdownWidgetView(snapshot: s, date: now, family: .accessoryRectangular) }
                            }
                            accessory(CGSize(width: 300, height: 26)) { MedsWidgetView(snapshot: s, date: now, family: .accessoryInline) }
                            RestLockScreenView(workout: "Full body A",
                                               state: .init(ends: now.addingTimeInterval(95), next: "Goblet Squat · set 2 of 3"))
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                                .environment(\.colorScheme, .dark)
                        }
                        .padding(16)
                        .background(LinearGradient(colors: [.indigo, .black], startPoint: .top, endPoint: .bottom),
                                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("gallery.lock")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color(.systemGroupedBackground))
        .environment(\.widgetGallery, true)
        .onAppear { snapshot = WidgetSync.snapshot(context: context) }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).foregroundStyle(.secondary)
            content()
        }
    }

    private func tile<C: View>(_ size: CGSize, @ViewBuilder _ content: () -> C) -> some View {
        content()
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
    }

    private func accessory<C: View>(_ size: CGSize, @ViewBuilder _ content: () -> C) -> some View {
        content()
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)
            .foregroundStyle(.white)
    }
}
