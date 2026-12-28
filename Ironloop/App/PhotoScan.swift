import PhotosUI
import SwiftUI
import UIKit

/// Photograph a medicine pack; Claude (on your server) reads it and fills in the form.
struct MedScanSheet: View {
    let tint: Color
    var categories: [String] = []
    /// A household product for the home cabinet rather than a medicine.
    var home = false
    /// Opened from the medical cabinet rather than scheduled medicines.
    var inCabinet = false
    let onResult: (ServerAPI.MedScan) -> Void

    var body: some View {
        PhotoScanSheet(
            title: home ? "Scan a product" : "Scan a pack",
            hint: home
                ? "Take a photo of the front, then one of the label with the size and best-before date. Close-up and in focus works best."
                : "Take a photo of the front of the pack, then one of the side with the expiry date. Close-up and in focus works best.",
            tint: tint
        ) { jpegs in
            let kind: AnswerKind = home ? .productScan : (inCabinet ? .medCabinetScan : .medicineScan)
            let r = try await ServerAPI.scanMedicine(jpegs: jpegs, categories: categories, home: home, kind: kind)
            guard !r.unreadable, !r.name.isEmpty else { return false }
            onResult(r)
            return true
        }
    }
}

/// Take or pick up to three photos and hand them to `read`, which returns false when
/// nothing useful could be read.
struct PhotoScanSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let title: String
    let hint: String
    let tint: Color
    var maxPhotos = 3
    /// Longest side sent; documents with small print need more than a pack does.
    var maxSide: CGFloat = MedScanLogic.maxPhotoSide
    /// Photos to start with (e.g. pages rendered from a PDF), so the camera doesn't open.
    var initial: [UIImage] = []
    /// How far a long read has got, shown on the button.
    var progress: String?
    /// Above this many photos, the work runs in several sequential parts so leaving is not safe.
    var carryOnLimit: Int = .max
    let read: ([Data]) async throws -> Bool

    @State private var photos: [UIImage] = []
    @State private var showCamera = false
    @State private var picks: [PhotosPickerItem] = []
    @State private var reading = false
    @State private var task: Task<Void, Never>?
    @State private var error: String?
    /// Chosen photos still being loaded: reading waits for them, or they would be left out.
    @State private var loading = 0

    private var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }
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
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(hint)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(photos.indices, id: \.self) { i in
                            Image(uiImage: photos[i])
                                .resizable()
                                .scaledToFill()
                                .frame(height: 150)
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(alignment: .topTrailing) {
                                    Button { photos.remove(at: i) } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.title3)
                                            .symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, .black.opacity(0.5))
                                            .frame(width: 44, height: 44)
                                            .contentShape(Rectangle())
                                    }
                                    // The badge stays where it was; only the tap area grows.
                                    .padding(-3)
                                    .accessibilityLabel("Remove photo")
                                }
                        }
                        if photos.count < maxPhotos {
                            addTile
                        }
                    }

                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    }

                    Button(action: send) {
                        HStack(spacing: 10) {
                            if reading { ProgressView().tint(.white) }
                            Text(reading ? progress ?? "Reading…" : loading > 0 ? "Loading photos…" : "Read it")
                        }
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(photos.isEmpty ? Color.gray.opacity(0.4) : tint, in: Capsule())
                        .foregroundStyle(.white)
                    }
                    .disabled(photos.isEmpty || reading || loading > 0)
                    .accessibilityIdentifier("scan.read")

                    if reading {
                        if photos.count <= carryOnLimit {
                            CarryOnNote()
                                .frame(maxWidth: .infinity, alignment: .center)
                        } else {
                            Text("Keep Ironloop open while this report reads.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }

                    Text("Photos go only to your own server, where Claude reads them. The server doesn't keep them.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(reading)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { task?.cancel(); dismiss() }
                        .shortcut(.cancelAction, when: !showCamera)
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { image in
                    if let image, photos.count < maxPhotos { photos.append(image.compact(maxSide: maxSide)) }
                }
                .ignoresSafeArea()
            }
            .onChange(of: picks) { _, items in
                guard !items.isEmpty else { return }
                loading += items.count
                Task {
                    for item in items {
                        defer { loading -= 1 }
                        guard photos.count < maxPhotos else { continue }
                        if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                            photos.append(img.compact(maxSide: maxSide))
                        } else {
                            error = "A photo couldn't be loaded. Choose it again."
                        }
                    }
                    picks = []
                }
            }
            .onAppear {
                if photos.isEmpty, !initial.isEmpty { photos = Array(initial.prefix(maxPhotos)) }
                let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
                if MedScanLogic.shouldAutoOpenCamera(
                    cameraAvailable: cameraAvailable,
                    hasPhotos: !photos.isEmpty,
                    isPad: Hardware.isPad,
                    isCompactWidth: horizontalSizeClass == .compact,
                    windowWidth: window.map { Double($0.bounds.width) },
                    screenWidth: window.map { Double($0.screen.bounds.width) }
                ) {
                    showCamera = true
                }
            }
        }
    }

    private var addTile: some View {
        let photosFirst = isPadMultitasking
        return VStack(spacing: 10) {
            if photosFirst {
                PhotosPicker(selection: $picks, maxSelectionCount: maxPhotos - photos.count, matching: .images) {
                    Label("From photos", systemImage: "photo.on.rectangle")
                        .font(.subheadline.weight(.semibold))
                }
                .accessibilityIdentifier("scan.library")
            }
            if cameraAvailable {
                Button { showCamera = true } label: {
                    Label(photos.isEmpty ? "Take photo" : "Another photo", systemImage: "camera.fill")
                        .font(.subheadline.weight(photosFirst ? .regular : .semibold))
                }
                .accessibilityIdentifier("scan.camera")
            }
            if !photosFirst {
                PhotosPicker(selection: $picks, maxSelectionCount: maxPhotos - photos.count, matching: .images) {
                    Label("From photos", systemImage: "photo.on.rectangle")
                        .font(.subheadline.weight(cameraAvailable ? .regular : .semibold))
                }
                .accessibilityIdentifier("scan.library")
            }
        }
        .frame(height: 150)
        .frame(maxWidth: .infinity)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(tint.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        )
        .tint(tint)
    }

    private func send() {
        error = nil
        reading = true
        // Locking the phone would cut a long read short.
        UIApplication.shared.isIdleTimerDisabled = true
        let jpegs = photos.compactMap { p in autoreleasepool { p.shrunk(maxSide: maxSide).jpegData(compressionQuality: 0.75) } }
        task = Task {
            defer {
                reading = false
                UIApplication.shared.isIdleTimerDisabled = false
            }
            do {
                if try await read(jpegs) {
                    dismiss()
                } else {
                    error = "Couldn't make it out. Try a closer, sharper photo."
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

/// The row at the top of a medicine form that opens the scanner.
struct ScanPackRow: View {
    let tint: Color
    var title = "Scan the pack"
    var subtitle = "Claude reads the name, strength and expiry for you"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "camera.viewfinder")
                    .font(.title2)
                    .foregroundStyle(tint)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(Color.primary)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        // Plain, so the form's tint doesn't wash the text out to a link colour.
        .buttonStyle(.plain)
        .accessibilityIdentifier("scan.open")
    }
}

/// Note shown after a scan filled the form.
struct ScannedNote: View {
    var body: some View {
        Label("Filled in from your photo. Check it before saving.", systemImage: "sparkles")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}

/// Plain camera, no cropping: packs are often bottles or strips, not flat documents.
struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.onImage(info[.originalImage] as? UIImage)
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onImage(nil)
            parent.dismiss()
        }
    }
}

extension UIImage {
    /// The same picture at the size it's sent, held compressed so thirty pages fit in memory.
    func compact(maxSide: CGFloat) -> UIImage {
        autoreleasepool { shrunk(maxSide: maxSide).jpegData(compressionQuality: 0.9).flatMap(UIImage.init(data:)) ?? self }
    }

    /// Scales down (never up) so the longest side is at most `maxSide` points, drawn at scale 1.
    func shrunk(maxSide: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxSide else { return self }
        let factor = maxSide / longest
        let target = CGSize(width: (size.width * factor).rounded(), height: (size.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}
