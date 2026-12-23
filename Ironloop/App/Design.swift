import SwiftUI

/// Every module the app can show on Home. Only `isLive` modules appear.
enum Module: String, CaseIterable, Identifiable, Hashable {
    case gym, body, habits, meds, health, medCabinet, emergency, dues, meals, recipes, homeCabinet, vault, countdowns, goals, air

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gym: "Gym"
        case .meds: "Meds"
        case .dues: "Dues"
        case .vault: "Vault"
        case .habits: "Habits"
        case .countdowns: "Countdowns"
        case .goals: "Goals"
        case .emergency: "Emergency"
        case .air: "Air"
        case .medCabinet: "Medicine cabinet"
        case .homeCabinet: "Home cabinet"
        case .health: "Health records"
        case .body: "Body"
        case .recipes: "Recipes"
        case .meals: "Meals"
        }
    }

    var section: HomeSection {
        switch self {
        case .meds, .health, .medCabinet, .emergency: .medical
        case .gym, .body, .habits: .fitness
        case .dues: .money
        case .homeCabinet, .recipes, .meals: .home
        case .vault, .countdowns, .goals, .air: .personal
        }
    }

    var symbol: String {
        switch self {
        case .gym: "dumbbell.fill"
        case .meds: "pills.fill"
        case .dues: "creditcard.fill"
        case .vault: "lock.shield.fill"
        case .habits: "checkmark.seal.fill"
        case .countdowns: "hourglass"
        case .goals: "flag.checkered"
        case .emergency: "cross.case.fill"
        case .air: "aqi.medium"
        case .medCabinet: "cross.vial.fill"
        case .homeCabinet: "shippingbox.fill"
        case .health: "list.clipboard.fill"
        case .body: "figure"
        case .recipes: "book.closed.fill"
        case .meals: "fork.knife"
        }
    }

    var tint: Color {
        switch self {
        case .gym: .orange
        case .meds: .teal
        case .dues: .indigo
        case .vault: Color(red: 0.2, green: 0.38, blue: 0.68)
        case .habits: .green
        case .countdowns: .purple
        case .goals: Color(red: 0.78, green: 0.53, blue: 0.0) // gold: plain yellow can't be read on white
        case .emergency: .red
        case .air: .cyan
        case .medCabinet: .mint
        case .homeCabinet: .brown
        case .health: .pink
        case .body: .blue
        case .recipes: Color(red: 0.8, green: 0.36, blue: 0.22)
        case .meals: Color(red: 0.36, green: 0.62, blue: 0.2)
        }
    }

    /// Modules that are built. Others stay hidden so Home never shows placeholders.
    var isLive: Bool { [.gym, .body, .habits, .meds, .health, .medCabinet, .homeCabinet, .meals, .recipes, .dues, .countdowns, .emergency, .goals, .air, .vault].contains(self) }

    static var live: [Module] { allCases.filter(\.isLive) }

    /// Modules switched off in Settings, stored as comma-separated raw values.
    static let hiddenKey = "home.hidden"

    static func hidden(_ raw: String) -> Set<Module> {
        Set(raw.split(separator: ",").compactMap { Module(rawValue: String($0)) })
    }

    static func hiddenRaw(_ set: Set<Module>) -> String {
        allCases.filter(set.contains).map(\.rawValue).joined(separator: ",")
    }
}

/// Groups of modules on Home.
enum HomeSection: String, CaseIterable, Identifiable {
    case medical, fitness, money, home, personal

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Rounded card surface used across modules.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

/// Small rounded icon tile tinted with a module colour.
struct IconBadge: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
    }
}

/// Capsule chip for short labels such as muscles.
struct Chip: View {
    let text: String
    var tint: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint == .secondary ? Color.primary : tint)
    }
}

extension View {
    /// Caps a screen's content width on a very wide iPad window, centred. Wide enough that beside
    /// the sidebar it fills the column and lines up with the large title. No effect on iPhone.
    func readableColumn(_ width: CGFloat = 1000) -> some View {
        frame(maxWidth: width).frame(maxWidth: .infinity)
    }

    /// Standard background for module screens.
    func moduleBackground() -> some View {
        background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
}

/// Coming back from a result to a search screen keeps the keyboard down, like Apple's apps:
/// your search and its results stay, but the field isn't focused again. Put it right after
/// `.searchable`.
///
/// iOS brings the keyboard back if the search field was focused when you left, so it's
/// closed as the screen goes, and again just after you come back in case iOS restores it.
private struct SearchStaysDown: ViewModifier {
    @State private var away = false

    func body(content: Content) -> some View {
        content
            .onDisappear {
                away = true
                Keyboard.close()
            }
            .onAppear {
                guard away else { return }
                away = false
                for delay in [0.05, 0.4, 0.8] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { Keyboard.close() }
                }
            }
    }

}

enum Keyboard {
    /// Closes the keyboard wherever it is. Search results call this before opening a result:
    /// iOS reopens the keyboard on return if the search field still had it when you left.
    static func close() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

extension View {
    func searchKeyboardStaysDown() -> some View { modifier(SearchStaysDown()) }
}

/// Icon and text side by side, for centred buttons inside a List or Form. A `Label` there
/// keeps a column for its icon, which pushes the text off centre.
struct CenteredLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(title)
        }
    }
}
