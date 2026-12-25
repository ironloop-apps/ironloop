import UIKit

/// Tapping away from a text field closes the keyboard, on every screen and sheet. Notes and
/// number fields have no Return key that would do it. Taps still reach whatever they land on.
@MainActor
final class TapToCloseKeyboard: NSObject, UIGestureRecognizerDelegate {
    static let shared = TapToCloseKeyboard()
    private static let name = "ironloop.closeKeyboard"
    private var observer: NSObjectProtocol?
    fileprivate weak var found: UIResponder?
    /// The field being typed in when the finger came down.
    private weak var atTouch: UIView?

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main) { note in
            let window = note.object as? UIWindow
            MainActor.assumeIsolated {
                if let window { TapToCloseKeyboard.shared.watch(window) }
            }
        }
    }

    private func watch(_ window: UIWindow) {
        guard !(window.gestureRecognizers ?? []).contains(where: { $0.name == Self.name }) else { return }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.name = Self.name
        tap.cancelsTouchesInView = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
    }

    /// The field being typed in, if any.
    private func field() -> UIView? {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.ironloopReportFirst), to: nil, from: nil, for: nil)
        guard let view = found as? UIView, view is UITextInput else { return nil }
        return view
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard let window = tap.view, let field = field() else { return }
        // A field that took the keyboard while the finger was still down keeps it: holding the
        // vault's header opens the passcode sheet, and lifting the finger is not a tap away.
        guard field === atTouch else { return }
        // Level with the field is part of it: Capture's send button keeps the keyboard up, so
        // several things can go in one after another.
        let frame = field.convert(field.bounds, to: window).insetBy(dx: 0, dy: -14)
        let y = tap.location(in: window).y
        guard y < frame.minY || y > frame.maxY else { return }
        // After the tap has done its own work, and not if it moved to another field.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak field] in
            guard let self, let field, self.field() === field else { return }
            field.resignFirstResponder()
        }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Other fields take the keyboard over themselves; Paste and friends need it to stay.
        var view = touch.view
        while let v = view {
            if v is UITextInput {
                Keyboard.userDidInteract()
                return false
            }
            if NSStringFromClass(type(of: v)).contains("Menu") { return false }
            view = v.superview
        }
        atTouch = field()
        return true
    }
}

private extension UIResponder {
    @objc func ironloopReportFirst() {
        TapToCloseKeyboard.shared.found = self
    }
}
