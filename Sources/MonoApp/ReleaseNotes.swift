// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MonoDesignSystem
import SwiftUI

/// Release notes as MONO draws them: a few kinds of paragraph, made of text.
/// The notes come from the network. They are read as simple Markdown, never as
/// HTML: a tag is dropped, a picture is never fetched, and a link opens only
/// if it is an `https` page.
struct ReleaseNotes: Equatable {
    enum Block: Equatable {
        case heading(String)
        case bullet(String)
        case paragraph(String)
    }

    /// More than this is not notes any more. The pane stays light whatever
    /// the feed says.
    static let maximumLength = 12_000

    let blocks: [Block]

    init(_ text: String) {
        var blocks: [Block] = []
        var paragraph: [String] = []
        func close() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))) }
            paragraph = []
        }
        for raw in text.prefix(Self.maximumLength).split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let marks = line.prefix { $0 == "#" }.count
            if line.isEmpty || line.allSatisfy({ $0 == "-" || $0 == "=" }) {
                close()
            } else if (1...6).contains(marks), line.dropFirst(marks).first == " " {
                close()
                blocks.append(.heading(line.dropFirst(marks).trimmingCharacters(in: .whitespaces)))
            } else if let first = line.first, "-*+•".contains(first), line.dropFirst().first == " " {
                close()
                blocks.append(.bullet(line.dropFirst(2).trimmingCharacters(in: .whitespaces)))
            } else if case .bullet(let text)? = blocks.last, paragraph.isEmpty, raw.first == " " {
                // The rest of a bullet, on an indented line.
                blocks[blocks.count - 1] = .bullet(text + " " + line)
            } else {
                paragraph.append(line)
            }
        }
        close()
        self.blocks = blocks
    }

    /// Bold, italic, code and links of one paragraph.
    static func inline(_ text: String) -> AttributedString {
        guard let parsed = try? AttributedString(
            markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else { return AttributedString(text) }
        var result = AttributedString()
        for run in parsed.runs where run.inlinePresentationIntent?.contains(.inlineHTML) != true {
            var piece = AttributedString(parsed[run.range])
            piece.imageURL = nil
            if let link = run.link {
                // MONO's accent is a grey: the line under it says "link".
                if link.scheme?.lowercased() == "https" { piece.underlineStyle = .single } else { piece.link = nil }
            }
            result.append(piece)
        }
        return result
    }
}

struct ReleaseNotesView: View {
    let notes: ReleaseNotes

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.sm) {
            ForEach(Array(notes.blocks.enumerated()), id: \.offset) { index, block in
                switch block {
                case .heading(let text):
                    Text(ReleaseNotes.inline(text))
                        .monoText(.headline)
                        .padding(.top, index == 0 ? 0 : MonoSpacing.xs)
                        .accessibilityAddTraits(.isHeader)
                case .bullet(let text):
                    HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.sm) {
                        Text(verbatim: "•").monoText(.body, .secondary).accessibilityHidden(true)
                        Text(ReleaseNotes.inline(text)).monoText(.body).fixedSize(horizontal: false, vertical: true)
                    }
                case .paragraph(let text):
                    Text(ReleaseNotes.inline(text)).monoText(.body).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What the installed version brought, written by hand and translated. Seen
/// only by somebody who opens the update pane: MONO never shows it unasked.
struct ReleaseHighlights {
    struct Item: Identifiable {
        let symbol: String
        /// English keys.
        let title: String
        let detail: String
        var id: String { title }
    }

    static let items = [
        Item(symbol: "arrow.down.circle", title: "Updates from inside MONO",
             detail: "Off until you allow it. MONO asks you before it installs."),
        Item(symbol: "cloud.sun", title: "The weather on the Island",
             detail: "For a town you type. Off until you turn it on in Connections."),
        Item(symbol: "network", title: "Connections",
             detail: "Everything that can use the Internet, with what it sends and to whom."),
        Item(symbol: "hand.wave", title: "A new welcome tour",
             detail: "You can see it from General whenever you like."),
    ]
}
