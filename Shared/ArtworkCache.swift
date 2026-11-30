import CryptoKit
import UIKit

/// Downloads album art from the speaker, shrinks it, and keeps it on disk, so the app's
/// now-playing card shows a cover instantly the next time the same track comes round.
/// (The widgets don't show artwork; see `SonosWidgetView`.)
enum ArtworkCache {
    private static let directory: URL = {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroupID)
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }()

    static func image(for url: URL?, maxPixel: CGFloat = 360) async -> UIImage? {
        guard let url else { return nil }
        let file = directory.appendingPathComponent("\(key(for: url))-\(Int(maxPixel)).jpg")
        if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
            return image
        }
        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 4)
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let original = UIImage(data: data) else { return nil }
        let image = downscale(original, maxPixel: maxPixel)
        if let jpeg = image.jpegData(compressionQuality: 0.85) {
            try? jpeg.write(to: file, options: .atomic)
            prune(keeping: 40)
        }
        return image
    }

    private static func key(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return String(digest.map { String(format: "%02x", $0) }.joined().prefix(32))
    }

    private static func downscale(_ image: UIImage, maxPixel: CGFloat) -> UIImage {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let longest = max(pixels.width, pixels.height)
        guard longest > maxPixel, longest > 0 else { return image }
        let ratio = maxPixel / longest
        let size = CGSize(width: (pixels.width * ratio).rounded(), height: (pixels.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// Deletes the oldest pictures once the folder grows past `count` files.
    private static func prune(keeping count: Int) {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys),
              files.count > count else { return }
        let dated = files.map { file -> (url: URL, date: Date) in
            let date = (try? file.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast
            return (file, date)
        }
        for entry in dated.sorted(by: { $0.date > $1.date }).dropFirst(count) {
            try? FileManager.default.removeItem(at: entry.url)
        }
    }
}
