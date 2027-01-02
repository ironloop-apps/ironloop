import SwiftUI
import UIKit

/// Every module the app can show on Home. Only `isLive` modules appear.
enum Module: String, CaseIterable, Identifiable, Hashable {
    case gym, body, habits, meds, health, medCabinet, emergency, dues, meals, recipes, homeCabinet, magazine, follow, week, vault, countdowns, goals, air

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
        case .week: "Check-in"
        case .magazine: "Magazine"
        case .follow: "Follow"
        }
    }

    var section: HomeSection {
        switch self {
        case .meds, .health, .medCabinet, .emergency: .medical
        case .gym, .body, .habits: .fitness
        case .dues: .money
        case .homeCabinet, .recipes, .meals: .home
        case .magazine, .follow: .reading
        case .week, .vault, .countdowns, .goals, .air: .personal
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
        case .week: "calendar.badge.checkmark"
        case .magazine: "magazine.fill"
        case .follow: "newspaper.fill"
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
        case .week: Color(red: 0.5, green: 0.42, blue: 0.74)
        case .magazine: Color(red: 0.72, green: 0.24, blue: 0.32)
        case .follow: Color(red: 0.14, green: 0.45, blue: 0.5)
        }
    }

    /// Modules that are built. Others stay hidden so Home never shows placeholders.
    var isLive: Bool { [.gym, .body, .habits, .meds, .health, .medCabinet, .homeCabinet, .meals, .recipes, .dues, .countdowns, .emergency, .goals, .air, .vault, .week, .magazine, .follow].contains(self) }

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
    case medical, fitness, money, home, reading, personal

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

/// Cards below each other on a phone and beside each other where there is room, each under the
/// shorter column. The largest letters keep the whole width.
struct SideBySide<Content: View>: View {
    var spacing: CGFloat = 18
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var letters

    var body: some View {
        ColumnsLayout(spacing: spacing, most: letters.isAccessibilitySize ? 1 : 2) { content }
            .frame(maxWidth: .infinity)
    }
}

private struct ColumnsLayout: Layout {
    let spacing: CGFloat
    let most: Int
    /// A column is never narrower than a card on a phone.
    private let least: CGFloat = 320

