// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import MonoClipboard
import MonoCore
import UniformTypeIdentifiers

// MonoClipboardBench — a development tool, never shipped in MONO.app.
//
// Seeds a folder with N synthetic clipboard items (mixed kinds, generated
// from a fixed word list: no user data, no pasteboard access) and prints
// timings for the operations the history panel depends on.
//
//   swift run -c release MonoClipboardBench <folder> [--counts 100,1000,10000]
//
// Each count gets its own sub-folder `<folder>/items-<N>`, recreated on every
// run. Point `ClipboardHandle(storageDirectory:)` at one of them to measure
// the real panel against a seeded history.

// MARK: Deterministic generator

struct SplitMix64 {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }

    mutating func pick<T>(_ values: [T]) -> T {
        values[Int(next() % UInt64(values.count))]
    }
}

let words: [String] = """
meeting budget invoice project deadline review design release customer report schedule draft \
agenda summary proposal contract estimate delivery payment reminder planning roadmap feature \
feedback update version support request ticket server database backup network keyboard window \
monitor island clipboard shortcut module panel search history favourite colour image folder \
réunion facture société général équipe délai réponse système données sécurité préférence \
élément aperçu résumé février août journée matinée café déjeuner client livraison paiement \
garden mountain river coffee morning evening travel station airport ticket hotel dinner recipe \
library science music picture camera weather winter summer spring autumn monday friday weekend \
analysis metric revenue growth market product service quality process training document
""".split(separator: " ").map(String.init)

let sourceApps: [(String, String)] = [
    ("com.apple.Safari", "Safari"), ("com.apple.Notes", "Notes"), ("com.apple.finder", "Finder"),
    ("com.apple.mail", "Mail"), ("com.example.editor", "Editor"), ("com.example.terminal", "Terminal"),
]

@MainActor
func sentence(_ random: inout SplitMix64, words count: Int) -> String {
    (0..<count).map { _ in random.pick(words) }.joined(separator: " ")
}

func syntheticImage(index: Int) -> Data {
    let width = 320, height = 200
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    let seed = UInt8(truncatingIfNeeded: index &* 31 &+ 7)
    for y in 0..<height {
        for x in 0..<width {
            let offset = (y * width + x) * 4
            pixels[offset] = UInt8(truncatingIfNeeded: x &+ Int(seed))
            pixels[offset + 1] = UInt8(truncatingIfNeeded: y &* 2 &+ index)
            pixels[offset + 2] = UInt8(truncatingIfNeeded: (x ^ y) &+ index / 256)
        }
    }
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    let image = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
    )!
    let output = NSMutableData()
    let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
    return output as Data
}

/// 62 % text, 15 % links, 8 % colours, 10 % files, 5 % images.
@MainActor
func syntheticContent(index: Int, random: inout SplitMix64) -> ClipboardContent {
    let roll = random.int(0...99)
    switch roll {
    case 0..<62:
        let length = random.int(0...99)
        let count = length < 70 ? random.int(3...12) : (length < 95 ? random.int(30...120) : random.int(500...2000))
        return ClipboardContent(kind: .text, body: .text("\(sentence(&random, words: count)) #\(index)"))
    case 62..<77:
        let host = "\(random.pick(words)).example.com"
        let url = "https://\(host)/\(random.pick(words))/\(random.pick(words))?id=\(index)"
        return ClipboardContent(kind: .link, body: .text(url), detail: host)
    case 77..<85:
        let hex = String(format: "#%06X", (index &* 2_654_435_761) & 0xFFFFFF)
        return ClipboardContent(kind: .color, body: .text(hex), detail: hex)
    case 85..<95:
        let folder = random.pick(words).capitalized
        let name = "\(random.pick(words))-\(index).\(random.pick(["pdf", "txt", "png", "xlsx", "md"]))"
        return ClipboardContent(kind: .file, body: .files(["/Users/example/\(folder)/\(name)"]))
    default:
        return ClipboardContent(kind: .image, body: .image(syntheticImage(index: index), typeIdentifier: PasteboardTypeName.png))
    }
}

// MARK: Measuring

func milliseconds(_ duration: Duration) -> Double {
    Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
}

func percentile(_ values: [Double], _ p: Double) -> Double {
    let sorted = values.sorted()
    guard !sorted.isEmpty else { return 0 }
    return sorted[min(sorted.count - 1, Int((Double(sorted.count) * p).rounded(.up)) - 1)]
}

/// Physical footprint of this process, as Activity Monitor's "Memory" column.
func footprintMegabytes() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}

func format(_ value: Double, _ digits: Int = 2) -> String {
    String(format: "%.\(digits)f", value)
}

