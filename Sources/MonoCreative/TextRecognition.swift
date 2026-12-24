// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation
import os
import Vision

public struct TextRecognitionOptions: Equatable, Sendable {
    /// BCP 47. Empty: Vision finds the language itself.
    public var language: String
    public var correctsText: Bool

    public init(language: String = "", correctsText: Bool = true) {
        self.language = language
        self.correctsText = correctsText
    }
}

public enum TextRecognitionError: Error, Equatable, Sendable {
    case cancelled
    /// Vision's own error code.
    case system(Int)
}

/// A line of text and where it is in the image: 0…1, from the top left.
public struct RecognisedLine: Equatable, Sendable {
    public let text: String
    public let box: CGRect

    public init(text: String, box: CGRect) {
        self.text = text
        self.box = box
    }
}

/// Finds text in an image, on this Mac.
public protocol CreativeTextRecognizing: Sendable {
    /// What this Mac can read, as the system answers now.
    func supportedLanguages() -> [String]
    /// The lines found, top to bottom. Empty when there is no text.
    /// `progress` goes from 0 to 1 and may be called on any thread.
    func recognise(
        _ image: CGImage, options: TextRecognitionOptions, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [RecognisedLine]
}

/// How a large image is cut for recognition. Pure.
///
/// Vision looks at an image whole and loses small text in a very tall one
/// (a long page). So the image is read in bands. Two neighbours overlap by
/// more than the height of a line, and a line belongs to the band whose core
/// holds its centre: none is cut, none is read twice.
struct TextBands: Equatable {
    static let height = 3_000
    static let overlap = 240

    struct Band: Equatable {
        /// Pixels, from the top of the image.
        let top: Int
        let height: Int
        /// The part of the image whose lines this band answers for.
        let core: Range<Int>
    }

    let bands: [Band]

    init(imageHeight: Int, height: Int = height, overlap: Int = overlap) {
        guard imageHeight > height + overlap else {
            bands = [Band(top: 0, height: imageHeight, core: 0..<imageHeight)]
            return
        }
        let step = height - overlap
        let count = Int((Double(imageHeight - overlap) / Double(step)).rounded(.up))
        bands = (0..<count).map { index in
            let top = index * step
            let bottom = min(top + height, imageHeight)
            let start = index == 0 ? 0 : top + overlap / 2
            let end = index == count - 1 ? imageHeight : top + step + overlap / 2
            return Band(top: top, height: bottom - top, core: start..<end)
        }
    }
}

/// Vision's text recogniser (`VNRecognizeTextRequest`, which every macOS that
/// MONO supports has). Nothing leaves the Mac: the request has no network
/// form. One band at a time, so memory is bounded by the image and one band.
public struct VisionTextRecognizer: CreativeTextRecognizing {
    /// Vision requests block their thread: they get a queue of their own
    /// rather than a thread of Swift's cooperative pool.
    private static let queue = DispatchQueue(label: "studio.sedra.mono.creative.text", qos: .userInitiated)

    public init() {}

    public func supportedLanguages() -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        return (try? request.supportedRecognitionLanguages()) ?? []
    }

    public func recognise(
        _ image: CGImage, options: TextRecognitionOptions, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [RecognisedLine] {
        let job = Job()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                Self.queue.async {
                    continuation.resume(with: Result { try Self.run(image, options: options, job: job, progress: progress) })
                }
            }
        } onCancel: {
            job.cancel()
        }
    }

    /// The request being performed, so that a cancellation reaches it.
    private final class Job: Sendable {
        private struct State { var isCancelled = false; nonisolated(unsafe) var request: VNRequest? }
        private let state = OSAllocatedUnfairLock(uncheckedState: State())

        func begin(_ request: VNRequest) -> Bool {
            state.withLockUnchecked { state in
                guard !state.isCancelled else { return false }
                state.request = request
                return true
            }
        }

        var isCancelled: Bool { state.withLockUnchecked(\.isCancelled) }

        func cancel() {
            let request = state.withLockUnchecked { state -> VNRequest? in
                state.isCancelled = true
                return state.request
            }
            // Documented as safe from another thread than the one performing.
            request?.cancel()
        }
    }

    private static func run(
        _ image: CGImage, options: TextRecognitionOptions, job: Job, progress: @Sendable (Double) -> Void
    ) throws -> [RecognisedLine] {
        let bands = TextBands(imageHeight: image.height).bands
        var lines: [RecognisedLine] = []
        for (index, band) in bands.enumerated() {
            try autoreleasepool {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = options.correctsText
                if options.language.isEmpty {
                    request.automaticallyDetectsLanguage = true
                } else {
                    request.recognitionLanguages = [options.language]
                }
                guard job.begin(request) else { throw TextRecognitionError.cancelled }
                let part = bands.count == 1 ? image : image.cropping(
                    to: CGRect(x: 0, y: band.top, width: image.width, height: band.height)
                )
                guard let part else { throw TextRecognitionError.system(0) }
                do {
                    try VNImageRequestHandler(cgImage: part).perform([request])
                } catch {
                    if job.isCancelled { throw TextRecognitionError.cancelled }
                    throw TextRecognitionError.system((error as NSError).code)
                }
                if job.isCancelled { throw TextRecognitionError.cancelled }
                for observation in request.results ?? [] {
                    // Vision counts from the bottom of the band, 0 to 1.
                    let centre = band.top + Int((1 - observation.boundingBox.midY) * Double(band.height))
                    let owned = min(max(centre, 0), image.height - 1)
                    guard band.core.contains(owned), let text = observation.topCandidates(1).first?.string else { continue }
                    let box = observation.boundingBox
                    let (share, start) = (Double(band.height) / Double(image.height), Double(band.top) / Double(image.height))
                    lines.append(RecognisedLine(text: text, box: CGRect(
                        x: box.minX, y: start + (1 - box.maxY) * share, width: box.width, height: box.height * share
                    )))
                }
            }
            progress(Double(index + 1) / Double(bands.count))
        }
        return lines
    }
}
