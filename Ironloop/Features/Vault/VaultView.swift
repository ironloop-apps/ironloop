import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import VisionKit

struct VaultView: View {
    @StateObject private var store = VaultStore()
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var askPasscode = false
    @State private var adding: VaultTier?
    @State private var opened: (VaultEntry, VaultTier)?
    @State private var captured = UIScreen.main.isCaptured
    @State private var isFront = false
    @State private var search = ""
    @State private var searching = false
    @State private var windowBox = WeakWindowBox()
    @StateObject private var idleWatcher = VaultIdleWatcher()

    private let tint = Module.vault.tint
    private var isCovered: Bool { phase != .active || captured }
    /// The field sits in the bar, above the cover: what you typed is taken out of it instead.
    private var shownSearch: Binding<String> {
        Binding(get: { isCovered ? "" : search }, set: { if !isCovered { search = $0 } })
    }

    var body: some View {
        let _ = DayClock.shared.now
        ZStack {
            if store.isUnlocked {
                content
                    .searchable(text: shownSearch, isPresented: $searching, prompt: "Name, number or note")
                    .searchKeyboardStaysDown()
                    // The keyboard learns nothing from it.
                    .keepsTypingPrivate()
                    .textInputAutocapitalization(.never)
            } else {
                locked
            }
            if isCovered {
                PrivacyCover()
            }
        }
        .moduleBackground()
        .navigationTitle("Vault")
        .navigationBarTitleDisplayMode(.large)
        .tint(tint)
        .toolbar {
            if store.isUnlocked {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Add to vault", systemImage: "plus") { adding = .normal }
                        if store.hiddenUnlocked {
                            Button("Add to hidden section", systemImage: "eye.slash") { adding = .hidden }
                        }
                    } label: { Image(systemName: "plus") }
                    .accessibilityIdentifier("vault.add")
                }
            }
        }
        .onChange(of: phase) { _, new in
            if new == .background {
                store.lock()
                askPasscode = false
            } else if new == .active {
                lockIfIdle()
            }
        }
        .onChange(of: store.isUnlocked) { _, unlocked in
            // Entries saved before reminders existed get their calendar entry now.
            if unlocked { VaultReminders.syncMissing(store.normal) }
            search = ""
            searching = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            captured = UIScreen.main.isCaptured
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)) { note in
            recordTypingActivity(in: note)
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification)) { note in
            recordTypingActivity(in: note)
        }
        .background(
            WindowProbe { w in
                windowBox.window = w
                if store.isAnyUnlocked { idleWatcher.attach(to: w) }
            }
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
        )
        .task(id: store.isAnyUnlocked) {
            guard store.isAnyUnlocked else {
                idleWatcher.stop()
                return
            }
            idleWatcher.touch()
            idleWatcher.attach(to: windowBox.window)
            while !Task.isCancelled, store.isAnyUnlocked {
                let delay = VaultLogic.nextCheckDelay(
                    hasUnsavedForm: store.hasUnsavedForm,
                    lastActivity: idleWatcher.lastActivity,
                    now: .now
                )
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                lockIfIdle()
            }
        }
        .onDisappear {
            store.lock()
            idleWatcher.stop()
        }
        .sheet(isPresented: $askPasscode) {
            PasscodeSheet(firstTime: !store.hasHiddenSection) { code in store.unlockHidden(passcode: code) }
                .presentationDetents([.medium])
        }
        .sheet(item: $adding, onDismiss: closeHidden) { tier in
            VaultEditView(store: store, tier: tier, entry: nil).vaultGate(store, tier)
        }
        .sheet(isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } }), onDismiss: closeHidden) {
            if let o = opened {
                VaultDetailView(store: store, entry: o.0, tier: o.1).vaultGate(store, o.1)
            }
        }
        .onAppear { isFront = true }
        .onDisappear { isFront = false }
        // Opening it is asking for it. Only then: not after Lock, and not when you come back to the app.
        .task {
            // Once the screen is there: the question holds everything up.
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled, phase == .active, !store.isUnlocked, store.error == nil,
                  !ProcessInfo.processInfo.arguments.contains("-uiTesting") else { return }
            store.unlock()
        }
        .focusedSceneValue(
            \.newItemAction,
            isFront && store.isUnlocked && !askPasscode && adding == nil && opened == nil
                ? CommandAction(title: "New vault entry") { adding = .normal }
                : nil
        )
    }

    /// Opened again only to finish what was on a sheet; the vault behind it is still locked.
    private func closeHidden() {
        if !store.isUnlocked { store.lockHidden() }
    }

    private func recordTypingActivity(in note: Notification) {
        guard store.isAnyUnlocked,
              let view = note.object as? UIView,
              let vaultWindow = windowBox.window,
              view.window === vaultWindow else { return }
        idleWatcher.touch()
    }

    private func lockIfIdle() {
        guard VaultLogic.shouldIdleLock(
            isUnlocked: store.isAnyUnlocked,
            hasUnsavedForm: store.hasUnsavedForm,
            lastActivity: idleWatcher.lastActivity,
            now: .now
        ) else { return }
        store.lock()
        askPasscode = false
    }

    private var locked: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 72))
                .foregroundStyle(tint.gradient)
            Text("Vault is locked").font(.title2.bold())
            Text("Documents and cards are encrypted on this \(Hardware.deviceWord). Only you can open them.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 30)
            Button {
                store.unlock()
            } label: {
                Label("Unlock", systemImage: "faceid").font(.headline).padding(.horizontal, 28).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("vault.unlock")
            if let error = store.error {
                Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center).padding(.horizontal)
            }
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var content: some View {
        let isSearching = !search.trimmingCharacters(in: .whitespaces).isEmpty
        let normal = store.normal.filter { TextFind.matches(search, in: $0.searchTexts) }
        let hidden = store.hidden.filter { TextFind.matches(search, in: $0.searchTexts) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !isSearching { header }
                if isSearching, normal.isEmpty, hidden.isEmpty {
                    ContentUnavailableView.search(text: search).padding(.top, 40)
                } else if VaultLogic.showsEmptyMain(normalCount: store.normal.count, isSearching: isSearching) {
                    Card { Text("Nothing here yet. Tap + to add a document or secure note.").foregroundStyle(.secondary) }
                } else if !normal.isEmpty {
                    grid(normal, tier: .normal)
                }
                if store.hiddenUnlocked, !isSearching || !hidden.isEmpty {
                    HStack {
                        Label("Hidden", systemImage: "eye.slash.fill").font(.title3.bold())
                        Spacer()
                        Button("Lock") { store.lockHidden() }.font(.subheadline.weight(.semibold))
                    }
                    .padding(.top, 8)
                    if store.hidden.isEmpty {
                        Card { Text("Hidden section is empty. Use + → Add to hidden section.").foregroundStyle(.secondary) }
                    } else {
                        grid(hidden, tier: .hidden)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .readableColumn()
        }
    }

    /// Long-pressing the header opens the hidden section. Nothing on screen says it exists.
    private var header: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: "lock.open.fill", tint: tint, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("Unlocked").font(.headline)
                Text("Locks when you leave the app").font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Lock") { store.lock() }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onLongPressGesture(minimumDuration: 1.2) {
            if !store.hiddenUnlocked { askPasscode = true }
        }
        .accessibilityIdentifier("vault.header")
    }

    private func grid(_ entries: [VaultEntry], tier: VaultTier) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 14) {
            ForEach(entries) { e in
                Button { Keyboard.close(); opened = (e, tier) } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        IconBadge(symbol: e.kind.symbol, tint: tier == .hidden ? .purple : tint, size: 40)
                        Text(e.title).font(.headline).foregroundStyle(.primary).lineLimit(2)
                        Text(subtitle(e)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func subtitle(_ e: VaultEntry) -> String {
        switch e.kind {
        case .card: return "•••• " + String((e.fields["number"] ?? "").filter(\.isNumber).suffix(4))
        case .document: return e.fields["expiry"].map { "Expires \(VaultDates.pretty($0))" } ?? e.kind.title
        case .note: return "Secure note"
        }
    }
}

extension VaultTier: Identifiable { var id: String { rawValue } }

/// Covers the vault in the app switcher and while the screen is being recorded or mirrored.
private struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThickMaterial).ignoresSafeArea()
            Image(systemName: "lock.fill").font(.system(size: 48)).foregroundStyle(.secondary)
        }
    }
}

