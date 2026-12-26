// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation

/// Lyrics files the user gave to MONO, one per song, copied into MONO's own
/// folder. Nothing arrives here but by the user's hand, and nothing leaves:
/// "Erase all local data" removes the folder with the rest.
///
/// A file is named by a digest of the song: the list of what is listened to
/// cannot be read off the folder. Its content is the words, as given.
@MainActor
public struct LyricsLibrary {
    /// A song's words weigh a few kilobytes. More is not lyrics.
    static let maximumBytes = 512 * 1024
    /// What the open panel offers.
    public static let fileExtensions = ["lrc", "txt"]

    public enum Problem: Error, Equatable {
        /// Not a text, too large, or nothing to sing in it.
        case notLyrics
        /// The disk said no.
        case notSaved
    }

    private let folder: URL

    public init(folder: URL) { self.folder = folder }

    /// The same song whatever the capitals and the accents, and whether it
    /// comes from Music or Spotify. `nil`: a song without a title has no words
    /// to keep, they would come back under another one.
    static func key(for track: NowPlayingTrack) -> String? {
        func plain(_ text: String?) -> String {
            (text ?? "").folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en"))
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let title = plain(track.title)
        guard !title.isEmpty else { return nil }
        return SHA256.hash(data: Data("\(title)\n\(plain(track.artist))".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func file(for track: NowPlayingTrack) -> URL? {
        Self.key(for: track).map { folder.appendingPathComponent($0).appendingPathExtension("lrc") }
    }

    func words(for track: NowPlayingTrack) -> String? {
        file(for: track).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// Reads the file at `url` and keeps its words for `track`.
    func keep(contentsOf url: URL, for track: NowPlayingTrack) throws(Problem) {
        guard let destination = file(for: track), let words = Self.read(url), LyricsDocument(words) != nil else { throw .notLyrics }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(words.utf8).write(to: destination, options: .atomic)
        } catch {
            throw .notSaved
        }
        // Another file has other faults.
        setShift(0, for: track)
    }

    /// The words and their shift.
    func forget(_ track: NowPlayingTrack) {
        for file in [file(for: track), shiftFile(for: track)].compactMap(\.self) { try? FileManager.default.removeItem(at: file) }
    }

    // MARK: Shift

    /// Seconds. More than this is another version of the song.
    static let largestShift: TimeInterval = 30

    private func shiftFile(for track: NowPlayingTrack) -> URL? {
        Self.key(for: track).map { folder.appendingPathComponent($0).appendingPathExtension("shift") }
    }

    /// How much later than written the words of this song are sung.
    func shift(for track: NowPlayingTrack) -> TimeInterval {
        guard let file = shiftFile(for: track), let text = try? String(contentsOf: file, encoding: .utf8),
              let milliseconds = Int(text), abs(Double(milliseconds) / 1000) <= Self.largestShift else { return 0 }
        return Double(milliseconds) / 1000
    }

    /// Kept beside the words, which stay as given. False: the disk said no.
    @discardableResult
    func setShift(_ seconds: TimeInterval, for track: NowPlayingTrack) -> Bool {
        guard let file = shiftFile(for: track) else { return false }
        let milliseconds = Int((seconds * 1000).rounded())
        do {
            if milliseconds == 0 {
                if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            } else {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data(String(milliseconds).utf8).write(to: file, options: .atomic)
            }
            return true
        } catch {
            return false
        }
    }

    static func read(_ url: URL) -> String? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), size.isRegularFile == true,
              (1...maximumBytes).contains(size.fileSize ?? 0), let data = try? Data(contentsOf: url), data.count <= maximumBytes
        else { return nil }
        return text(in: data)
    }

    /// LRC files say nothing of their encoding, and old ones are not UTF-8.
    static func text(in data: Data) -> String? {
        if let text = String(data: data, encoding: .utf8) {
            guard !text.contains("\0") else { return data.count > 2 ? guessed(data) : nil }
            return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        }
        return guessed(data)
    }

    private static func guessed(_ data: Data) -> String? {
        var text: NSString?
        let encoding = NSString.stringEncoding(for: data, encodingOptions: [.allowLossyKey: false], convertedString: &text, usedLossyConversion: nil)
        guard encoding != 0, let text = text as String?, !text.contains("\0") else { return nil }
        return text
    }
}

/// What the widget needs to take a file from the user.
@MainActor
public struct LyricsImport {
    let library: LyricsLibrary
    /// Asks for one file. `nil`: the user changed their mind.
    let choose: @MainActor () async -> URL?

    public init(library: LyricsLibrary, choose: @escaping @MainActor () async -> URL?) {
        self.library = library
        self.choose = choose
    }
}
