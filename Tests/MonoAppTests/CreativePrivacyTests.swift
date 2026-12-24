// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCreative
import Testing
@testable import MonoClipboard

/// Two modules that do not know each other, on one private pasteboard: what
/// Creative writes is what Clipboard's own reader refuses.
@MainActor
@Suite("Integration · Clipboard's history leaves Creative's captures out")
struct CreativePrivacyTests {
    private func read(_ write: (CreativePasteboard) -> Void) -> PasteboardReadResult {
        let board = NSPasteboard(name: .init("mono.test.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        write(CreativePasteboard(board))
        return PasteboardReader.read(SystemPasteboard(board), policy: ClipboardCapturePolicy(), frontmostApp: nil)
    }

    @Test("a capture and a recognised text are refused as concealed; a colour is an ordinary copy")
    func refused() {
        #expect(read { $0.copyPrivateImage(Data([0x89, 0x50, 0x4E, 0x47])) } == .skipped(.concealed))
        #expect(read { $0.copyPrivateText("Opening hours") } == .skipped(.concealed))
        guard case .content(let content, _) = read({ $0.copyColor("#FF5C9A") }) else {
            Issue.record("a colour is recorded")
            return
        }
        #expect(content.kind == .color && content.detail == "#FF5C9A")
    }

    @Test("the markers are the ones Clipboard checks")
    func markers() {
        #expect(CreativePasteboard.privateMarkers == [PasteboardTypeName.concealed, PasteboardTypeName.transient])
    }
}