private struct PasscodeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let firstTime: Bool
    let submit: (String) -> Bool
    @State private var code = ""
    @State private var confirm = ""
    @State private var failed = false
    private enum Field { case code, confirm }
    @FocusState private var focused: Field?

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Image(systemName: "eye.slash.fill").font(.system(size: 40)).foregroundStyle(.purple)
                Text(firstTime ? "Create a passcode for the hidden section" : "Hidden section")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                SecureField("Passcode", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .focused($focused, equals: .code)
                    .onSubmit {
                        if firstTime && confirm.isEmpty {
                            focused = .confirm
                        } else {
                            submitPasscode()
                        }
                    }
                    .padding(12)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("vault.passcode")
                if firstTime {
                    SecureField("Repeat passcode", text: $confirm)
                        .keyboardType(.numberPad)
                        .focused($focused, equals: .confirm)
                        .onSubmit(submitPasscode)
                        .padding(12)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                    Text("Different from your \(Hardware.deviceWord)'s passcode. It can't be recovered — if you forget it, the hidden section is gone.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                if failed {
                    Text(!firstTime ? "Wrong passcode." : code.count < 6 ? "Use at least 6 digits." : "The two passcodes are different.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Button(firstTime ? "Create" : "Open", action: submitPasscode)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .tint(.purple)
                .disabled(code.isEmpty)
                .keyboardShortcut(.save)
                .accessibilityIdentifier("vault.passcode.submit")
            }
            .padding(24)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .onAppear { focused = .code }
        }
    }

    private func submitPasscode() {
        guard !code.isEmpty else { return }
        if firstTime && (code != confirm || code.count < 6) { failed = true; return }
        if submit(code) { dismiss() } else { failed = true; code = "" }
    }
}

