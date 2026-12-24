// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import Testing
@testable import MonoClipboard

@MainActor
@Suite("Reading the pasteboard")
struct PasteboardReaderTests {
    let pasteboard = FakePasteboard()
    let editor = ClipboardSourceApp(bundleID: "com.example.editor", name: "Editor")

    private func read(_ policy: ClipboardCapturePolicy = ClipboardCapturePolicy()) -> PasteboardReadResult {
        PasteboardReader.read(pasteboard, policy: policy, frontmostApp: editor)
    }

    private func content(_ policy: ClipboardCapturePolicy = ClipboardCapturePolicy()) -> ClipboardContent? {
        if case .content(let content, _) = read(policy) { return content }
        return nil
    }

    @Test("plain text")
    func text() {
        pasteboard.copy("Meeting moved to Thursday")
        #expect(content() == ClipboardContent(kind: .text, body: .text("Meeting moved to Thursday")))
    }

    @Test("text keeps small RTF and HTML, drops large ones")
    func richText() {
        let rtf = Data("{\\rtf1 hello}".utf8)
        let hugeHTML = Data(repeating: 0x20, count: 300 * 1024)
        pasteboard.copy("hello", extra: [PasteboardTypeName.rtf: rtf, PasteboardTypeName.html: hugeHTML])
        let result = content()
        #expect(result?.rtf == rtf)
        #expect(result?.html == nil)

        var plainOnly = ClipboardCapturePolicy()
        plainOnly.keepsRichText = false
        #expect(content(plainOnly)?.rtf == nil)
    }

    @Test("a URL is a link with its host")
    func link() {
        pasteboard.copy("https://www.example.com/docs")
        #expect(content() == ClipboardContent(kind: .link, body: .text("https://www.example.com/docs"), detail: "www.example.com"))
    }

    @Test("a URL type without text is a link")
    func urlType() {
        pasteboard.put([PasteboardTypeName.url: Data("https://example.org/".utf8)])
        #expect(content()?.kind == .link)
    }

    @Test("a colour is detected and keeps the original text")
    func color() {
        pasteboard.copy("rgb(255, 136, 0)")
        #expect(content() == ClipboardContent(kind: .color, body: .text("rgb(255, 136, 0)"), detail: "#FF8800"))
    }

    @Test("with colour detection off, a colour is ordinary text")
    func colorDetectionOff() {
        var policy = ClipboardCapturePolicy()
        policy.enabledKinds.remove(.color)
        pasteboard.copy("#FF8800")
        #expect(content(policy)?.kind == .text)
    }

