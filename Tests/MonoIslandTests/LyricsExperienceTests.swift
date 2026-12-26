// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import Foundation
import MonoCore
import Testing
@testable import MonoDesignSystem
@testable import MonoIsland

private let timed = "[00:01.00]One\n[00:03.00]Two\n[00:05.00]Three\n[00:07.00]Four\n[01:40.00]Far"

@MainActor
private func folder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("mono-lyrics-\(UUID().uuidString)", isDirectory: true)
}

private func write(_ data: Data, _ name: String = "words.lrc") throws -> URL {
    let place = FileManager.default.temporaryDirectory.appendingPathComponent("mono-given-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    let url = place.appendingPathComponent(name)
    try data.write(to: url)
    return url
}

@MainActor
@Suite("Lyrics · files")
struct LyricsLibraryTests {
    private let song = NowPlayingTrack(identity: "1", title: "Été  Indien", artist: "Joe Dassin", duration: 270)

    @Test("a file is kept for its song, found from another player, and forgotten; its name says nothing")
    func keeping() throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = LyricsLibrary(folder: folder)
        #expect(library.words(for: song) == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path), "nothing on disk before the first file")
        try library.keep(contentsOf: write(Data(timed.utf8)), for: song)
        #expect(library.words(for: song) == timed)
        #expect(library.words(for: NowPlayingTrack(identity: "spotify:9", title: "ete indien", artist: "JOE DASSIN")) == timed)
        #expect(library.words(for: NowPlayingTrack(identity: "1", title: "Été indien", artist: "Someone else")) == nil)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(names.count == 1 && !names[0].lowercased().contains("indien"))
        library.forget(song)
        #expect(library.words(for: song) == nil)
    }

    @Test("what is not a text with words is refused, and what was there stays")
    func refusing() throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = LyricsLibrary(folder: folder)
        try library.keep(contentsOf: write(Data(timed.utf8)), for: song)
        let bad = [Data(), Data("[ti:Only a title]".utf8), Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 1]), Data(count: LyricsLibrary.maximumBytes + 1)]
        for data in bad {
            #expect(throws: LyricsLibrary.Problem.notLyrics) { try library.keep(contentsOf: write(data), for: song) }
        }
        #expect(throws: LyricsLibrary.Problem.notLyrics) { try library.keep(contentsOf: URL(fileURLWithPath: "/nowhere.lrc"), for: song) }
        #expect(throws: LyricsLibrary.Problem.notLyrics) { try library.keep(contentsOf: folder, for: song) }
        #expect(throws: LyricsLibrary.Problem.notLyrics) {
            try library.keep(contentsOf: write(Data(timed.utf8)), for: NowPlayingTrack(identity: "2"))
        }
        #expect(library.words(for: song) == timed)
    }

    @Test("old encodings are read")
    func encodings() throws {
        #expect(LyricsLibrary.text(in: Data([0xEF, 0xBB, 0xBF]) + Data("Déjà".utf8)) == "Déjà")
        #expect(LyricsLibrary.text(in: try #require("Déjà vu, toujours là".data(using: .utf16))) == "Déjà vu, toujours là")
        let latin = try #require("L'été s'en va, déjà la forêt était dorée".data(using: .isoLatin1))
        #expect(LyricsLibrary.text(in: latin) == "L'été s'en va, déjà la forêt était dorée")
    }

    @Test("a file that times each word shows its words, not its times")
    func enhanced() throws {
        let document = try #require(LyricsDocument("[00:12.00]<00:12.04> When <00:12.42> the  <00:12.90>night\n[00:14.00] I <3 you"))
        #expect(document.lines.map(\.text) == ["When the night", "I <3 you"])
    }
}

