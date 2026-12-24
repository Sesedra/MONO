// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An image in memory, from a capture or a file the user opened. It lives as
/// long as the panel that shows it. Nothing writes it anywhere by itself.
public struct CreativeImage: Sendable {
    public enum Origin: Equatable, Sendable { case capture(CaptureTarget), file }

    public let cgImage: CGImage
    /// Pixels per point.
    public let scale: CGFloat
    public let origin: Origin
    /// The image was reduced to be opened (`CreativeImageCodec.maximumPixels`).
    public let wasReduced: Bool

    public init(cgImage: CGImage, scale: CGFloat, origin: Origin, wasReduced: Bool = false) {
        self.cgImage = cgImage
        self.scale = max(scale, 1)
        self.origin = origin
        self.wasReduced = wasReduced
    }

    public var pixelSize: CGSize { CGSize(width: cgImage.width, height: cgImage.height) }
    public var pointSize: CGSize { CGSize(width: pixelSize.width / scale, height: pixelSize.height / scale) }
}

public enum CreativeImageError: Error, Equatable, Sendable {
    case unreadable, notAnImage, encoding

    /// Localisation key.
    public var message: String {
        switch self {
        case .unreadable: "This file cannot be read"
        case .notAnImage: "This is not an image MONO can open"
        case .encoding: "The image could not be prepared"
        }
    }
}

/// Pixels in and out. Pure functions, run off the main thread by their callers.
public enum CreativeImageCodec {
    /// An imported image is never decoded beyond this: 40 million pixels,
    /// 160 MB, whatever the file says of itself.
    public static let maximumPixels = 40_000_000

    /// PNG, with the resolution of the display so that a Retina capture opens
    /// at the size it had on screen. No other metadata.
    public static func png(_ image: CreativeImage) throws(CreativeImageError) -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw .encoding
        }
        let dpi = 72 * image.scale
        CGImageDestinationAddImage(destination, image.cgImage, [
            kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw .encoding }
        return data as Data
    }

    /// Draws the pieces of an area that spans displays into one image.
    public static func compose(_ parts: [(image: CGImage, destination: CGRect)], size: CGSize) -> CGImage? {
        // The space of the first display: two displays may differ, and Core
        // Graphics converts the others to it.
        let space = parts.first?.image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
            ?? CGColorSpace(name: CGColorSpace.sRGB)
        guard let space, let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        for part in parts { context.draw(part.image, in: part.destination) }
        return context.makeImage()
    }

    public static func load(_ url: URL) throws(CreativeImageError) -> CreativeImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw .unreadable
        }
        return try load(source)
    }

    public static func load(_ data: Data) throws(CreativeImageError) -> CreativeImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw .unreadable
        }
        return try load(source)
    }

    /// The first image of the file, upright, reduced while it is decoded when
    /// it is larger than the bound.
    private static func load(_ source: CGImageSource) throws(CreativeImageError) -> CreativeImage {
        guard CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
        else { throw .notAnImage }
        let longest = longestSide(width: width, height: height)
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            // Applies the orientation a camera wrote beside the pixels.
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longest,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary) else { throw .notAnImage }
        return CreativeImage(cgImage: image, scale: 1, origin: .file, wasReduced: longest < max(width, height))
    }

    /// The longest side to decode at, in pixels.
    static func longestSide(width: Int, height: Int, maximumPixels: Int = maximumPixels) -> Int {
        let longest = max(width, height)
        let pixels = Double(width) * Double(height)
        guard pixels > Double(maximumPixels) else { return longest }
        return max(1, Int(Double(longest) * (Double(maximumPixels) / pixels).squareRoot()))
    }

    /// "Capture 2026-12-23 at 20.41.07": sortable, and says nothing of what
    /// the image shows.
    public static func fileName(for date: Date, prefix: String, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%@ %04d-%02d-%02d %02d.%02d.%02d", prefix,
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0
        )
    }
}