private extension View {
    func vaultGate(_ store: VaultStore, _ tier: VaultTier, hasForm: Bool = true) -> some View {
        modifier(VaultGate(store: store, tier: tier, hasForm: hasForm))
    }
}

private final class WeakWindowBox {
    weak var window: UIWindow?
}

private struct WindowProbe: UIViewRepresentable {
    let onWindow: (UIWindow?) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onWindow = onWindow
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.onWindow = onWindow
        onWindow(view.window)
    }

    final class ProbeView: UIView {
        var onWindow: ((UIWindow?) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isHidden = true
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindow?(window)
        }
    }
}

/// Watches touches in the vault's window without altering any gesture recognition.
@MainActor
private final class VaultIdleWatcher: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    private(set) var lastActivity = Date()
    private weak var window: UIWindow?
    private weak var recognizer: UITapGestureRecognizer?

    func touch(_ now: Date = .now) {
        lastActivity = now
    }

    func attach(to window: UIWindow?) {
        guard window !== self.window else { return }
        stop()
        guard let window else { return }
        self.window = window
        let tap = UITapGestureRecognizer(target: self, action: #selector(ignored))
        tap.name = "ironloop.vaultIdle"
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
        recognizer = tap
    }

    func stop() {
        if let recognizer, let window { window.removeGestureRecognizer(recognizer) }
        recognizer = nil
        window = nil
    }

    @objc private func ignored() {}

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        self.touch()
        return false
    }
}

private protocol PrivateTypingInput: UIView {
    var inlinePredictionType: UITextInlinePredictionType { get set }
}

extension UITextField: PrivateTypingInput {}
extension UITextView: PrivateTypingInput {}

private struct KeepsTypingPrivate: ViewModifier {
    @State private var host = WeakWindowBox()

    func body(content: Content) -> some View {
        content
            .autocorrectionDisabled()
            .background(WindowProbe { host.window = $0 }.frame(width: 0, height: 0).allowsHitTesting(false))
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                disablePredictions(in: note)
            }
            // Fields of several lines are text views.
            .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { note in
                disablePredictions(in: note)
            }
    }

    private func disablePredictions(in note: Notification) {
        guard let field = note.object as? any PrivateTypingInput,
              let vaultWindow = host.window,
              field.window === vaultWindow,
              field.inlinePredictionType != .no else { return }
        field.inlinePredictionType = .no
        field.reloadInputViews()
    }
}

private extension View {
    /// The keyboard neither corrects nor suggests anything in these fields inside the vault's window.
    func keepsTypingPrivate() -> some View {
        modifier(KeepsTypingPrivate())
    }
}

