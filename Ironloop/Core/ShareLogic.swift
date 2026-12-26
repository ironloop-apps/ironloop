import Foundation

enum ShareOutcome: Equatable {
    case shown
    case alreadyOpen
    case noScreen
    case writeFailed
}

/// Pure presentation and error-message rules for sharing temporary files.
enum ShareLogic {
    /// Non-nil when sharing should stop before writing a temporary file.
    static func preflight(hasFrontController: Bool, isActivitySheetOpen: Bool) -> ShareOutcome? {
        guard hasFrontController else { return .noScreen }
        if isActivitySheetOpen { return .alreadyOpen }
        return nil
    }

    /// User-facing explanation when sharing failed; nil when no alert should be shown.
    static func errorMessage(for outcome: ShareOutcome, deviceWord: String) -> String? {
        switch outcome {
        case .shown, .alreadyOpen:
            return nil
        case .noScreen:
            return "No screen is ready to show the share sheet. Try again."
        case .writeFailed:
            return "Your \(deviceWord) couldn't make the file. Check the free space and try again."
        }
    }
}