@MainActor
private final class Source: NowPlayingSource {
    var state = NowPlayingState.nothing
    var words: String?
    private(set) var sent: [MediaCommand] = []
    private(set) var questions = 0
    private var onChange: (@MainActor (NowPlayingState, NowPlayingChange) -> Void)?
    func start(onChange: @escaping @MainActor (NowPlayingState, NowPlayingChange) -> Void) { self.onChange = onChange }
    func stop() { onChange = nil }
    func setVisible(_ visible: Bool) {}
    func send(_ command: MediaCommand) { sent.append(command) }
    func requestControlAccess() {}
    func lyrics() async -> String? { questions += 1; return state.canControl ? words : nil }
    func play(_ title: String?, access: MediaControlAccess = .granted) {
        state = NowPlayingState(
            player: .music, status: .playing, track: NowPlayingTrack(identity: title ?? "?", title: title, artist: "A", duration: 200),
            position: PlaybackPosition(seconds: 0, measuredAt: .now), controlAccess: access
        )
        onChange?(state, .trackStarted)
    }
    func quit() {
        state = .nothing
        onChange?(state, .updated)
    }
}

@MainActor
@Suite("Lyrics · the user's file")
struct LyricsImportTests {
    private func isReady(_ widget: NowPlayingWidget) -> Bool { if case .ready = widget.shownLyrics.state { true } else { false } }

    @Test("a file takes the place of what the player says, for its song alone, and leaves on request")
    func importing() async throws {
        let folder = folder(), given = try write(Data(timed.utf8)), source = Source()
        defer { try? FileManager.default.removeItem(at: folder) }
        let widget = NowPlayingWidget(source: source, files: LyricsImport(library: LyricsLibrary(folder: folder), choose: { given }))
        widget.start()
        source.play("a")
        widget.toggleLyrics()
        #expect(await eventually { widget.lyrics == .none })
        widget.importLyrics()
        #expect(await eventually { isReady(widget) })
        #expect(widget.shownLyrics.origin == .file)

        source.words = "Words of the player"
        source.play("b")
        #expect(await eventually { isReady(widget) })
        #expect(widget.shownLyrics.origin == .player)
        let asked = source.questions
        source.play("a")
        #expect(isReady(widget) && widget.shownLyrics.origin == .file && source.questions == asked)
        widget.removeImportedLyrics()
        #expect(await eventually { isReady(widget) && widget.shownLyrics.origin == .player })
        widget.stop()
    }

    @Test("the player's words are not kept once the song is gone, nor once the widget stops")
    func dropped() async {
        let source = Source()
        source.words = "Words of the player"
        for stops in [false, true] {
            let widget = NowPlayingWidget(source: source)
            widget.start()
            source.play("a")
            if !widget.showsLyrics { widget.toggleLyrics() }
            #expect(await eventually { isReady(widget) })
            if stops { widget.stop() } else { source.quit() }
            #expect(widget.lyrics == .none)
            widget.stop()
        }
    }