/// The camera sits above every other cover, with a page of a document on it.
private struct CoveredWhileAway: ViewModifier {
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content.overlay { if phase != .active { PrivacyCover() } }
    }
}

/// Leaving the app locks the vault under an open sheet as well. The sheet stays, covered,
/// with what was typed on it, and asks for the lock again.
private struct VaultGate: ViewModifier {
    @ObservedObject var store: VaultStore
    let tier: VaultTier
    let hasForm: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var captured = UIScreen.main.isCaptured
    @State private var passcode = ""
    @State private var wrong = false

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(!store.isOpen(tier))
            .overlay {
                if !store.isOpen(tier) { locked }
                if phase != .active || captured { PrivacyCover() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
                captured = UIScreen.main.isCaptured
            }
    }

    private var locked: some View {
        ZStack {
            Rectangle().fill(Color(.systemGroupedBackground)).ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(.secondary)
                Text("Locked while you were away").font(.headline)
                if tier == .hidden {
                    SecureField("Passcode", text: $passcode)
                        .keyboardType(.numberPad)
                        .onSubmit {
                            guard !passcode.isEmpty else { return }
                            wrong = !store.unlockHidden(passcode: passcode)
                            passcode = ""
                        }
                        .padding(12)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                    if wrong { Text("Wrong passcode.").font(.footnote).foregroundStyle(.red) }
                } else if let error = store.error {
                    Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                }
                Button("Unlock") {
                    if tier == .normal { return store.unlock() }
                    wrong = !store.unlockHidden(passcode: passcode)
                    passcode = ""
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .disabled(tier == .hidden && passcode.isEmpty)
                Button(hasForm ? "Close without saving" : "Close") { dismiss() }
            }
            .padding(30)
        }
    }
}

