// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
@testable import MonoApp
import MonoCore
import MonoUpdates
import Testing

@Suite("Beta · updates, as the pane says them")
struct UpdateStatusTests {
    private static let offer = UpdateOffer(version: "0.6.0", build: "9")

    private static var phases: [UpdatePhase] {
        [
            .idle, .checking, .upToDate, .available(offer), .downloading(offer, progress: 0.5), .downloading(offer, progress: nil),
            .preparing(offer, progress: 0.5), .ready(offer), .installing(offer),
        ] + UpdateProblem.allCases.flatMap { [.failed($0, nil), .failed($0, offer)] }
    }

    private static let french: [String: String] = {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/fr.lproj")
        var all: [String: String] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix("Localizable") {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)),
                  let table = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String] else { continue }
            all.merge(table) { first, _ in first }
        }
        return all
    }()

    @Test("every phase and every problem has French words, and a problem has its own sentence")
    func words() {
        for phase in Self.phases {
            for isAllowed in [true, false] {
                let status = UpdateStatus(phase, isAllowed: isAllowed)
                let keys = [status.title, status.message] + [status.primary, status.secondary].compactMap { $0?.title }
                for key in keys { #expect(Self.french[key] != nil, "no French for “\(key)”") }
                #expect(status.title.contains("%@") == (status.version != nil))
            }
        }
        let problems = UpdateProblem.allCases.map { UpdateStatus(.failed($0, nil), isAllowed: true) }
        #expect(Set(problems.map(\.title)).count == problems.count && Set(problems.map(\.message)).count == problems.count)
        for item in ReleaseHighlights.items { #expect(Self.french[item.title] != nil && Self.french[item.detail] != nil, "\(item.title)") }
    }

    @Test("MONO installs only from the button that says so, and only when ready")
    func explicitInstall() {
        for phase in Self.phases {
            let status = UpdateStatus(phase, isAllowed: true)
            let installs = [status.primary, status.secondary].contains { $0?.action == .install }
            #expect(installs == (phase == .ready(Self.offer)), "\(phase)")
        }
        #expect(UpdateStatus(.ready(Self.offer), isAllowed: true).primary?.title == "Install and Relaunch")
    }

    @Test("every problem has a way out: back to the offer when there is one, or to the check")
    func waysOut() {
        for problem in UpdateProblem.allCases {
            let known = UpdateStatus(.failed(problem, Self.offer), isAllowed: true)
            let unknown = UpdateStatus(.failed(problem, nil), isAllowed: true)
            #expect([known.primary?.action, known.secondary?.action].contains(.download), "\(problem)")
            #expect([unknown.primary?.action, unknown.secondary?.action].contains(.check), "\(problem)")
        }
        #expect(UpdateStatus(.failed(.notInstallable, nil), isAllowed: true).primary?.action == .revealApplication)
    }

    @Test("what an update without a certificate costs is said before, and the official page is never far")
    func communityEdition() throws {
        let ready = UpdateStatus(.ready(Self.offer), isAllowed: true, keepsPermissions: false)
        let note = try #require(ready.note)
        #expect(Self.french[note] != nil && Self.french["Download by Hand"] != nil)
        #expect(UpdateStatus(.ready(Self.offer), isAllowed: true).note == nil)
        for problem in [UpdateProblem.installationFailed, .downloadFailed, .feedUnreadable] {
            #expect(UpdateStatus(.failed(problem, Self.offer), isAllowed: true).secondary?.action == .openReleases)
        }
        // A file that is not ours: the way out is to report it, not to fetch it again elsewhere.
        #expect(UpdateStatus(.failed(.badSignature, Self.offer), isAllowed: true).secondary == nil)
        #expect(MonoProject.releases == "https://github.com/Sesedra/MONO/releases")
    }

    @Test("without the user's agreement the pane offers no check")
    func notAllowed() {
        for phase in [UpdatePhase.idle, .upToDate, .checking] {
            let status = UpdateStatus(phase, isAllowed: false)
            #expect(status.primary == nil && status.secondary == nil && status.progress == .none)
        }
    }

    @Test("what can be stopped has Cancel, and progress stays between 0 and 1")
    func progress() {
        #expect(UpdateStatus(.checking, isAllowed: true).secondary?.action == .cancel)
        #expect(UpdateStatus(.downloading(Self.offer, progress: 0.2), isAllowed: true).secondary?.action == .cancel)
        #expect(UpdateStatus(.downloading(Self.offer, progress: 1.7), isAllowed: true).progress == .fraction(1))
        #expect(UpdateStatus(.downloading(Self.offer, progress: .nan), isAllowed: true).progress == .fraction(0))
        #expect(UpdateStatus(.preparing(Self.offer, progress: nil), isAllowed: true).progress == .working)
    }

    @Test("the version is said in the title")
    func spoken() {
        #expect(UpdateStatus(.ready(Self.offer), isAllowed: true).headline { $0 } == "MONO 0.6.0 is ready")
    }
}

@Suite("Beta · release notes")
struct ReleaseNotesTests {
    @Test("headings, bullets and paragraphs")
    func blocks() {
        let notes = ReleaseNotes("# Title\nOne line\nand its end.\n\n- first\n  goes on\n* second\n---\n#hashtag")
        #expect(notes.blocks == [
            .heading("Title"), .paragraph("One line and its end."), .bullet("first goes on"), .bullet("second"), .paragraph("#hashtag"),
        ])
        #expect(ReleaseNotes(" \n\n").blocks.isEmpty)
    }

    @Test("a tag is dropped, a picture is not fetched, only https links open")
    func hostile() {
        let html = ReleaseNotes.inline("Hello <script src=x>there</script> <b>you</b>")
        #expect(!String(html.characters).contains("<"))
        #expect(ReleaseNotes.inline("![x](https://example.com/a.png)").runs.allSatisfy { $0.imageURL == nil })
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "http://example.com", "mono://action/x"] {
            #expect(ReleaseNotes.inline("[a](\(bad))").runs.allSatisfy { $0.link == nil }, "\(bad)")
        }
        #expect(ReleaseNotes.inline("[a](https://example.com)").runs.contains { $0.link != nil })
    }

    @Test("notes without end are cut")
    func bounded() {
        let notes = ReleaseNotes(String(repeating: "a", count: 200_000))
        guard case .paragraph(let text) = notes.blocks.first else { Issue.record("no paragraph"); return }
        #expect(text.count == ReleaseNotes.maximumLength)
    }
}