    @Test("a file chosen while the song changes goes to the song that was on screen")
    func songChanges() async throws {
        let folder = folder(), given = try write(Data(timed.utf8)), source = Source(), library = LyricsLibrary(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let gate = AsyncStream<Void>.makeStream()
        let widget = NowPlayingWidget(source: source, files: LyricsImport(library: library, choose: {
            for await _ in gate.stream { break }
            return given
        }))
        widget.start()
        source.play("a")
        widget.toggleLyrics()
        widget.importLyrics()
        await settle()
        source.play("b")
        gate.continuation.yield()
        #expect(await eventually { library.words(for: NowPlayingTrack(identity: "a", title: "a", artist: "A")) == timed })
        await settle()
        #expect(!isReady(widget) && library.words(for: NowPlayingTrack(identity: "b", title: "b", artist: "A")) == nil)
        widget.stop()
    }

    @Test("a bad file is said, and forgotten with the next song; a panel closed says nothing")
    func badFile() async throws {
        let folder = folder(), source = Source()
        defer { try? FileManager.default.removeItem(at: folder) }
        var answer: URL? = try write(Data("[ti:x]".utf8))
        let widget = NowPlayingWidget(source: source, files: LyricsImport(library: LyricsLibrary(folder: folder), choose: { answer }))
        widget.start()
        source.play("a")
        widget.toggleLyrics()
        widget.importLyrics()
        #expect(await eventually { widget.importProblem == .notLyrics })
        source.play("b")
        #expect(widget.importProblem == nil)
        answer = nil
        widget.importLyrics()
        await settle()
        #expect(widget.importProblem == nil && widget.lyrics == .none)
        widget.stop()
    }

    @Test("without the right to ask the player, the lyrics open for a file; the player is asked when it may be")
    func consentLater() async {
        let source = Source()
        source.words = "Words"
        let widget = NowPlayingWidget(source: source, files: LyricsImport(library: LyricsLibrary(folder: folder()), choose: { nil }))
        widget.start()
        source.play("a", access: .notDetermined)
        widget.toggleLyrics()
        #expect(widget.isShowingLyrics)
        #expect(await eventually { widget.shownLyrics.state == .none })
        source.play("a")
        #expect(await eventually { isReady(widget) })
        // Withdrawn: the player's words leave.
        source.play("a", access: .denied)
        #expect(!isReady(widget))
        widget.stop()
    }

    @Test("the shift belongs to the song: kept with it, back at the next listening, gone with the file or with another file")
    func shift() async throws {
        let folder = folder(), given = try write(Data(timed.utf8)), source = Source(), library = LyricsLibrary(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        func make() -> NowPlayingWidget {
            NowPlayingWidget(source: source, files: LyricsImport(library: library, choose: { given }))
        }
        let widget = make()
        widget.start()
        source.play("a")
        widget.shiftLyrics(by: 1)
        #expect(widget.lyricsShift == 0, "nothing to shift")
        widget.toggleLyrics()
        widget.importLyrics()
        #expect(await eventually { isReady(widget) })
        for _ in 0..<3 { widget.shiftLyrics(by: NowPlayingWidget.lyricsShiftStep) }
        #expect(widget.lyricsShift == 0.75)
        widget.shiftLyrics(by: 1_000)
        #expect(widget.lyricsShift == LyricsLibrary.largestShift)
        widget.shiftLyrics(by: -LyricsLibrary.largestShift - 1.5)
        #expect(widget.lyricsShift == -1.5)

        source.play("b")
        #expect(widget.lyricsShift == 0)
        source.play("a")
        #expect(widget.lyricsShift == -1.5)
        widget.stop()
        // The next launch.
        let again = make()
        again.start()
        source.play("a")
        again.toggleLyrics()
        #expect(again.lyricsShift == -1.5)
        #expect(library.words(for: NowPlayingTrack(identity: "a", title: "a", artist: "A")) == timed, "the file is as it was given")
        again.resetLyricsShift()
        #expect(again.lyricsShift == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
        again.shiftLyrics(by: 1)
        again.importLyrics()
        #expect(await eventually { again.lyricsShift == 0 })
        again.shiftLyrics(by: 1)
        again.removeImportedLyrics()
        #expect(await eventually { again.lyricsShift == 0 })
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        again.stop()
    }

    @Test("a shift file that is not one is ignored; the figure is written the user's way")
    func shiftText() throws {
        let folder = folder(), library = LyricsLibrary(folder: folder), song = NowPlayingTrack(identity: "a", title: "a")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(try #require(LyricsLibrary.key(for: song))).appendingPathExtension("shift")
        for text in ["", "abc", "99999999", "-31000", "1.5"] {
            try Data(text.utf8).write(to: file)
            #expect(library.shift(for: song) == 0, "\(text)")
        }
        try Data("-250".utf8).write(to: file)
        #expect(library.shift(for: song) == -0.25)
        #expect(LyricsShiftText.string(-0.25, locale: Locale(identifier: "fr_FR")) == "-0,25\u{00A0}s")
        #expect(LyricsShiftText.string(1.5, locale: Locale(identifier: "en_GB")) == "+1.5\u{00A0}s")
        #expect(LyricsShiftText.string(0, locale: Locale(identifier: "en_GB")) == "0\u{00A0}s")
    }

    @Test("the button opens the player that plays")
    func opening() {
        var opened: [String] = []
        let source = Source(), widget = NowPlayingWidget(source: source, openApplication: { opened.append($0) })
        widget.start()
        source.play("a")
        widget.openPlayer()
        #expect(opened == ["com.apple.Music"])
        widget.stop()
    }
}

@MainActor
@Suite("Lyrics · following the song")
struct LyricsStageTests {
    /// A song whose position the test moves.
    @MainActor
    private final class Rig {
        var time = Date(timeIntervalSince1970: 1_000)
        let view = LyricsStageView()
        let window: NSWindow
        let document: LyricsDocument

        init(isSeen: Bool = true) throws {
            document = try #require(LyricsDocument(timed))
            window = NSWindow(contentRect: CGRect(x: -3000, y: -3000, width: 360, height: 148), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            view.seesWindow = { _ in isSeen }
            view.now = { [weak self] in self?.time ?? .distantPast }
            window.contentView = view
            view.layoutSubtreeIfNeeded()
        }

        func state(at seconds: TimeInterval, isPlaying: Bool = true, duration: TimeInterval = 200) -> NowPlayingState {
            NowPlayingState(
                player: .music, status: isPlaying ? .playing : .paused, track: NowPlayingTrack(identity: "a", title: "a", duration: duration),
                position: PlaybackPosition(seconds: seconds, measuredAt: time), controlAccess: .granted
            )
        }

        func play(at seconds: TimeInterval, isPlaying: Bool = true) {
            view.show(document, state: state(at: seconds, isPlaying: isPlaying))
        }
    }

    @Test("the line is that of the position, before, during and after a move in the song")
    func position() throws {
        let rig = try Rig()
        defer { rig.window.close() }
        rig.play(at: 0)
        #expect(rig.view.current == -1)
        rig.play(at: 3.2)
        #expect(rig.view.current == 1)
        rig.play(at: 120)
        #expect(rig.view.current == 4)
        rig.play(at: 1.5)
        #expect(rig.view.current == 0)
    }

    @Test("a line begins by itself when its time comes")
    func alarm() async throws {
        let rig = try Rig()
        defer { rig.window.close() }
        rig.play(at: 2.7)
        #expect(rig.view.current == 0 && rig.view.alarms == 1)
        // The alarm rings after 0.15 s; the song is then past the line.
        rig.time += 0.4
        #expect(await eventually { rig.view.current == 1 })
        #expect(rig.view.alarms == 2)
    }

    @Test("paused, off the page on screen or out of sight, no alarm is set; back in sight, the line is right at once")
    func rest() throws {
        let rig = try Rig()
        defer { rig.window.close() }
        rig.play(at: 3.2, isPlaying: false)
        #expect(rig.view.current == 1 && rig.view.alarms == 0)
        rig.view.isLive = false
        rig.play(at: 3.2)
        #expect(rig.view.alarms == 0)
        rig.time += 2.5
        rig.view.isLive = true
        #expect(rig.view.current == 2 && rig.view.alarms == 1)

        let hidden = try Rig(isSeen: false)
        defer { hidden.window.close() }
        hidden.play(at: 3.2)
        #expect(hidden.view.current == 1 && hidden.view.alarms == 0)
    }

    @Test("a small correction does not send the words back; a real move does; a song whose place is not known waits")
    func corrections() throws {
        let rig = try Rig()
        defer { rig.window.close() }
        rig.play(at: 3.1)
        #expect(rig.view.current == 1)
        rig.play(at: 2.6)
        #expect(rig.view.current == 1)
        rig.play(at: 1.2)
        #expect(rig.view.current == 0)
        // Paused by the hand on the bar: exactly where it is put.
        rig.play(at: 3.1, isPlaying: false)
        rig.play(at: 2.6, isPlaying: false)
        #expect(rig.view.current == 0)
        rig.view.show(rig.document, state: NowPlayingState(
            player: .music, status: .playing, track: NowPlayingTrack(identity: "b", duration: 200), position: nil, controlAccess: .granted
        ))
        #expect(rig.view.current == -1)
    }

    @Test("a click goes to the line; lines cannot be clicked when the player cannot be moved")
    func clicking() throws {
        let rig = try Rig()
        defer { rig.window.close() }
        rig.play(at: 3.2)
        var sought: [TimeInterval] = []
        let point = CGPoint(x: 20, y: LyricsStageLayout.focus + 45)
        #expect(rig.view.line(at: point) == 2)
        #expect(rig.view.hitTest(CGPoint(x: 20, y: 80)) == nil)
        rig.view.onSeek = { sought.append($0) }
        #expect(rig.view.hitTest(CGPoint(x: 20, y: 80)) === rig.view)
        let event = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp, location: rig.view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: rig.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0
        ))
        rig.view.mouseUp(with: event)
        #expect(sought == [5])
    }

    @Test("a shift moves the words, the click with them, and the hand is obeyed at once")
    func shifted() throws {
        let rig = try Rig()
        defer { rig.window.close() }
        func play(at seconds: TimeInterval, shift: TimeInterval) {
            rig.view.show(rig.document, state: NowPlayingState(
                player: .music, status: .playing, track: NowPlayingTrack(identity: "a", title: "a", duration: 200),
                position: PlaybackPosition(seconds: seconds, measuredAt: rig.time), controlAccess: .granted
            ), shift: shift)
        }
        play(at: 3.1, shift: 0)
        #expect(rig.view.current == 1)
        // Sung a quarter of a second later than written: not yet.
        play(at: 3.1, shift: 0.5)
        #expect(rig.view.current == 0)
        play(at: 3.1, shift: -2)
        #expect(rig.view.current == 2)
        play(at: 3.1, shift: 1)
        var sought: [TimeInterval] = []
        rig.view.onSeek = { sought.append($0) }
        let point = CGPoint(x: 20, y: LyricsStageLayout.focus + 5)
        rig.view.mouseUp(with: try #require(NSEvent.mouseEvent(
            with: .leftMouseUp, location: rig.view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: rig.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0
        )))
        #expect(sought == [2], "the first line, written at 1, is sung at 2")
    }