struct VaultDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @ObservedObject var store: VaultStore
    private let opened: VaultEntry
    let tier: VaultTier
    /// Follows edits, so a second one starts from the first.
    private var entry: VaultEntry { store.current(opened, tier: tier) }
    @State private var notDeleted = false
    @State private var editing = false
    @State private var copied: String?
    @State private var reveal = false
    @State private var confirmDelete = false
    @State private var viewing: Scan?
    @State private var scanPage = 0
    @State private var captured = UIScreen.main.isCaptured

    private struct Scan: Identifiable { let id: Int }

    private var canShowDeleteDialog: Bool {
        VaultLogic.keepsDeleteDialogOpen(isOpen: store.isOpen(tier), isActive: phase == .active, isCaptured: captured)
    }

    private func closeDeleteDialogs() {
        confirmDelete = false
        notDeleted = false
    }

    init(store: VaultStore, entry: VaultEntry, tier: VaultTier) {
        self.store = store
        opened = entry
        self.tier = tier
    }

    var body: some View {
        NavigationStack {
            List {
                if entry.kind == .card {
                    Section {
                        CardFace(entry: entry, reveal: reveal).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                }
                Section {
                    ForEach(fieldOrder.filter { entry.fields[$0.0]?.isEmpty == false }, id: \.0) { key, label in
                        let value = entry.fields[key] ?? ""
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(label).font(.caption).foregroundStyle(.secondary)
                                Text(entry.kind == .document && key == "expiry" ? VaultDates.pretty(value) : masked(key, value))
                                    .font(.body.monospacedDigit())
                            }
                            Spacer()
                            Button {
                                SecureClipboard.copy(value)
                                copied = label
                            } label: {
                                Image(systemName: copied == label ? "checkmark" : "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(copied == label ? "Copied" : "Copy \(label)")
                        }
                    }
                }
                if !entry.files.isEmpty {
                    Section("Scans") {
                        ForEach(Array(entry.files.enumerated()), id: \.element) { i, id in
                            if let data = store.readFile(id, tier: tier), let img = UIImage(data: data) {
                                Button { scanPage = i; viewing = Scan(id: i) } label: {
                                    Image(uiImage: img).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Scan \(i + 1), open full screen")
                                .accessibilityIdentifier("vault.scan.\(i)")
                            }
                        }
                    }
                }
                if copied != nil {
                    Text("Copied. The clipboard clears itself in 30 seconds.").font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    Button("Edit") { editing = true }
                    Button("Delete", role: .destructive) {
                        guard canShowDeleteDialog else { return }
                        confirmDelete = true
                    }
                    .accessibilityIdentifier("vault.delete")
                    .confirmationDialog(
                        "Delete \(entry.title)?",
                        isPresented: Binding(get: { confirmDelete && canShowDeleteDialog }, set: { confirmDelete = $0 }),
                        titleVisibility: .visible
                    ) {
                        Button("Delete", role: .destructive) {
                            let gone = entry
                            guard store.delete(gone, tier: tier) else {
                                if canShowDeleteDialog { notDeleted = true }
                                return
                            }
                            VaultReminders.remove(gone)
                            dismiss()
                        }
                    }
                    .alert(
                        "Not deleted",
                        isPresented: Binding(get: { notDeleted && canShowDeleteDialog }, set: { notDeleted = $0 })
                    ) {
                        Button("OK", role: .cancel) {}
                    } message: {
                        Text("Your \(Hardware.deviceWord) couldn't write the change. The entry is still here; try again.")
                    }
                }
            }
            .navigationTitle(entry.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .shortcut(.cancelAction, when: !editing && !confirmDelete && !notDeleted && viewing == nil)
                }
                if entry.kind == .card {
                    ToolbarItem(placement: .primaryAction) {
                        Button(reveal ? "Hide" : "Show") { reveal.toggle() }
                    }
                }
            }
            .sheet(isPresented: $editing) { VaultEditView(store: store, tier: tier, entry: entry).vaultGate(store, tier) }
            .fullScreenCover(item: $viewing) { scan in
                let files = entry.files
                let start = files.indices.contains(scanPage) ? scanPage : min(scan.id, max(0, files.count - 1))
                PageViewer(title: "Scan", count: files.count, start: start, onPageChange: { scanPage = $0 }) { i in
                    files.indices.contains(i) ? store.readFile(files[i], tier: tier) : nil
                }
                    // Locking drops the pages it holds; they are read again after the unlock.
                    .id(store.isOpen(tier))
                    .vaultGate(store, tier, hasForm: false)
            }
            .onChange(of: phase) { _, new in
                if new != .active { closeDeleteDialogs() }
            }
            .onChange(of: store.isOpen(tier)) { _, open in
                if !open { closeDeleteDialogs() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
                captured = UIScreen.main.isCaptured
                if captured { closeDeleteDialogs() }
            }
        }
    }

    private var fieldOrder: [(String, String)] {
        switch entry.kind {
        case .card: [("number", "Card number"), ("name", "Name on card"), ("expiry", "Expiry"), ("cvv", "CVV"), ("bank", "Bank"), ("notes", "Notes")]
        case .document: [("number", "Number"), ("expiry", "Expiry"), ("notes", "Notes")]
        case .note: [("text", "Note"), ("notes", "Notes")]
        }
    }

    private func masked(_ key: String, _ value: String) -> String {
        guard !reveal, entry.kind == .card else { return value }
        switch key {
        case "number": return "•••• •••• •••• " + String(value.filter(\.isNumber).suffix(4))
        case "cvv": return "•••"
        default: return value
        }
    }
}

private struct CardFace: View {
    let entry: VaultEntry
    let reveal: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(entry.fields["bank"] ?? entry.title).font(.headline)
                Spacer()
                Image(systemName: "wave.3.right").font(.title3)
            }
            Text(reveal ? (entry.fields["number"] ?? "") : "•••• •••• •••• " + String((entry.fields["number"] ?? "").filter(\.isNumber).suffix(4)))
                .font(.title2.monospacedDigit().weight(.semibold))
            HStack {
                Text(entry.fields["name"] ?? "").font(.footnote.weight(.semibold))
                Spacer()
                Text(entry.fields["expiry"] ?? "").font(.footnote.monospacedDigit())
            }
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 190, alignment: .leading)
        .background(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.vertical, 6)
    }
}

/// Document expiry dates are stored as yyyy-MM-dd and shown as "May 2031".
enum VaultDates {
    private static let isoFormat: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func iso(_ d: Date) -> String { isoFormat.string(from: d) }
    static func date(_ s: String) -> Date? { isoFormat.date(from: s) }
    static func pretty(_ s: String) -> String {
        date(s).map { $0.formatted(.dateTime.day().month(.abbreviated).year()) } ?? s
    }
}

