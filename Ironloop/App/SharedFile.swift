import SwiftUI
import UIKit

/// A file made only to be shared. It lies in a folder of its own that can't be read while the device is
/// locked, and goes when sharing ends; whatever a crash leaves goes at the next launch.
enum SharedFile {
    static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Sharing", isDirectory: true)

    static func clear() { try? FileManager.default.removeItem(at: folder) }

    static func write(_ data: Data, name: String) throws -> URL {
        let own = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        let file = own.appendingPathComponent(name)
        // Not atomically: that writes a second copy somewhere first.
        try data.write(to: file, options: .completeFileProtection)
        return file
    }

    @MainActor
    static var preflight: ShareOutcome? {
        let front = Front.controller
        let open = front is UIActivityViewController || front?.presentedViewController is UIActivityViewController
        return ShareLogic.preflight(hasFrontController: front != nil, isActivitySheetOpen: open)
    }

    /// Presents the system share sheet for `data`, or returns why it didn't.
    @MainActor
    static func share(_ data: Data, name: String) -> ShareOutcome {
        if let early = preflight { return early }
        guard let front = Front.controller else { return .noScreen }
        clear()
        guard let file = try? write(data, name: name) else {
            clear()
            return .writeFailed
        }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.completionWithItemsHandler = { [weak sheet] activity, completed, _, _ in
            if completed || activity == nil { return clear() }
            // One app called off: either the sheet is still there to pick another, or it left too.
            Task { @MainActor [weak sheet] in
                try? await Task.sleep(for: .seconds(1))
                if sheet?.presentingViewController == nil { try? FileManager.default.removeItem(at: file) }
            }
        }
        if let popover = sheet.popoverPresentationController {
            // iPad: under the share button, which is always the last one in the bar.
            let bounds = front.view.bounds
            popover.sourceView = front.view
            popover.sourceRect = CGRect(x: bounds.maxX - front.view.safeAreaInsets.right - 44, y: front.view.safeAreaInsets.top + 40, width: 1, height: 1)
        }
        front.present(sheet, animated: true)
        return .shown
    }
}

struct ShareFileButton: View {
    let name: String
    let make: @MainActor () -> Data?
    @State private var problem: String?

    var body: some View {
        Button("Share", systemImage: "square.and.arrow.up") {
            Keyboard.close()
            let outcome = SharedFile.preflight ?? (make().map { SharedFile.share($0, name: name) } ?? .writeFailed)
            problem = ShareLogic.errorMessage(for: outcome, deviceWord: Hardware.deviceWord)
        }
        .alert("Couldn't share it", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }
}
