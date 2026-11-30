import CryptoKit
import ImageIO
import SwiftUI
import UIKit

actor MediaCache {
    static let shared = MediaCache()

    private let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 120
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    private var inFlight: [String: Task<UIImage, Error>] = [:]
    private var activeDownloads = 0
    private var pendingDownloads: [CheckedContinuation<Void, Never>] = []
    private let diskDirectory: URL

    init() {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        diskDirectory = base.appending(path: "SuiyueMedia", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }

    func cachedImage(for key: String) -> UIImage? {
        memory.object(forKey: key as NSString)
    }

    func image(for url: URL, proxy: ProxyClient, maxPixelSize: Int = 1200) async throws -> UIImage {
        let cacheKey = "\(proxy.imageCacheID.uuidString):\(maxPixelSize):\(url.absoluteString)"
        if let hit = memory.object(forKey: cacheKey as NSString) {
            return hit
        }

        let fileURL = diskURL(for: cacheKey)
        if let data = try? Data(contentsOf: fileURL),
           let decoded = Self.downsample(data, maxPixelSize: maxPixelSize) {
            storeInMemory(decoded, forKey: cacheKey, fallbackCost: data.count)
            return decoded
        }

        if let existing = inFlight[cacheKey] {
            return try await existing.value
        }

        let task = Task<UIImage, Error> {
            let data = try await download(from: url, using: proxy)
            try Task.checkCancellation()
            guard let decoded = Self.downsample(data, maxPixelSize: maxPixelSize) else {
                throw ProxyError.invalidResponse
            }
            try? data.write(to: fileURL, options: .atomic)
            return decoded
        }

        inFlight[cacheKey] = task
        do {
            let decoded = try await task.value
            inFlight[cacheKey] = nil
            storeInMemory(decoded, forKey: cacheKey, fallbackCost: 256 * 1024)
            return decoded
        } catch {
            inFlight[cacheKey] = nil
            throw error
        }
    }

    private func download(from url: URL, using proxy: ProxyClient) async throws -> Data {
        // The proxy has four media slots. Leave one available for video playback.
        if activeDownloads == 3 {
            await withCheckedContinuation { pendingDownloads.append($0) }
        } else {
            activeDownloads += 1
        }
        defer {
            if pendingDownloads.isEmpty {
                activeDownloads -= 1
            } else {
                pendingDownloads.removeFirst().resume()
            }
        }
        try Task.checkCancellation()
        return try await proxy.image(at: url)
    }

    func diskUsageBytes() -> Int64 {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: diskDirectory,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        return files.reduce(Int64(0)) { total, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return total + Int64(size)
        }
    }

    func clearAll() {
        memory.removeAllObjects()
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: diskDirectory, includingPropertiesForKeys: nil) {
            for file in files { try? fm.removeItem(at: file) }
        }
    }

    private func storeInMemory(_ image: UIImage, forKey key: String, fallbackCost: Int) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? fallbackCost
        memory.setObject(image, forKey: key as NSString, cost: cost)
    }

    private func diskURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return diskDirectory.appending(path: name)
    }

    private static func downsample(_ data: Data, maxPixelSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

struct PhotoView: View {
    let media: Media
    let proxy: ProxyClient?
    var contentMode: ContentMode = .fill
    var maxPixelSize: Int = 1200

    @State private var loaded: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        ZStack {
            Palette.placeholder
            if let image = resolvedImage {
                image
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity.animation(.easeOut(duration: 0.22)))
            } else if failed {
                Button {
                    failed = false
                    attempt += 1
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                            .font(.callout.weight(.medium))
                        Text("轻点重试")
                            .font(.caption2)
                    }
                    .foregroundStyle(.secondary)
                    .padding(10)
                }
                .buttonStyle(.plain)
            } else {
                Palette.placeholder
                    .shimmer()
            }
        }
        .clipped()
        .task(id: LoadKey(media: media, attempt: attempt)) {
            guard case .remote(let url) = media, loaded == nil, let proxy else { return }
            do {
                let image = try await MediaCache.shared.image(
                    for: url, proxy: proxy, maxPixelSize: maxPixelSize
                )
                try Task.checkCancellation()
                withAnimation(.easeOut(duration: 0.2)) {
                    loaded = image
                }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }

    private var resolvedImage: Image? {
        switch media {
        case .asset(let name):
            Image(name)
        case .remote:
            loaded.map(Image.init(uiImage:))
        }
    }

    private struct LoadKey: Hashable {
        let media: Media
        let attempt: Int
    }
}

struct AvatarView: View {
    let name: String
    let avatarURL: URL?
    let proxy: ProxyClient?
    var size: CGFloat = 20

    @State private var loaded: UIImage?

    var body: some View {
        Group {
            if let loaded {
                Image(uiImage: loaded)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Palette.avatarGradient(for: name)
                    Text(initial)
                        .font(.system(size: size * 0.48, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .overlay {
            Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
        }
        .task(id: avatarURL) {
            guard let avatarURL, let proxy, loaded == nil else { return }
            loaded = try? await MediaCache.shared.image(for: avatarURL, proxy: proxy, maxPixelSize: 160)
        }
    }

    private var initial: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.first.map(String.init) ?? "阅"
    }
}