/// Copies to this device only and expires after 30 seconds.
enum SecureClipboard {
    static func copy(_ s: String) {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: s]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(30)])
    }
}

struct VaultEditView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: VaultStore
    let tier: VaultTier
    let entry: VaultEntry?

    @State private var kind: VaultEntry.Kind = .document
    @State private var title = ""
    @State private var fields: [String: String] = [:]
    /// A card's is typed as MM/YY, a document's picked as a day: each type has its own, there again when it is gone back to.
    @State private var expiries: [VaultEntry.Kind: String] = [:]
    @State private var files: [UUID] = []
    @State private var picks: [PhotosPickerItem] = []
    @State private var scanning = false
    @State private var problem: String?
    @State private var loaded = false
    @State private var confirmDiscard = false
    @State private var saving = false
    /// Chosen photos still being loaded: saving waits for them, or the pages would be left out.
    @State private var loadingPhotos = 0
    @State private var formID = UUID()
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var isPadMultitasking: Bool {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        return MedScanLogic.isPadMultitasking(
            isPad: Hardware.isPad,
            isCompactWidth: horizontalSizeClass == .compact,
            windowWidth: window.map { Double($0.bounds.width) },
            screenWidth: window.map { Double($0.screen.bounds.width) }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                if entry == nil {
                    Picker("Type", selection: $kind) {
                        ForEach(VaultEntry.Kind.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    TextField(kind == .card ? "e.g. Bank credit card" : (kind == .note ? "Title" : "e.g. Passport"), text: $title)
                        .font(.title3.weight(.semibold))
                        .accessibilityIdentifier("vault.title")
                }
                switch kind {
                case .card:
                    Section("Card") {
                        field("number", "Card number", keyboard: .numberPad)
                        field("name", "Name on card")
                        field("expiry", "Expiry (MM/YY)", keyboard: .numbersAndPunctuation)
                        field("cvv", "CVV (optional)", keyboard: .numberPad)
                        field("bank", "Bank")
                    }
                case .document:
                    Section("Details") {
                        field("number", "Document number")
                        Toggle("Has an expiry date", isOn: Binding(
                            get: { fields["expiry"] != nil },
                            set: { fields["expiry"] = $0 ? VaultDates.iso(Calendar.current.date(byAdding: .year, value: 5, to: .now)!) : nil }))
                        if let iso = fields["expiry"] {
                            DatePicker("Expires", selection: Binding(
                                get: { VaultDates.date(iso) ?? .now },
                                set: { fields["expiry"] = VaultDates.iso($0) }), displayedComponents: .date)
                        }
                    }
                case .note:
                    Section {
                        TextField("Note", text: binding("text"), axis: .vertical).lineLimit(4...12)
                    } footer: {
                        if !showsNotes { Text(encryptedNote) }
                    }
                }
                if kind != .note {
                    let photosFirst = isPadMultitasking
                    Section {
                        if photosFirst {
                            PhotosPicker(selection: $picks, matching: .images) {
                                Label("Choose photos", systemImage: "photo.on.rectangle")
                            }
                        }
                        if VNDocumentCameraViewController.isSupported {
                            Button { scanning = true } label: {
                                Label("Scan with camera", systemImage: "doc.viewfinder")
                            }
                            .accessibilityIdentifier("vault.scan")
                        }
                        if !photosFirst {
                            PhotosPicker(selection: $picks, matching: .images) {
                                Label("Choose photos", systemImage: "photo.on.rectangle")
                            }
                        }
                    } header: {
                        Text("Scans")
                    } footer: {
                        if loadingPhotos > 0 {
                            Text("Loading \(loadingPhotos) photo\(loadingPhotos == 1 ? "" : "s")…")
                        } else if !files.isEmpty { Text("\(files.count) page\(files.count == 1 ? "" : "s") attached.") }
                    }
                }
                // A secure note has its text above: a second field only where it already has words (from before).
                if showsNotes {
                    Section {
                        TextField("Notes", text: binding("notes"), axis: .vertical)
                    } footer: {
                        Text(encryptedNote)
                    }
                }
            }
            .keepsTypingPrivate()
            .navigationTitle(entry == nil ? "Add to \(tier == .hidden ? "hidden" : "vault")" : "Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    EditorCancelButton(hasChanges: isChanged, confirming: $confirmDiscard, shortcutActive: !scanning && problem == nil, onDiscard: discard)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || loadingPhotos > 0)
                        .shortcut(.save, when: !scanning && problem == nil && !confirmDiscard && loadingPhotos == 0)
                }
            }
            .alert("Not saved", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(problem ?? "")
            }
            .fullScreenCover(isPresented: $scanning) {
                DocumentScanner { pages in
                    for page in pages {
                        if let data = page.jpegData(compressionQuality: 0.85), let id = store.addFile(data, tier: tier) {
                            files.append(id)
                        } else {
                            problem = "A scanned page couldn't be added. Scan it again."
                        }
                    }
                }
                .ignoresSafeArea()
                .modifier(CoveredWhileAway())
            }
            .interactiveDismissDisabled(isChanged)
            .onChange(of: kind) { was, now in
                guard entry == nil else { return }
                expiries[was] = fields["expiry"]
                fields["expiry"] = expiries[now]
            }
            .onChange(of: picks) { _, items in
                guard !items.isEmpty else { return }
                loadingPhotos += items.count
                Task {
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self), let id = store.addFile(data, tier: tier) {
                            files.append(id)
                        } else {
                            problem = "A photo couldn't be added. Choose it again."
                        }
                        loadingPhotos -= 1
                    }
                    picks = []
                }
            }
            .onAppear {
                // only once: coming back from the camera must not undo what was typed
                guard !loaded else { return }
                loaded = true
                guard let entry else { return }
                kind = entry.kind
                title = entry.title
                fields = entry.fields
                files = entry.files
            }
        }
        .unsavedFormGuard(isChanged, canAsk: !scanning && problem == nil && !confirmDiscard, onDiscard: discard)
        .onAppear { store.setFormUnsaved(isChanged, id: formID) }
        .onChange(of: isChanged) { _, dirty in store.setFormUnsaved(dirty, id: formID) }
        .onDisappear { store.setFormUnsaved(false, id: formID) }
    }

    private func discard() {
        // scans are written as they are taken
        store.removeFiles(files.filter { !(entry?.files ?? []).contains($0) }, tier: tier)
        dismiss()
    }

    private var isChanged: Bool {
        title != (entry?.title ?? "") || files != (entry?.files ?? [])
            || fields.filter { !$0.value.isEmpty } != (entry?.fields ?? [:]).filter { !$0.value.isEmpty }
    }

    private var showsNotes: Bool { kind != .note || !(fields["notes"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var encryptedNote: String { tier == .hidden ? "Saved to the hidden section, encrypted with its own key." : "Encrypted on this \(Hardware.deviceWord)." }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { fields[key] ?? "" }, set: { fields[key] = $0 })
    }

    private func field(_ key: String, _ label: String, keyboard: UIKeyboardType = .default) -> some View {
        TextField(label, text: binding(key)).keyboardType(keyboard).autocorrectionDisabled()
    }

    private func save() {
        guard !saving, loadingPhotos == 0 else { return }
        saving = true
        var e = entry ?? VaultEntry(kind: kind, title: title)
        e.kind = kind
        e.title = title.trimmingCharacters(in: .whitespaces)
        // Of a new one, only what its form shows: typed for a card and then made a note, a security code isn't kept unseen.
        e.fields = fields.filter { (entry != nil || kind.fields.contains($0.key)) && !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        e.files = files
        guard store.save(e, tier: tier) else {
            saving = false
            problem = "Your \(Hardware.deviceWord) couldn't write it. What you typed is still here; check the free space and try again."
            return
        }
        VaultReminders.sync(e, tier: tier)
        dismiss()
    }
}

/// Apple's document camera (as in Notes and Files): finds the page edges, straightens it, takes several pages.
struct DocumentScanner: UIViewControllerRepresentable {
    let onPages: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentScanner
        init(_ parent: DocumentScanner) { self.parent = parent }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            parent.onPages((0..<scan.pageCount).map { scan.imageOfPage(at: $0) })
            parent.dismiss()
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.dismiss()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.dismiss()
        }
    }
}