@MainActor
func run(count: Int, in root: URL) async throws {
    let directory = root.appendingPathComponent("items-\(count)", isDirectory: true)
    let fileManager = FileManager.default
    if fileManager.fileExists(atPath: directory.path) {
        // Only ever remove a folder this tool created.
        let names = (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
        guard names.isEmpty || names.contains("clipboard.sqlite") else {
            print("refusing to replace \(directory.path): it is not a seeded history")
            return
        }
        try fileManager.removeItem(at: directory)
    }

    var random = SplitMix64(state: UInt64(count) &* 7919)
    let clock = ContinuousClock()
    let start = Date().addingTimeInterval(-Double(count) * 41)
    var store = try await ClipboardStore(directory: directory)

    // Insert.
    var imageCount = 0
    var imageTime = Duration.zero
    var otherTime = Duration.zero
    for index in 0..<count {
        let content = syntheticContent(index: index, random: &random)
        let source = random.pick(sourceApps)
        let date = start.addingTimeInterval(Double(index) * 41)
        let isImage = content.kind == .image
        let elapsed = try await clock.measure {
            _ = try await store.insert(content, source: ClipboardSourceApp(bundleID: source.0, name: source.1), at: date)
        }
        if isImage {
            imageCount += 1
            imageTime += elapsed
        } else {
            otherTime += elapsed
        }
        if index % 10 == 0, index % 7 == 0 { try await store.setFavourite(Int64(index + 1), true) }
    }
    let insertSeconds = milliseconds(imageTime + otherTime) / 1000
    let stored = try await store.count()
    await store.close()

    // Cold open and first page, as when the panel opens after a launch.
    var coldOpen = Duration.zero
    var coldPage = Duration.zero
    coldOpen = try await clock.measure { store = try await ClipboardStore(directory: directory) }
    coldPage = try await clock.measure { _ = try await store.page(limit: 50) }
    var warmPages: [Double] = []
    for _ in 0..<50 {
        let elapsed = try await clock.measure { _ = try await store.page(limit: 50) }
        warmPages.append(milliseconds(elapsed))
    }
    // Paging deep into the history.
    var cursor: ClipboardCursor?
    var deepPages: [Double] = []
    for _ in 0..<20 {
        var page: [ClipboardItem] = []
        let elapsed = try await clock.measure { page = try await store.page(after: cursor, limit: 50) }
        guard let last = page.last else { break }
        cursor = last.cursor
        deepPages.append(milliseconds(elapsed))
    }

    // Search: prefixes as typed, two words, accents, a kind filter.
    var searchTimes: [Double] = []
    var hits = 0
    for iteration in 0..<400 {
        let word = random.pick(words)
        let prefix = String(word.prefix(random.int(2...5)))
        var query = ClipboardQuery(text: prefix)
        switch iteration % 4 {
        case 1: query.text = "\(prefix) \(String(random.pick(words).prefix(3)))"
        case 2: query.kinds = [random.pick([ClipboardContentKind.text, .link, .file])]
        case 3: query.text = word.folding(options: .diacriticInsensitive, locale: nil)
        default: break
        }
        var page: [ClipboardItem] = []
        let request = query
        let elapsed = try await clock.measure { page = try await store.page(request, limit: 50) }
        hits += page.isEmpty ? 0 : 1
        searchTimes.append(milliseconds(elapsed))
    }

    let disk = Double(ClipboardStore.diskUsage(of: directory)) / 1_048_576
    let databaseAttributes = try? fileManager.attributesOfItem(atPath: directory.appendingPathComponent("clipboard.sqlite").path)
    let databaseSize = (databaseAttributes?[.size] as? NSNumber)?.intValue ?? 0
    await store.close()

    print("N = \(count) (\(stored) stored after deduplication, \(imageCount) images)")
    print("  insert        \(format(Double(count) / insertSeconds, 0)) items/s overall"
        + " · text, links, colours, files: \(format(milliseconds(otherTime) / Double(max(1, count - imageCount)), 3)) ms each"
        + " · images: \(format(milliseconds(imageTime) / Double(max(1, imageCount)), 2)) ms each")
    print("  open          \(format(milliseconds(coldOpen))) ms (cold, with migration check)")
    print("  first page    \(format(milliseconds(coldPage))) ms cold · p50 \(format(percentile(warmPages, 0.5))) ms · p95 \(format(percentile(warmPages, 0.95))) ms warm (50 rows)")
    print("  next pages    p50 \(format(percentile(deepPages, 0.5))) ms · p95 \(format(percentile(deepPages, 0.95))) ms (\(deepPages.count) pages of 50)")
    print("  search        p50 \(format(percentile(searchTimes, 0.5))) ms · p95 \(format(percentile(searchTimes, 0.95))) ms · max \(format(searchTimes.max() ?? 0)) ms"
        + " (\(searchTimes.count) queries, \(hits) with results)")
    print("  disk          \(format(disk)) MB in the folder · database \(format(Double(databaseSize) / 1_048_576)) MB")
    print("  memory        \(format(footprintMegabytes(), 1)) MB physical footprint of this process")
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard let folderPath = arguments.first, !folderPath.hasPrefix("--") else {
    print("usage: MonoClipboardBench <folder> [--counts 100,1000,10000]")
    exit(2)
}
var counts = [100, 1000, 10000]
if let flag = arguments.firstIndex(of: "--counts"), arguments.indices.contains(flag + 1) {
    counts = arguments[flag + 1].split(separator: ",").compactMap { Int($0) }.filter { $0 > 0 }
}
let root = URL(fileURLWithPath: folderPath, isDirectory: true)
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
#if DEBUG
print("note: debug build. Use `swift run -c release MonoClipboardBench` for numbers worth quoting.")
#endif
print("MonoClipboardBench · synthetic data in \(root.path)")
print("baseline memory \(format(footprintMegabytes(), 1)) MB")
for count in counts {
    try await run(count: count, in: root)
}