    private func places(_ width: CGFloat, _ subviews: Subviews) -> (rects: [CGRect], height: CGFloat) {
        let count = max(1, min(most, subviews.count, Int((width + spacing) / (least + spacing))))
        let column = max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
        var bottoms = [CGFloat](repeating: 0, count: count)
        let rects = subviews.map { view in
            let height = view.sizeThatFits(ProposedViewSize(width: column, height: nil)).height
            // The first of equal ones, so that two cards of a kind stay in reading order.
            let at = bottoms.indices.min { bottoms[$0] < bottoms[$1] - 1 } ?? 0
            let top = bottoms[at] == 0 ? 0 : bottoms[at] + spacing
            bottoms[at] = top + height
            return CGRect(x: CGFloat(at) * (column + spacing), y: top, width: column, height: height)
        }
        return (rects, bottoms.max() ?? 0)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? least
        return CGSize(width: width, height: places(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, rect) in zip(subviews, places(bounds.width, subviews).rects) {
            view.place(at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY), proposal: ProposedViewSize(rect.size))
        }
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
/// closed as the screen goes, and again briefly after you come back unless the user already
/// interacted with search or typed into a field.
private struct SearchStaysDown: ViewModifier {
    @State private var away = false
    @State private var closeTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onDisappear {
                away = true
                closeTask?.cancel()
                closeTask = nil
                Keyboard.close()
            }
            .onAppear {
                guard away else { return }
                away = false
                let token = Keyboard.interactionToken
                Keyboard.close()
                closeTask?.cancel()
                closeTask = Task { @MainActor in
                    for delay in [50, 350, 400] {
                        try? await Task.sleep(for: .milliseconds(delay))
                        guard !Task.isCancelled, Keyboard.interactionToken == token else { return }
                        Keyboard.close()
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)) { _ in
                Keyboard.userDidInteract()
                closeTask?.cancel()
                closeTask = nil
            }
    }
}

@MainActor
enum Keyboard {
    private(set) static var interactionToken: UInt64 = 0

    /// Records user interaction with a text field or search shortcut so a pending
    /// post-navigation keyboard close does not dismiss newly focused search.
    static func userDidInteract() {
        interactionToken &+= 1
    }

    /// Closes the keyboard wherever it is. Search results call this before opening a result:
    /// iOS reopens the keyboard on return if the search field still had it when you left.
    static func close() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// What is in front in the window you're using.
@MainActor
enum Front {
    /// The sheet or dialog on top, or the main screen.
    static var controller: UIViewController? {
        var top = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        // An open search is "presented" too, but its field sits on the screen under it.
        while let next = top?.presentedViewController, !(next is UISearchController), !next.isBeingDismissed { top = next }
        return top
    }

    /// An alert or a "Delete this?" question is waiting for an answer.
    static var asksSomething: Bool { controller is UIAlertController }
}

@MainActor
enum SearchFocus {
    /// Focuses the visible search field without clearing existing search text when already
    /// active, or activates `.searchable(isPresented:)` otherwise.
    static func focus(isPresented: Binding<Bool>) {
        Keyboard.userDidInteract()
        if isPresented.wrappedValue, focusVisibleSearchBar() {
            return
        }
        isPresented.wrappedValue = true
        DispatchQueue.main.async {
            _ = focusVisibleSearchBar()
        }
    }

    private static func focusVisibleSearchBar() -> Bool {
        // Only on the sheet in front, never in a search field it covers.
        guard let view = Front.controller?.view, let bar = findSearchBar(in: view) else { return false }
        return bar.searchTextField.becomeFirstResponder()
    }

    private static func findSearchBar(in view: UIView) -> UISearchBar? {
        if let bar = view as? UISearchBar, !bar.isHidden, bar.alpha > 0.01, bar.window != nil {
            return bar
        }
        for sub in view.subviews {
            if let found = findSearchBar(in: sub) { return found }
        }
        return nil
    }
}

struct CommandAction {
    let title: String
    let perform: @MainActor () -> Void

    @MainActor
    func run() {
        guard !Front.asksSomething else { return }
        perform()
    }
}

private struct NewItemCommandKey: FocusedValueKey {
    typealias Value = CommandAction
}

private struct FindCommandKey: FocusedValueKey {
    typealias Value = CommandAction
}

extension FocusedValues {
    var newItemAction: CommandAction? {
        get { self[NewItemCommandKey.self] }
        set { self[NewItemCommandKey.self] = newValue }
    }

    var findAction: CommandAction? {
        get { self[FindCommandKey.self] }
        set { self[FindCommandKey.self] = newValue }
    }
}

/// Sheets opened from deep inside a screen, which the screen itself doesn't know about: its
/// shortcuts must rest while one is open.
@MainActor
final class ModalState: ObservableObject {
    static let shared = ModalState()
    @Published fileprivate(set) var openCount = 0
    @Published fileprivate(set) var unsavedCount = 0
}

private struct CountsAsModal: ViewModifier {
    let active: Bool
    @State private var counted = false

    func body(content: Content) -> some View {
        content
            .onAppear { sync(active) }
            .onChange(of: active) { _, now in sync(now) }
            .onDisappear { sync(false) }
    }

    private func sync(_ now: Bool) {
        guard now != counted else { return }
        counted = now
        ModalState.shared.openCount += now ? 1 : -1
    }
}

/// Tracks whether an edited form has unsaved changes and asks before a deep link tears it down.
private struct UnsavedFormGuard: ViewModifier {
    let hasChanges: Bool
    let canAsk: Bool
    let onDiscard: () -> Void
    @State private var counted = false

    private var asksToLeave: Bool {
        hasChanges && canAsk && DeepLink.shared.confirmDuringForm != nil
    }

    func body(content: Content) -> some View {
        content
            .onAppear { sync(hasChanges) }
            .onChange(of: hasChanges) { _, dirty in sync(dirty) }
            .onDisappear {
                sync(false)
                DeepLink.shared.flushAfterForm()
            }
            .confirmationDialog(
                "Discard Changes?",
                isPresented: Binding(
                    get: { asksToLeave },
                    // After the button's own action, in whichever order SwiftUI calls the two.
                    set: { if !$0 && canAsk { Task { @MainActor in DeepLink.shared.dialogDismissedDuringForm() } } }
                ),
                titleVisibility: .visible,
                presenting: DeepLink.shared.confirmDuringForm
            ) { _ in
                Button("Discard Changes", role: .destructive) {
                    DeepLink.shared.confirmLeaveDuringForm()
                    onDiscard()
                }
                Button("Keep Editing", role: .cancel) {
                    DeepLink.shared.cancelFormSwitch()
                }
            } message: { target in
                Text("Opening \(DeepLink.title(for: target)) will close this form without saving.")
            }
    }

    private func sync(_ dirty: Bool) {
        guard dirty != counted else { return }
        counted = dirty
        ModalState.shared.unsavedCount += dirty ? 1 : -1
    }
}

extension KeyboardShortcut {
    /// ⌘Return. Plain Return belongs to the field you're typing in: it must not save a half-filled form.
    static let save = KeyboardShortcut(.return, modifiers: .command)
}

@MainActor
struct IronloopCommands: Commands {
    @FocusedValue(\.newItemAction) private var newItem
    @FocusedValue(\.findAction) private var find
    @ObservedObject private var backup = BackupManager.shared
    @ObservedObject private var modals = ModalState.shared

    private var blocked: Bool { backup.restoreReady || modals.openCount > 0 || Front.asksSomething }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button(newItem?.title ?? "New") { newItem?.run() }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(blocked || newItem == nil)
        }
        CommandGroup(after: .textEditing) {
            Button(find?.title ?? "Search") { find?.run() }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(blocked || find == nil)
        }
    }
}

extension View {
    func searchKeyboardStaysDown() -> some View { modifier(SearchStaysDown()) }