    @Test("file references are stored as paths; a folder keeps its trailing slash")
    func files() {
        let file = URL(fileURLWithPath: "/Users/example/Documents/Report.pdf")
        let folder = URL(fileURLWithPath: "/Users/example/Projects", isDirectory: true)
        pasteboard.put([PasteboardTypeName.string: Data("Report.pdf".utf8), PasteboardTypeName.tiff: Data([1])], files: [file, folder])
        #expect(content() == ClipboardContent(
            kind: .file, body: .files(["/Users/example/Documents/Report.pdf", "/Users/example/Projects/"])
        ))
    }

    @Test("an image")
    func image() {
        let png = TestImage.data()
        pasteboard.put([PasteboardTypeName.png: png])
        #expect(content() == ClipboardContent(kind: .image, body: .image(png, typeIdentifier: PasteboardTypeName.png)))
    }

    @Test("an image copied from a browser comes with its address: still an image")
    func imageWithURL() {
        pasteboard.put([PasteboardTypeName.png: TestImage.data(), PasteboardTypeName.string: Data("https://example.com/a.png".utf8)])
        #expect(content()?.kind == .image)
    }

    @Test("text copied from an office app comes with a picture of it: still text")
    func textWithPicture() {
        pasteboard.put([PasteboardTypeName.tiff: TestImage.data(type: .tiff), PasteboardTypeName.string: Data("Q3 revenue\t1200".utf8)])
        #expect(content()?.kind == .text)
    }

    @Test("an image over the size limit is skipped")
    func largeImage() {
        var policy = ClipboardCapturePolicy()
        policy.maxImageBytes = 100
        pasteboard.put([PasteboardTypeName.png: TestImage.data()])
        #expect(read(policy) == .skipped(.tooLarge))
    }

    @Test("a text over the size limit is skipped, not truncated")
    func largeText() {
        var policy = ClipboardCapturePolicy()
        policy.maxTextBytes = 10
        pasteboard.copy("this is longer than ten bytes")
        #expect(read(policy) == .skipped(.tooLarge))
    }

    @Test("empty and whitespace-only pasteboards are skipped")
    func empty() {
        pasteboard.put([:])
        #expect(read() == .skipped(.empty))
        pasteboard.copy("  \n\t ")
        #expect(read() == .skipped(.empty))
    }

    @Test("nspasteboard.org markers are honoured without reading the content", arguments: [
        (PasteboardTypeName.concealed, ClipboardSkipReason.concealed),
        (PasteboardTypeName.transient, ClipboardSkipReason.transient),
        (PasteboardTypeName.autoGenerated, ClipboardSkipReason.autoGenerated),
        ("com.agilebits.onepassword", ClipboardSkipReason.concealed),
        ("de.petermaurer.TransientPasteboardType", ClipboardSkipReason.concealed),
        (PasteboardTypeName.monoOwnWrite, ClipboardSkipReason.ownWrite),
    ])
    func markers(marker: String, reason: ClipboardSkipReason) {
        pasteboard.copy("correct horse battery staple", markers: [marker])
        #expect(read() == .skipped(reason))
        #expect(pasteboard.contentReads == 0)
    }

    @Test("copies from an excluded application are skipped without reading the content")
    func excludedApp() {
        var policy = ClipboardCapturePolicy()
        policy.excludedBundleIDs = ["com.example.editor"]
        pasteboard.copy("anything")
        #expect(read(policy) == .skipped(.excludedApp))
        #expect(pasteboard.contentReads == 0)

        policy.excludedBundleIDs = ["com.example.other"]
        #expect(content(policy)?.kind == .text)
    }

    @Test("an application that declares itself is used for attribution and exclusion")
    func declaredSource() {
        pasteboard.copy("typed by a helper", extra: [PasteboardTypeName.source: Data("com.example.expander".utf8)])
        guard case .content(_, let source) = read() else {
            Issue.record("expected content")
            return
        }
        #expect(source?.bundleID == "com.example.expander")

        var policy = ClipboardCapturePolicy()
        policy.excludedBundleIDs = ["com.example.expander"]
        #expect(read(policy) == .skipped(.excludedApp))
    }

    @Test("disabled kinds are skipped", arguments: [ClipboardContentKind.text, .link, .image, .file])
    func disabledKinds(kind: ClipboardContentKind) {
        var policy = ClipboardCapturePolicy()
        policy.enabledKinds.remove(kind)
        switch kind {
        case .text: pasteboard.copy("some words")
        case .link: pasteboard.copy("https://example.com")
        case .image: pasteboard.put([PasteboardTypeName.png: TestImage.data()])
        case .file: pasteboard.put([:], files: [URL(fileURLWithPath: "/tmp/a.txt")])
        case .color: break
        }
        #expect(read(policy) == .skipped(.kindDisabled))
    }

    @Test("likely secrets are skipped when the filter is on, kept when it is off")
    func sensitive() {
        pasteboard.copy("4242 4242 4242 4242")
        #expect(read() == .skipped(.sensitive))
        var policy = ClipboardCapturePolicy()
        policy.filtersSensitiveContent = false
        #expect(content(policy)?.kind == .text)
    }

    @Test("when macOS denies or would prompt, nothing is read", arguments: [PasteboardAccess.denied, .asksEveryTime])
    func accessDenied(access: PasteboardAccess) {
        pasteboard.copy("text")
        pasteboard.access = access
        #expect(read() == .skipped(.accessDenied))
        #expect(pasteboard.contentReads == 0)
    }
}

