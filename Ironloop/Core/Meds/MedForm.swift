import Foundation

enum MedForm: String, CaseIterable, Identifiable {
    case tablet, capsule, liquid, drops, inhaler, injection, cream, other

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var symbol: String {
        switch self {
        case .tablet: "pills.fill"
        case .capsule: "capsule.fill"
        case .liquid: "drop.fill"
        case .drops: "eyedropper.halffull"
        case .inhaler: "lungs.fill"
        case .injection: "syringe.fill"
        case .cream: "hand.raised.fill"
        case .other: "cross.vial.fill"
        }
    }
}
