import SwiftUI
import UIKit

/// Loads exercise photos: bundled for guided exercises, your own photo for yours, and
/// downloaded once (then kept on the phone) for database exercises.
enum PhotoStore {
    private static let memory = NSCache<NSString, UIImage>()

    static func count(for ex: Exercise) -> Int {
        ex.source == .custom ? (ExerciseLibrary.customPhotos[ex.id] == nil ? 0 : 1) : ex.images.count
    }

    static func image(for ex: Exercise, index: Int) async -> UIImage? {
        let key = "\(ex.id)#\(index)" as NSString
        if let hit = memory.object(forKey: key) { return hit }
        let image: UIImage?
        switch ex.source {
        case .custom:
            image = ExerciseLibrary.customPhotos[ex.id].flatMap(UIImage.init(data:))
        case .guided:
            image = ex.images.indices.contains(index)
                ? Bundle.main.url(forResource: ex.images[index], withExtension: "jpg").flatMap { UIImage(contentsOfFile: $0.path) }
                : nil
        case .database:
            image = ex.images.indices.contains(index) ? await remote(ex.images[index]) : nil
        }
        if let image, ex.source != .custom { memory.setObject(image, forKey: key) }
        return image
    }

    private static var cacheDir: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("exercise-photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func remote(_ path: String) async -> UIImage? {
        let file = cacheDir.appendingPathComponent(path.replacingOccurrences(of: "/", with: "__"))
        if let data = try? Data(contentsOf: file), let img = UIImage(data: data) { return img }
        guard !ProcessInfo.processInfo.arguments.contains("-uiTesting"),
              let base = ExerciseLibrary.photoBase,
              let url = URL(string: path, relativeTo: base),
              let result = try? await URLSession.shared.data(from: url),
              (result.1 as? HTTPURLResponse)?.statusCode == 200,
              let img = UIImage(data: result.0) else { return nil }
        let data = result.0
        try? data.write(to: file, options: .atomic)
        return img
    }
}

/// One exercise photo, filling its frame, with a calm placeholder while it loads or if there is none.
struct ExercisePhoto: View {
    let exercise: Exercise
    var index = 0
    @State private var image: UIImage?
    @State private var tried = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(Module.gym.tint.opacity(0.12))
                Image(systemName: exercise.category.symbol)
                    .font(.title2)
                    .foregroundStyle(Module.gym.tint.opacity(tried ? 0.7 : 0.35))
            }
        }
        .clipped()
        .task(id: "\(exercise.id)#\(index)#\(ExerciseLibrary.customPhotos[exercise.id]?.count ?? 0)") {
            image = await PhotoStore.image(for: exercise, index: index)
            tried = true
        }
    }
}

/// Square thumbnail for lists.
struct ExerciseThumb: View {
    let exercise: Exercise
    var size: CGFloat = 52

    var body: some View {
        ExercisePhoto(exercise: exercise)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

/// Start and end photos, swipeable.
struct ExercisePhotoPager: View {
    let exercise: Exercise

    var body: some View {
        let n = max(PhotoStore.count(for: exercise), 1)
        TabView {
            ForEach(0..<n, id: \.self) { i in
                ExercisePhoto(exercise: exercise, index: i)
                    .overlay(alignment: .bottomLeading) {
                        if n == 2 {
                            Text(i == 0 ? "Start" : "End")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(.ultraThinMaterial, in: Capsule())
                                .padding(10)
                        }
                    }
            }
        }
        .tabViewStyle(.page(indexDisplayMode: n > 1 ? .always : .never))
        .aspectRatio(3 / 2, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityIdentifier("detail.photos")
    }
}

/// Full-width photo that flips between the start and end positions, like a slow animation
/// of the movement. Shows a still photo when Reduce Motion is on or there is only one photo.
struct ExerciseMotion: View {
    let exercise: Exercise
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frame = 0

    private var count: Int { PhotoStore.count(for: exercise) }
    private var animates: Bool {
        count > 1 && !reduceMotion && !ProcessInfo.processInfo.arguments.contains("-uiTesting")
    }

    var body: some View {
        ZStack {
            // Both frames stay loaded; only their opacity changes, so the flip never flashes.
            ExercisePhoto(exercise: exercise, index: 0)
            if count > 1 {
                ExercisePhoto(exercise: exercise, index: 1).opacity(frame == 1 ? 1 : 0)
            }
        }
        .aspectRatio(3 / 2, contentMode: .fit)
        .overlay(alignment: .bottomLeading) {
            if count > 1 {
                Text(frame == 0 ? "Start" : "End")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(10)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "info.circle.fill")
                .font(.title3)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.white)
                .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        // As wide as a phone at most: across an iPad it would push the sets off the screen.
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
        .task(id: "\(exercise.id)#\(animates)") {
            frame = 0
            guard animates else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.4))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.35)) { frame = 1 - frame }
            }
        }
    }
}
