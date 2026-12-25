import SwiftUI
import UIKit

/// A number you type. The value follows every key, so Save right after typing saves what you
/// see: SwiftUI's own number field only hands it over once the keyboard has gone.
struct NumberField: View {
    let prompt: String
    @Binding var value: Double?
    var decimals = 2
    var autoFocus = false
    var selectAllOnFocus = false
    @State private var text = ""
    /// Text put there for you rather than typed: it may be rounded, so it is never read back.
    @State private var shown: String?
    @FocusState private var focused: Bool

    init(_ prompt: String, value: Binding<Double?>, decimals: Int = 2, autoFocus: Bool = false, selectAllOnFocus: Bool = false) {
        self.prompt = prompt
        _value = value
        self.decimals = decimals
        self.autoFocus = autoFocus
        self.selectAllOnFocus = selectAllOnFocus
    }

    /// For a value that is always there; an emptied field counts as 0.
    init(_ prompt: String, value: Binding<Double>, decimals: Int = 2, autoFocus: Bool = false, selectAllOnFocus: Bool = false) {
        self.init(prompt, value: Binding<Double?>(get: { value.wrappedValue }, set: { value.wrappedValue = $0 ?? 0 }),
                  decimals: decimals, autoFocus: autoFocus, selectAllOnFocus: selectAllOnFocus)
    }

    init(_ prompt: String, value: Binding<Int?>, autoFocus: Bool = false, selectAllOnFocus: Bool = false) {
        self.init(prompt, value: Binding<Double?>(get: { value.wrappedValue.map(Double.init) },
                                                  set: { value.wrappedValue = $0.flatMap { Int(exactly: $0.rounded()) } }),
                  decimals: 0, autoFocus: autoFocus, selectAllOnFocus: selectAllOnFocus)
    }

    var body: some View {
        TextField(prompt, text: $text)
            .keyboardType(decimals == 0 ? .numberPad : .decimalPad)
            .focused($focused)
            .onAppear {
                if autoFocus { focused = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                guard selectAllOnFocus, focused, let field = note.object as? UITextField else { return }
                DispatchQueue.main.async {
                    field.selectAll(nil)
                }
            }
            .onChange(of: text) { _, new in
                // Only what you type: showing 312.4 as "312" must not round it.
                if focused, new != shown { value = NumberText.parse(new) }
                shown = nil
            }
            .onChange(of: value, initial: true) { _, new in
                // Changed from outside (a stepper, an estimate), not by the typing itself.
                if !focused || (NumberText.parse(text) ?? 0) != (new ?? 0) { show(new) }
            }
            .onChange(of: focused) { _, on in
                if !on { show(value) }
            }
    }

    private func show(_ v: Double?) {
        let s = NumberText.field(v, decimals: decimals)
        guard s != text else { return }
        shown = s
        text = s
    }
}
