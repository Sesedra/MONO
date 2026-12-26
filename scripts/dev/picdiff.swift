// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

// Compares folders of PNG files of the same names, for scripts/dev/pictures.sh:
//
//   picdiff <before> <before-again> <after> [<folder for the marked pictures>]
//
// What differs between the two renders of "before" (the clock, a figure read
// from this Mac, a drawing that moves) is noise: the squares it touches, and
// their neighbours, are left out. What else differs in "after" is reported:
// how many pixels, and the boxes that hold them, in points from the top left.
// Exit status 1 when something differs or is missing.
import AppKit

struct Picture {
    let width: Int, height: Int
    let bytes: [UInt8]

    init?(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        width = image.width
        height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard isDrawn else { return nil }
        self.bytes = bytes
    }
}

let square = 16
/// A step of rounding in one channel is not a change anybody made.
let tolerance = 2
/// Neither is a handful of pixels on the edge of a letter: two renders of the
/// same code can differ by that. Counted and printed, not reported as a change.
let handful = 8

struct Squares {
    let columns: Int, rows: Int
    var counts: [Int]

    /// Differing pixels, by square.
    init(_ a: Picture, _ b: Picture) {
        columns = (a.width + square - 1) / square
        rows = (a.height + square - 1) / square
        counts = Array(repeating: 0, count: columns * rows)
        for y in 0..<a.height {
            for x in 0..<a.width {
                let at = (y * a.width + x) * 4
                for channel in 0..<4 where abs(Int(a.bytes[at + channel]) - Int(b.bytes[at + channel])) > tolerance {
                    counts[(y / square) * columns + x / square] += 1
                    break
                }
            }
        }
    }

    func neighbours(_ index: Int) -> [Int] {
        let x = index % columns, y = index / columns
        return (max(0, y - 1)...min(rows - 1, y + 1)).flatMap { row in
            (max(0, x - 1)...min(columns - 1, x + 1)).map { row * columns + $0 }
        }
    }

    /// Groups of touching squares that differ, as boxes in pixels.
    func boxes() -> [CGRect] {
        var seen = Set<Int>(), found: [CGRect] = []
        for start in counts.indices where counts[start] > 0 && !seen.contains(start) {
            var pending = [start], box = CGRect.null
            seen.insert(start)
            while let one = pending.popLast() {
                box = box.union(CGRect(x: one % columns * square, y: one / columns * square, width: square, height: square))
                for next in neighbours(one) where counts[next] > 0 && seen.insert(next).inserted { pending.append(next) }
            }
            found.append(box)
        }
        return found
    }
}

func mark(_ picture: Picture, _ boxes: [CGRect], to url: URL) {
    var bytes = picture.bytes
    bytes.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(
            data: buffer.baseAddress, width: picture.width, height: picture.height, bitsPerComponent: 8,
            bytesPerRow: picture.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        context.setStrokeColor(CGColor(red: 1, green: 0, blue: 0.4, alpha: 1))
        context.setLineWidth(3)
        for box in boxes {
            context.stroke(CGRect(x: box.minX, y: CGFloat(picture.height) - box.maxY, width: box.width, height: box.height))
        }
        guard let image = context.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }
}

let arguments = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
guard arguments.count >= 3 else {
    print("usage: picdiff <before> <before-again> <after> [<marked pictures>]")
    exit(2)
}
func names(_ folder: URL) -> Set<String> {
    Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".png") })
}
let all = names(arguments[0]).union(names(arguments[2])).sorted()
guard !all.isEmpty else { print("no picture to compare"); exit(2) }

var changed = 0
var strays: [String] = []
var ignoredSquares = 0, totalSquares = 0
for name in all {
    guard let before = Picture(arguments[0].appendingPathComponent(name)) else { print("\(name): only after"); changed += 1; continue }
    guard let after = Picture(arguments[2].appendingPathComponent(name)) else { print("\(name): only before"); changed += 1; continue }
    guard let again = Picture(arguments[1].appendingPathComponent(name)), again.width == before.width, again.height == before.height
    else { print("\(name): the two renders of the same commit do not compare"); changed += 1; continue }
    guard before.width == after.width, before.height == after.height else {
        print("\(name): \(before.width)×\(before.height) px became \(after.width)×\(after.height) px")
        changed += 1
        continue
    }
    let noise = Squares(before, again)
    var difference = Squares(before, after)
    var ignored = Set<Int>()
    for index in noise.counts.indices where noise.counts[index] > 0 { ignored.formUnion(noise.neighbours(index)) }
    for index in ignored { difference.counts[index] = 0 }
    ignoredSquares += ignored.count
    totalSquares += difference.counts.count
    let pixels = difference.counts.reduce(0, +)
    guard pixels > 0 else { continue }
    guard pixels > handful else { strays.append("\(name) (\(pixels))"); continue }
    changed += 1
    let boxes = difference.boxes()
    // The renders are at two pixels a point.
    let text = boxes.prefix(6).map { "(\(Int($0.minX / 2)), \(Int($0.minY / 2))) \(Int($0.width / 2))×\(Int($0.height / 2))" }.joined(separator: ", ")
    print("\(name): \(pixels) pixels, \(boxes.count) box(es) in points: \(text)\(boxes.count > 6 ? ", …" : "")")
    if arguments.count > 3 { mark(after, boxes, to: arguments[3].appendingPathComponent(name)) }
}
if !strays.isEmpty { print("\(handful) pixels or fewer, not counted: \(strays.joined(separator: ", "))") }
let share = totalSquares > 0 ? 100 * Double(ignoredSquares) / Double(totalSquares) : 0
print("\(all.count) pictures compared, \(changed) differ. Left out because the same commit draws them differently from one minute to the next: \(String(format: "%.1f", share)) % of the surface.")
exit(changed > 0 ? 1 : 0)
