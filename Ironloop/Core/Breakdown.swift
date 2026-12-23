import Foundation

/// What a number on screen is made of: tap a total and see each part that went into it.
/// Plain values, so every module builds its own and one sheet shows them all.
struct Breakdown: Identifiable, Equatable {
    struct Row: Hashable {
        var title: String
        var detail: String = ""
        /// Size of this part, for the share bar. nil: not known, shown as "—".
        var value: Double?
        /// The value as text: "18 g", "₹6,200", "1.5 sets".
        var shown: String
        /// A correction rather than a part: "Adjusted by you". No share bar.
        var isAdjustment = false
    }

    struct Section: Hashable {
        var title: String
        var detail: String = ""
        /// The section's own total, shown beside its title.
        var shown: String = ""
        var rows: [Row] = []
    }

    var id: String { title }
    var title: String
    var total: String
    var sections: [Section]
    /// What's left out and why, shown under the list.
    var notes: [String] = []

    /// The largest part, so share bars compare across sections.
    var largest: Double {
        sections.flatMap(\.rows).filter { !$0.isAdjustment }.compactMap(\.value).map(abs).max() ?? 0
    }
}
