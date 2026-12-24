// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UniformTypeIdentifiers

// What the Shelf holds, and why it may refuse something. Values only.

/// The families the Shelf tells apart, for a glyph and one word.
public enum ShelfItemKind: String, Codable, Sendable, CaseIterable {
    case folder, image, video, audio, document, archive, application, other

    public init(contentType: UTType?, isDirectory: Bool) {
        guard let type = contentType else {
            self = isDirectory ? .folder : .other
            return
        }
        self = if type.conforms(to: .application) { .application }
        else if type.conforms(to: .folder) || type.conforms(to: .volume) { .folder }
        else if type.conforms(to: .image) { .image }
        else if type.conforms(to: .movie) || type.conforms(to: .video) { .video }
        else if type.conforms(to: .audio) { .audio }
        else if type.conforms(to: .archive) || type.conforms(to: .diskImage) { .archive }
        else if type.conforms(to: .text) || type.conforms(to: .pdf) || type.conforms(to: .compositeContent)
            || type.conforms(to: .spreadsheet) || type.conforms(to: .presentation) { .document }
        // A package (a bundle shown as one file) is a document of its application.
        else if isDirectory { type.conforms(to: .package) ? .document : .folder }
        else { .other }
    }

    public var symbolName: String {
        switch self {
        case .folder: "folder"
        case .image: "photo"
        case .video: "film"
        case .audio: "waveform"
        case .document: "doc.text"
        case .archive: "archivebox"
        case .application: "app"
        case .other: "doc"
        }
    }

    /// Localisation key.
    public var title: String {
        switch self {
        case .folder: "Folder"
        case .image: "Image"
        case .video: "Video"
        case .audio: "Audio"
        case .document: "Document"
        case .archive: "Archive"
        case .application: "Application"
        case .other: "File"
        }
    }
}

public struct ShelfItem: Identifiable, Codable, Equatable, Sendable {
    /// Where the content is.
    public enum Source: Codable, Equatable, Sendable {
        /// The user's own file, wherever it is. MONO keeps a bookmark and
        /// never deletes, moves or changes the file.
        case original(bookmark: Data)
        /// A file MONO wrote in its own folder, because the content had none.
        /// `box` is the folder made for it inside `ShelfFolder.contents`.
        case owned(box: UUID, fileName: String)
    }

    public let id: UUID
    public internal(set) var name: String
    public internal(set) var kind: ShelfItemKind
    /// `nil` for a folder: measuring one means reading all of it.
    public internal(set) var byteCount: Int64?
    /// For a folder, how many things are directly in it.
    public internal(set) var childCount: Int?
    public internal(set) var source: Source
    public let addedAt: Date

    init(id: UUID = UUID(), name: String, kind: ShelfItemKind, byteCount: Int64?, childCount: Int? = nil, source: Source, addedAt: Date) {
        self.id = id
        self.name = name
        self.kind = kind
        self.byteCount = byteCount
        self.childCount = childCount
        self.source = source
        self.addedAt = addedAt
    }

    /// True when MONO holds the only copy it knows of.
    public var isOwned: Bool {
        if case .owned = source { return true }
        return false
    }
}

/// What became of the file behind an item, as last looked up.
public enum ShelfItemStatus: Equatable, Sendable {
    /// Not looked up yet.
    case unknown
    case available
    /// Deleted, or moved where the system cannot follow.
    case missing
    /// Still there, in the Trash.
    case inTrash
    /// The bookmark cannot be read any more.
    case invalidReference
    /// On a disk or a server that is not connected.
    case volumeUnavailable

    public var isUsable: Bool { self == .available }
    /// Something the user should be told about.
    public var isProblem: Bool { self != .available && self != .unknown }
}

public struct ShelfResolution: Equatable, Sendable {
    public var status: ShelfItemStatus
    public var url: URL?

    static let unknown = ShelfResolution(status: .unknown, url: nil)
}

/// Why something was not placed on the Shelf.
public enum ShelfRefusalReason: Equatable, Sendable {
    case limitReached(Int)
    case alreadyThere
    /// A web address, text: nothing that is a file.
    case notAFile
    /// Not there, or MONO may not look at it.
    case unreadable
    /// The content would have to be copied, and is over the limit (bytes).
    case tooLarge(Int64)
    /// MONO's own folder reached its limit (bytes).
    case storageFull(Int64)
    case couldNotWrite
    /// Another application promised a file and did not deliver it.
    case notDelivered
    case shelfIsOff
}

public struct ShelfRefusal: Equatable, Sendable {
    /// For the user's eyes. Never logged.
    public let name: String
    public let reason: ShelfRefusalReason
}

/// The answer to every attempt to place something: what came in, what did
/// not, and why.
public struct ShelfAddReport: Equatable, Sendable {
    public var accepted: [ShelfItem.ID] = []
    public var refused: [ShelfRefusal] = []

    public init() {}

    mutating func refuse(_ name: String, _ reason: ShelfRefusalReason) {
        refused.append(ShelfRefusal(name: name, reason: reason))
    }

    mutating func merge(_ other: ShelfAddReport) {
        accepted += other.accepted
        refused += other.refused
    }
}

/// Content that has no file: an image dragged from a page, a capture.
public struct ShelfContent: Sendable {
    public let data: Data
    public let type: UTType
    /// With or without an extension; `nil` takes the name of the type.
    public let suggestedName: String?

    public init(data: Data, type: UTType, suggestedName: String? = nil) {
        self.data = data
        self.type = type
        self.suggestedName = suggestedName
    }
}

/// The limits in force, read from the settings at each addition.
struct ShelfLimits: Equatable, Sendable {
    var maxItems = 50
    /// Largest content MONO agrees to write itself, in bytes.
    var maxContentBytes: Int64 = 200 * 1_000_000
    /// Everything MONO wrote for the Shelf, together, in bytes.
    var maxTotalBytes: Int64 = 1_000 * 1_000_000
}

enum ShelfNames {
    /// A name that is one path component, visible, and of a reasonable length.
    static func sanitised(_ proposed: String, fallback: String = "File") -> String {
        var name = proposed.unicodeScalars.reduce(into: "") { result, scalar in
            if scalar == "/" || scalar == ":" { result += "-" }
            else if !CharacterSet.controlCharacters.contains(scalar), !CharacterSet.newlines.contains(scalar) {
                result.unicodeScalars.append(scalar)
            }
        }
        name = name.trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { return fallback }
        // The file system takes 255 bytes; keep room for " 100" and the extension.
        let ext = (name as NSString).pathExtension
        let keepsExtension = !ext.isEmpty && ext.utf8.count <= 20
        var stem = keepsExtension ? (name as NSString).deletingPathExtension : name
        while stem.utf8.count > 200 { stem.removeLast() }
        return keepsExtension ? "\(stem).\(ext)" : stem
    }

    /// `name`, or "name 2", "name 3"… when it is taken. Case is ignored, as
    /// the file system does.
    static func unique(_ name: String, taken: Set<String>) -> String {
        let used = Set(taken.map { $0.lowercased() })
        guard used.contains(name.lowercased()) else { return name }
        let ext = (name as NSString).pathExtension
        let stem = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        var number = 2
        while true {
            let candidate = ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)"
            if !used.contains(candidate.lowercased()) { return candidate }
            number += 1
        }
    }
}