    @Test("shorter words take the place of longer ones already far along, playing or paused", arguments: [true, false])
    func shorterWords(isPlaying: Bool) throws {
        let rig = try Rig()
        defer { rig.window.close() }
        // The last of five lines, then a file of two: the next song, or the
        // same one with the user's file, at the same place.
        rig.play(at: 120, isPlaying: isPlaying)
        #expect(rig.view.current == 4)
        let short = try #require(LyricsDocument("[00:01.00]One\n[00:03.00]Two"))
        for (seconds, line) in [(120.0, 1), (0, -1)] {
            rig.view.show(rig.document, state: rig.state(at: 120, isPlaying: isPlaying))
            rig.view.show(short, state: rig.state(at: seconds, isPlaying: isPlaying))
            #expect(rig.view.current == line)
        }
        // One line less: the line before the old one is now the last.
        let four = try #require(LyricsDocument("[00:01.00]One\n[00:03.00]Two\n[00:05.00]Three\n[00:07.00]Four"))
        rig.view.show(rig.document, state: rig.state(at: 120, isPlaying: isPlaying))
        rig.view.show(four, state: rig.state(at: 120, isPlaying: isPlaying))
        #expect(rig.view.current == 3)
    }

    @Test("a shift no song has is not obeyed", arguments: ["-inf", "inf", "nan", "-1e300", "1e300"])
    func impossibleOffset(offset: String) throws {
        let document = try #require(LyricsDocument("[offset:\(offset)]\n[00:01.00]One\n[00:03.00]Two"))
        #expect(document.lines.map(\.time) == [1, 3])
        let rig = try Rig()
        defer { rig.window.close() }
        rig.view.show(document, state: rig.state(at: 1.5))
        #expect(rig.view.current == 0 && rig.view.alarms == 1)
    }

