// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation

/// An answer kept for later.
struct CachedAnswer: Codable, Equatable, Sendable {
    var storedAt: Date
    var freshUntil: Date
    var etag: String?
    var lastModified: String?
    /// The server said "nothing here": worth remembering too.
    var isMissing: Bool
    var body: Data
}

/// Answers in memory, and on disk for the features that allow it. Bounded, in
/// the user's Caches folder, one folder per feature. File names are hashes:
/// they do not say what was asked.
actor NetworkCache {
    static let maximumEntries = 64
    static let maximumDiskBytes = 4_000_000

    private let folder: URL?
    private var memory: [String: [String: CachedAnswer]] = [:]

    init(folder: URL?) { self.folder = folder }

    static func key(for url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func answer(_ key: String, feature: String, onDisk: Bool) -> CachedAnswer? {
        if let known = memory[feature]?[key] { return known }
        guard onDisk, let file = file(key, feature), let data = try? Data(contentsOf: file),
              let stored = try? PropertyListDecoder().decode(CachedAnswer.self, from: data)
        else { return nil }
        memory[feature, default: [:]][key] = stored
        return stored
    }

    func store(_ answer: CachedAnswer, _ key: String, feature: String, onDisk: Bool) {
        var known = memory[feature] ?? [:]
        known[key] = answer
        while known.count > Self.maximumEntries, let oldest = known.min(by: { $0.value.storedAt < $1.value.storedAt }) {
            known[oldest.key] = nil
        }
        memory[feature] = known
        guard onDisk, let file = file(key, feature) else { return }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(answer) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        trim()
    }

    /// The user withdrew: nothing of the feature stays.
    func erase(feature: String) {
        memory[feature] = nil
        if let folder = folder(feature) { try? FileManager.default.removeItem(at: folder) }
    }

    private func folder(_ feature: String) -> URL? { folder?.appendingPathComponent(feature, isDirectory: true) }
    private func file(_ key: String, _ feature: String) -> URL? { folder(feature)?.appendingPathComponent(key) }

    /// The oldest files go first.
    private func trim() {
        guard let folder, let walker = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        ) else { return }
        var files: [(url: URL, size: Int, date: Date)] = []
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            files.append((url, values.fileSize ?? 0, values.contentModificationDate ?? .distantPast))
        }
        var total = files.reduce(0) { $0 + $1.size }
        for file in files.sorted(by: { $0.date < $1.date }) where total > Self.maximumDiskBytes {
            try? FileManager.default.removeItem(at: file.url)
            total -= file.size
        }
    }
}
