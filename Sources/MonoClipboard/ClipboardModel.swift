// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoCore
import os

/// One row of the history, as the list shows it. It never carries the full
/// content: a long text is represented by `preview`, an image by the name of
/// its blob. The full content is read only when the item is copied again.
public struct ClipboardItem: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let kind: ClipboardContentKind
    /// Single-line excerpt: the text, the URL, the file names. Empty for images.
    public let preview: String
    /// Host of a link, `#RRGGBB` of a colour, folder of a file. `nil` otherwise.
    public let detail: String?
    /// Size of the stored content in bytes.
    public let byteCount: Int
    public let pixelWidth: Int?
    public let pixelHeight: Int?
    /// Number of file references; 0 for other kinds.
    public let fileCount: Int
    /// File name of the image in the blob folder.
    public let blobName: String?
    /// Heuristic: the frontmost application when the copy was noticed.
    public let sourceBundleID: String?
    public let sourceName: String?
    public let createdAt: Date
    /// Last time the item was copied (first capture, or re-used from MONO).
    public let usedAt: Date
    public var isFavourite: Bool
    /// When the item removes itself from the history, `nil` for an ordinary
    /// item. Set for content that looked like a one-time code when it was
    /// captured under the "forget after a few minutes" rule.
    public let expiresAt: Date?

    public init(
        id: Int64,
        kind: ClipboardContentKind,
        preview: String,
        detail: String? = nil,
        byteCount: Int = 0,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        fileCount: Int = 0,
        blobName: String? = nil,
        sourceBundleID: String? = nil,
        sourceName: String? = nil,
        createdAt: Date,
        usedAt: Date,
        isFavourite: Bool = false,
        expiresAt: Date? = nil
    ) {
        self.id = id
        self.kind = kind
        self.preview = preview
        self.detail = detail
        self.byteCount = byteCount
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.fileCount = fileCount
        self.blobName = blobName
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.createdAt = createdAt
        self.usedAt = usedAt
        self.isFavourite = isFavourite
        self.expiresAt = expiresAt
    }

    /// Where the next page starts after this item.
    public var cursor: ClipboardCursor { ClipboardCursor(usedAt: usedAt.timeIntervalSince1970, id: id) }
}

/// What the list asks the store for.
public struct ClipboardQuery: Equatable, Sendable {
    /// Words typed by the user. Every word must match, as a prefix.
    public var text: String
    /// `nil` means every kind.
    public var kinds: Set<ClipboardContentKind>?
    public var favouritesOnly: Bool

    public init(text: String = "", kinds: Set<ClipboardContentKind>? = nil, favouritesOnly: Bool = false) {
        self.text = text
        self.kinds = kinds
        self.favouritesOnly = favouritesOnly
    }
}

/// Keyset position in the history (most recently used first).
public struct ClipboardCursor: Equatable, Sendable {
    public let usedAt: Double
    public let id: Int64

    public init(usedAt: Double, id: Int64) {
        self.usedAt = usedAt
        self.id = id
    }
}

/// Content read from the pasteboard, or read back from the store to be
/// written to the pasteboard again.
public struct ClipboardContent: Equatable, Sendable {
    public enum Body: Equatable, Sendable {
        /// Text, link or colour: the exact characters that were copied.
        case text(String)
        /// File references. Paths only; a trailing `/` marks a folder.
        case files([String])
        /// Encoded image data and its uniform type identifier.
        case image(Data, typeIdentifier: String)
    }

    public var kind: ClipboardContentKind
    public var body: Body
    public var detail: String?
    /// Original rich representations of a text, kept only when small.
    public var rtf: Data?
    public var html: Data?
    /// Seconds the item may stay in the history. `nil` (the default) keeps
    /// it under the ordinary retention rules. The reader sets it for a text
    /// that looks like a one-time code; the store turns it into a deadline.
    /// Never set on content read back from the store.
    public var expiresAfter: TimeInterval?

    public init(
        kind: ClipboardContentKind, body: Body, detail: String? = nil, rtf: Data? = nil, html: Data? = nil,
        expiresAfter: TimeInterval? = nil
    ) {
        self.kind = kind
        self.body = body
        self.detail = detail
        self.rtf = rtf
        self.html = html
        self.expiresAfter = expiresAfter
    }
}

/// The application a copy is attributed to.
public struct ClipboardSourceApp: Equatable, Sendable {
    public let bundleID: String?
    public let name: String?

    public init(bundleID: String?, name: String?) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// Why a pasteboard change was not stored. Used for counters and tests;
/// the content itself is never kept or logged.
public enum ClipboardSkipReason: String, Sendable, CaseIterable {
    /// MONO wrote this content itself when the user re-used an item.
    case ownWrite
    case concealed
    case transient
    case autoGenerated
    case excludedApp
    case sensitive
    case kindDisabled
    case tooLarge
    case empty
    /// macOS refuses, or would prompt for, programmatic pasteboard reads.
    case accessDenied
}

/// What the facade tells the rest of MONO about the latest item.
/// `preview` is `nil` unless the user turned previews on.
public struct ClipboardLatestSummary: Equatable, Sendable {
    public let itemID: Int64
    public let kind: ClipboardContentKind
    public let date: Date
    public let preview: String?

    public init(itemID: Int64, kind: ClipboardContentKind, date: Date, preview: String?) {
        self.itemID = itemID
        self.kind = kind
        self.date = date
        self.preview = preview
    }
}

/// Whether macOS lets MONO read the pasteboard without asking each time.
public enum ClipboardCaptureAvailability: Equatable, Sendable {
    case available
    /// System Settings ▸ Privacy & Security ▸ Paste from Other Apps: "Ask".
    case asksEveryTime
    /// Same place: "Deny".
    case deniedBySystem
}

public extension ClipboardContentKind {
    /// SF Symbol used for the kind in lists and in the Island activity.
    var symbolName: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        case .color: "paintpalette"
        }
    }

    /// English key of the kind's name (singular).
    var title: String {
        switch self {
        case .text: "Text"
        case .link: "Link"
        case .image: "Image"
        case .file: "File"
        case .color: "Colour"
        }
    }
}

enum ClipboardLog {
    /// Counts and kinds only. Clipboard content never reaches a log.
    static let logger = Logger(subsystem: MonoLog.subsystem, category: "clipboard")
}

/// A place of MONO that takes files from the history, one explicit act at a time.
@MainActor
public struct ClipboardFilePort {
    /// English key of the menu command.
    public let title: String
    /// False while the place is off: the command is then not offered.
    public let isAvailable: @MainActor () -> Bool
    public let send: @MainActor ([URL]) async -> Void

    public init(title: String, isAvailable: @escaping @MainActor () -> Bool, send: @escaping @MainActor ([URL]) async -> Void) {
        self.title = title
        self.isAvailable = isAvailable
        self.send = send
    }
}