    @Test("a song at its end rings no more: a line written after it never comes")
    func pastTheEnd() async throws {
        let rig = try Rig()
        defer { rig.window.close() }
        let document = try #require(LyricsDocument("[00:01.00]One\n[03:20.16]Never"))
        rig.view.show(document, state: rig.state(at: 200))
        try await Task.sleep(for: .milliseconds(300))
        #expect(rig.view.current == 0 && rig.view.alarms == 0)
    }

    @Test("a move far in the song does not lay out the lines in between")
    func farMove() throws {
        let rig = try Rig()
        defer { rig.window.close() }
        let long = try #require(LyricsDocument((0..<1_000).map { "[\($0 / 60):\($0 % 60)]Line \($0)" }.joined(separator: "\n")))
        rig.view.show(long, state: rig.state(at: 1, duration: 2_000))
        rig.view.show(long, state: rig.state(at: 900, duration: 2_000))
        #expect(rig.view.current == 900)
        #expect(rig.view.measuredLines < 40)
    }

    @Test("VoiceOver reads the line being sung")
    func voiceOver() throws {
        let rig = try Rig()
        defer { rig.window.close() }
        rig.play(at: 5.1)
        #expect(rig.view.accessibilityValue() as? String == "Three")
    }

    @Test("few layers whatever the length of the song")
    func layers() throws {
        let rig = try Rig()
        defer { rig.window.close() }
        let long = try #require(LyricsDocument((0..<300).map { "[\($0 / 60):\($0 % 60)]Line \($0)" }.joined(separator: "\n")))
        for second in stride(from: 0, to: 300, by: 7) {
            rig.view.show(long, state: NowPlayingState(
                player: .music, status: .paused, track: NowPlayingTrack(identity: "a", duration: 300),
                position: PlaybackPosition(seconds: Double(second) + 0.1, measuredAt: rig.time), controlAccess: .granted
            ))
            #expect(rig.view.current == second)
            #expect((rig.view.layer?.sublayers?.count ?? 0) <= 16)
        }
    }
}