/// `SystemPasteboard` against a private, uniquely named pasteboard created
/// for the test and released at the end. The general pasteboard is not used.
@MainActor
@Suite("NSPasteboard adapter")
struct SystemPasteboardTests {
    private func withPrivatePasteboard(_ body: (SystemPasteboard, NSPasteboard) -> Void) {
        let raw = NSPasteboard(name: NSPasteboard.Name("studio.sedra.mono.tests.\(UUID().uuidString)"))
        defer { raw.releaseGlobally() }
        body(SystemPasteboard(raw), raw)
    }

    @Test("text written by MONO carries its marker and reads back")
    func textRoundTrip() {
        withPrivatePasteboard { pasteboard, _ in
            let before = pasteboard.changeCount
            let rtf = Data("{\\rtf1 hi}".utf8)
            let after = pasteboard.write(ClipboardContent(kind: .text, body: .text("héllo"), rtf: rtf))
            #expect(after != before)
            #expect(after == pasteboard.changeCount)
            #expect(pasteboard.types().contains(PasteboardTypeName.monoOwnWrite))
            #expect(pasteboard.string(forType: PasteboardTypeName.string) == "héllo")
            #expect(pasteboard.data(forType: PasteboardTypeName.rtf) == rtf)
            #expect(PasteboardReader.read(pasteboard, policy: ClipboardCapturePolicy(), frontmostApp: nil) == .skipped(.ownWrite))
        }
    }

    @Test("content written by another application is read by kind")
    func foreignContent() {
        withPrivatePasteboard { pasteboard, raw in
            raw.clearContents()
            raw.setString("https://example.com/x", forType: .string)
            guard case .content(let link, _) = PasteboardReader.read(pasteboard, policy: ClipboardCapturePolicy(), frontmostApp: nil) else {
                Issue.record("expected a link")
                return
            }
            #expect(link.kind == .link)

            raw.clearContents()
            raw.writeObjects([URL(fileURLWithPath: "/Users/Shared/mono-test/a.txt") as NSURL, URL(fileURLWithPath: "/Users/Shared/mono-test/b.txt") as NSURL])
            guard case .content(let files, _) = PasteboardReader.read(pasteboard, policy: ClipboardCapturePolicy(), frontmostApp: nil) else {
                Issue.record("expected files")
                return
            }
            #expect(files.body == .files(["/Users/Shared/mono-test/a.txt", "/Users/Shared/mono-test/b.txt"]))

            raw.clearContents()
            raw.setData(TestImage.data(), forType: .png)
            guard case .content(let image, _) = PasteboardReader.read(pasteboard, policy: ClipboardCapturePolicy(), frontmostApp: nil) else {
                Issue.record("expected an image")
                return
            }
            #expect(image.kind == .image)

            let concealed = NSPasteboard.PasteboardType(PasteboardTypeName.concealed)
            raw.declareTypes([.string, concealed], owner: nil)
            raw.setString("secret", forType: .string)
            raw.setData(Data(), forType: concealed)
            #expect(PasteboardReader.read(pasteboard, policy: ClipboardCapturePolicy(), frontmostApp: nil) == .skipped(.concealed))
        }
    }

    @Test("files and images written by MONO read back and carry the marker")
    func filesAndImages() {
        withPrivatePasteboard { pasteboard, _ in
            pasteboard.write(ClipboardContent(kind: .file, body: .files(["/Users/Shared/mono-test/a.txt", "/Users/Shared/mono-test/dir/"])))
            #expect(pasteboard.fileURLs().map(\.path) == ["/Users/Shared/mono-test/a.txt", "/Users/Shared/mono-test/dir"])
            #expect(pasteboard.types().contains(PasteboardTypeName.monoOwnWrite))

            let png = TestImage.data()
            pasteboard.write(ClipboardContent(kind: .image, body: .image(png, typeIdentifier: PasteboardTypeName.png)))
            #expect(pasteboard.data(forType: PasteboardTypeName.png) == png)
            #expect(pasteboard.types().contains(PasteboardTypeName.monoOwnWrite))
        }
    }
}