@Suite("Beta · the welcome tour")
@MainActor
struct BetaTourTests {
    @Test("the tour offers every module once, what is on first, and says what each records or asks for")
    func modules() {
        let modules = OnboardingCopy.modules
        let offered = Set(modules.map(\.id)), known = Set(ModuleCatalog.all.map(\.id))
        #expect(offered == known && modules.count == ModuleCatalog.all.count)
        #expect(modules.prefix(2).map(\.id) == [.island, .command], "“Two are on to begin with”")
        #expect(modules.dropFirst(2).allSatisfy { !$0.enabledByDefault })
        for module in modules where !(module.requiredPermissions + module.optionalPermissions).isEmpty {
            #expect(OnboardingCopy.needs(of: module.id) != nil && !module.enabledByDefault, "\(module.id.rawValue)")
        }
        for module in AppServices.modulesRecordingPersonalData {
            #expect(OnboardingCopy.needs(of: module)?.contains("Records") == true)
        }
    }

    @Test("a mode chosen in MONO Control stays among the choices of the tour")
    func islandModes() {
        #expect(OnboardingCopy.islandModes(current: .auto) == [.auto, .onDemand, .menuBarOnly])
        #expect(OnboardingCopy.islandModes(current: .floating).last == .floating)
    }

    @Test("a tour left in 0.4.0 resumes on a step that exists; a finished one stays finished")
    func from040() {
        for (stored, step) in [(1, OnboardingStep.home), (2, .modules), (3, .connections), (4, .ready)] {
            let store = InMemoryPreferences()
            store.set(stored, forKey: "app.onboarding.step")
            #expect(OnboardingJournal(settings: AppSettings(store: store)).stepAtLaunch == step)
        }
        let done = InMemoryPreferences()
        done.set(true, forKey: "app.hasCompletedOnboarding")
        #expect(OnboardingJournal(settings: AppSettings(store: done)).stepAtLaunch == nil)
    }
}