/// Spotify as it announces itself: the notification's own payload, no consent,
/// no Apple event. Simulated: Spotify is not on the build Mac.
@MainActor
@Suite("Lyrics · Spotify (simulated)")
struct SpotifyLyricsTests {
    private func payload(_ state: String, _ title: String, id: String, at position: Double) throws -> PlayerUpdate {
        try #require(PlayerNotificationParser.parse(player: .spotify, userInfo: [
            "Player State": state, "Track ID": id, "Name": title, "Artist": "A", "Album": "B",
            "Duration": NSNumber(value: 200_000), "Playback Position": NSNumber(value: position),
        ]))
    }

    @Test("a file follows a song of Spotify without any permission: play, pause, move, next song, quit")
    func file() async throws {
        let folder = folder(), harness = SourceHarness(access: .notDetermined, running: [.spotify: 502])
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = LyricsLibrary(folder: folder)
        // Given while Music played it: the song is the same.
        try library.keep(contentsOf: write(Data(timed.utf8)), for: NowPlayingTrack(identity: "77", title: "Song", artist: "a"))
        let widget = NowPlayingWidget(source: harness.source, files: LyricsImport(library: library, choose: { nil }))
        widget.start()
        func post(_ state: String, _ title: String = "Song", at position: Double) async throws {
            await harness.post(try payload(state, title, id: "spotify:track:\(title)", at: position))
        }
        func line() throws -> Int? {
            guard case .ready(let document) = widget.shownLyrics.state else { return nil }
            return document.index(at: try #require(widget.state.elapsed(at: harness.scheduler.now)))
        }
        try await post("Playing", at: 3.2)
        widget.toggleLyrics()
        widget.setVisible(true)
        await harness.source.waitUntilIdle()
        #expect(widget.shownLyrics.origin == .file)
        #expect(try line() == 1)
        harness.scheduler.now += 2
        #expect(try line() == 2)
        try await post("Paused", at: 5.3)
        harness.scheduler.now += 30
        #expect(try line() == 2, "paused, the words wait")
        // Moved in Spotify, then played.
        try await post("Playing", at: 1.2)
        #expect(try line() == 0)
        #expect(!widget.state.canSeek, "no click on a line without the right to move the song")

        try await post("Playing", "Other", at: 0)
        #expect(await eventually { widget.shownLyrics.state == .none })
        try await post("Playing", at: 7.1)
        #expect(try line() == 3)
        #expect(harness.automation.appleEvents.isEmpty && harness.automation.prompts.isEmpty)

        harness.events.quit(.spotify)
        await harness.source.waitUntilIdle()
        #expect(!widget.isShowingLyrics && widget.shownLyrics.state == .none)
        widget.stop()
    }

    @Test("Spotify is never asked for lyrics: its dictionary has none")
    func neverAsked() async {
        let words = await AppleEventPlayerAutomation().lyrics(of: PlayerTarget(player: .spotify, processIdentifier: 1))
        #expect(words == nil)
    }

    @Test("the button opens Spotify when Spotify plays")
    func opening() async throws {
        var opened: [String] = []
        let harness = SourceHarness(access: .notDetermined, running: [.spotify: 502])
        let widget = NowPlayingWidget(source: harness.source, openApplication: { opened.append($0) })
        widget.start()
        await harness.post(try payload("Playing", "Song", id: "spotify:track:1", at: 0))
        widget.openPlayer()
        #expect(opened == ["com.spotify.client"])
        widget.stop()
    }
}
