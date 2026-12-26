import CoreTransferable
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Scanned pages, full screen: pinch or double-tap to zoom, swipe for the next one. Reads a page only
/// when it comes on screen, and leaves the device only through the share button.
struct PageViewer: View {
    let title: String
    let count: Int
    let load: (Int) -> Data?

    @Environment(\.dismiss) private var dismiss
    @State private var page: Int
    @State private var image: UIImage?

    init(title: String, count: Int, start: Int, load: @escaping (Int) -> Data?) {
        self.title = title
        self.count = count
        self.load = load
        _page = State(initialValue: start)
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                ForEach(0..<count, id: \.self) { i in
                    ViewerPage(index: i, label: count > 1 ? "Page \(i + 1) of \(count)" : "Page", isNear: abs(i - page) <= 1, load: { load(i).flatMap(UIImage.init(data:)) })
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(Color(.systemBackground))
            .navigationTitle(count > 1 ? "\(page + 1) of \(count)" : title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("page.done")
                }
                if let image {
                    ToolbarItem(placement: .primaryAction) {
                        // Neither its name nor a small picture of it: the share sheet can be seen in the app switcher.
                        ShareLink(item: SharedPage(image: image), preview: SharePreview("Scanned page"))
                            .accessibilityIdentifier("page.share")
                    }
                }
            }
            .onChange(of: page, initial: true) { _, i in image = load(i).flatMap(UIImage.init(data:)) }
        }
    }
}

private struct ViewerPage: View {
    let index: Int
    let label: String
    /// This page or the one beside it. A thirty-page report would stay in memory otherwise.
    let isNear: Bool
    let load: () -> UIImage?
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                ZoomableImage(image: image, label: label, id: "page.image.\(index)")
            } else if failed {
                ContentUnavailableView("This page can't be opened", systemImage: "doc.questionmark")
            } else {
                Color.clear
            }
        }
        .onChange(of: isNear, initial: true) { _, near in
            image = near ? image ?? load() : nil
            failed = near && image == nil
        }
    }
}

/// The page as a JPEG made when it is shared, so without the place and camera a photo carries.
struct SharedPage: Transferable {
    let image: UIImage
    private static let name = "Ironloop scan"

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) { page in
            guard let data = page.image.jpegData(compressionQuality: 0.92) else { throw CocoaError(.fileWriteUnknown) }
            return data
        }
        .suggestedFileName(name + ".jpg")
    }

    /// It is handed over from memory, but iOS may write a copy for the app it goes to. None stays.
    static func clearCopies(in folder: URL = FileManager.default.temporaryDirectory) {
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return }
        for case let file as URL in all where file.lastPathComponent.hasPrefix(name) { try? FileManager.default.removeItem(at: file) }
    }
}

/// The scroll view behind Photos and Files: SwiftUI has none that zooms where your fingers are.
private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let label: String
    let id: String

    func makeUIView(context: Context) -> ZoomScrollView { ZoomScrollView(image, label: label, id: id) }
    func updateUIView(_ view: ZoomScrollView, context: Context) {}
}

final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let picture = UIImageView()
    private var fitted = CGSize.zero

    init(_ image: UIImage, label: String, id: String) {
        super.init(frame: .zero)
        picture.image = image
        picture.isAccessibilityElement = true
        picture.accessibilityTraits = .image
        picture.accessibilityLabel = label
        picture.accessibilityIdentifier = id
        addSubview(picture)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        let twice = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        twice.numberOfTapsRequired = 2
        addGestureRecognizer(twice)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, let size = picture.image?.size, size.width > 0, size.height > 0 else { return }
        if bounds.size != fitted {
            // The first time, and after turning the device: the whole page again.
            fitted = bounds.size
            zoomScale = 1
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            picture.frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
            contentSize = picture.frame.size
            maximumZoomScale = max(5, 1.5 / scale)
        }
        centre()
    }

    private func centre() {
        let x = max(0, (bounds.width - contentSize.width) / 2), y = max(0, (bounds.height - contentSize.height) / 2)
        let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if contentInset != inset { contentInset = inset }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centre() }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        guard zoomScale < 1.01 else { return setZoomScale(1, animated: true) }
        let at = tap.location(in: picture), size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
        zoom(to: CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}

/// A made-up page for UI tests.
enum SamplePage {
    static func jpeg(_ title: String) -> Data {
        let size = CGSize(width: 1200, height: 1600), format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { c in
            UIColor.white.setFill()
            c.fill(CGRect(origin: .zero, size: size))
            (title as NSString).draw(at: CGPoint(x: 90, y: 90), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 72), .foregroundColor: UIColor.black])
            for i in 0..<24 {
                ("Sample line \(i + 1)   \(i * 7 % 40).\(i % 10)" as NSString)
                    .draw(at: CGPoint(x: 90, y: 260 + i * 52), withAttributes: [.font: UIFont.systemFont(ofSize: 34), .foregroundColor: UIColor.darkGray])
            }
        }
    }
}