    func shortcut(_ shortcut: KeyboardShortcut, when active: Bool) -> some View {
        keyboardShortcut(active ? shortcut : nil)
    }

    /// For a sheet or alert opened from a row or a button inside a screen: see `ModalState`.
    func countsAsModal(when active: Bool = true) -> some View { modifier(CountsAsModal(active: active)) }

    /// Keeps track of an edited form's unsaved changes and asks before a deep link closes it.
    func unsavedFormGuard(_ hasChanges: Bool, canAsk: Bool = true, onDiscard: @escaping () -> Void) -> some View {
        modifier(UnsavedFormGuard(hasChanges: hasChanges, canAsk: canAsk, onDiscard: onDiscard))
    }

    /// Submits a multi-line field on Return from a hardware keyboard while keeping Shift-Return
    /// for a new line and leaving the iPhone on-screen keyboard unchanged.
    func onReturnSubmit(_ action: @escaping () -> Void) -> some View {
        onKeyPress(phases: .down) { press in
            let otherModifiers = !press.modifiers.intersection([.command, .option, .control]).isEmpty
            guard CaptureRules.shouldSubmitOnReturn(
                isReturn: press.key == .return,
                hasShift: press.modifiers.contains(.shift),
                hasOtherModifiers: otherModifiers
            ) else {
                return .ignored
            }
            action()
            return .handled
        }
    }
}

/// Cancel button for editor sheets: dismisses immediately when unchanged, or asks
/// "Discard Changes?" anchored to the button when the form has unsaved edits.
struct EditorCancelButton: View {
    var title: String = "Cancel"
    let hasChanges: Bool
    @Binding var confirming: Bool
    var shortcutActive: Bool = true
    let onDiscard: () -> Void

    var body: some View {
        Button(title) {
            if hasChanges { confirming = true } else { onDiscard() }
        }
        .shortcut(.cancelAction, when: shortcutActive && !confirming)
        .confirmationDialog("Discard Changes?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive, action: onDiscard)
            Button("Keep Editing", role: .cancel) {}
        }
    }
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

/// A small symbol and its words inside a row. A `Label` there takes the list's own icon column, and moves away from the
/// lines around it.
struct RowNote: View {
    let text: String
    let symbol: String

    init(_ text: String, _ symbol: String) { self.text = text; self.symbol = symbol }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).accessibilityHidden(true)
            Text(text)
        }
    }
}

/// Small note under a long-wait progress indicator when the request continues in the background.
struct CarryOnNote: View {
    var body: some View {
        Text("You can leave the app. It carries on.")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}
