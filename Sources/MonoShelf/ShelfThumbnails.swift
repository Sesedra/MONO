// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import QuickLookThumbnailing

/// Draws the small image of a file.
protocol ShelfThumbnailing: Sendable {
    /// `nil` when the file has none (the Shelf then draws its kind). Honours the cancellation of the task.
    func image(for url: URL, side: CGFloat, scale: CGFloat) async -> CGImage?
}

/// The system's own thumbnails, made in the system's own process.
struct QuickLookThumbnailer: ShelfThumbnailing {
    func image(for url: URL, side: CGFloat, scale: CGFloat) async -> CGImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: side, height: side), scale: scale, representationTypes: [.lowQualityThumbnail, .thumbnail]
        )
        let cancel = ShelfCancel { QLThumbnailGenerator.shared.cancel(request) }
        return await withTaskCancellationHandler {
            try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        } onCancel: {
            cancel.run()
        }
    }
}

/// `QLThumbnailGenerator.Request` is not marked `Sendable`; the generator's
/// `cancel` is documented as safe to call at any time.
private struct ShelfCancel: @unchecked Sendable {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
}

/// The thumbnails of the rows on screen. Bounded: the least recently used
/// goes first. A row asks when it appears and its request is cancelled when
/// it leaves, so a list of a hundred files draws a dozen of them.
@MainActor
final class ShelfThumbnailCache {
    static let side: CGFloat = 128

    private let source: any ShelfThumbnailing
    private let capacity: Int
    private var images: [String: NSImage] = [:]
    /// Oldest first.
    private var order: [String] = []

    init(source: any ShelfThumbnailing, capacity: Int = 40) {
        self.source = source
        self.capacity = capacity
    }

    var count: Int { images.count }

    /// Changes with the content as far as the Shelf knows it.
    static func key(_ item: ShelfItem) -> String { "\(item.id.uuidString)-\(item.byteCount ?? -1)" }

    func cached(_ item: ShelfItem) -> NSImage? { images[Self.key(item)] }

    func image(for item: ShelfItem, url: URL, scale: CGFloat) async -> NSImage? {
        let key = Self.key(item)
        if let image = images[key] {
            order.removeAll { $0 == key }
            order.append(key)
            return image
        }
        guard let drawn = await source.image(for: url, side: Self.side, scale: scale), !Task.isCancelled else { return nil }
        let image = NSImage(cgImage: drawn, size: NSSize(width: CGFloat(drawn.width) / scale, height: CGFloat(drawn.height) / scale))
        store(image, for: key)
        return image
    }

    func store(_ image: NSImage, for key: String) {
        images[key] = image
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > capacity { images[order.removeFirst()] = nil }
    }

    func removeAll() {
        images = [:]
        order = []
    }
}
