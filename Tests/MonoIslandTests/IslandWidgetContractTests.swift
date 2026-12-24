// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import Testing
@testable import MonoIsland

@MainActor
final class StubWidget: IslandWidget {
    let id: IslandWidgetID
    let priority: Int
    var title: String { id.rawValue }
    var symbolName: String { "circle" }
    var availability: IslandWidgetAvailability = .available
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var isVisible = false

    init(_ id: String, priority: Int = 0) {
        self.id = IslandWidgetID(rawValue: id)
        self.priority = priority
    }

    func makeCompactView(context: IslandWidgetContext) -> AnyView { AnyView(EmptyView()) }
    func makeExpandedView(context: IslandWidgetContext) -> AnyView { AnyView(EmptyView()) }
    func start() { startCount += 1 }
    func stop() { stopCount += 1 }
    func setVisible(_ visible: Bool) { isVisible = visible }
}

@MainActor
@Suite("Widget registry")
struct IslandWidgetRegistryTests {
    @Test("the user's order wins; unknown widgets follow by priority; disabled ones are left out")
    func resolved() {
        let registry = IslandWidgetRegistry()
        registry.register(StubWidget("battery", priority: 50))
        registry.register(StubWidget("system", priority: 10))
        registry.register(StubWidget("calendar", priority: 30))
        registry.register(StubWidget("clipboard", priority: 20))

        let order = [IslandWidgetID(rawValue: "system"), IslandWidgetID(rawValue: "battery"), IslandWidgetID(rawValue: "gone")]
        let result = registry.resolved(order: order, disabled: [IslandWidgetID(rawValue: "clipboard")])
        #expect(result.map(\.id.rawValue) == ["system", "battery", "calendar"])
    }

    @Test("registering an identifier again replaces the widget")
    func replace() {
        let registry = IslandWidgetRegistry()
        let first = StubWidget("battery")
        let second = StubWidget("battery")
        registry.register(first)
        registry.register(second)
        #expect(registry.widgets.count == 1)
        #expect(registry.widget(.battery) === second)
        registry.unregister(.battery)
        #expect(registry.widgets.isEmpty)
    }

    @Test("defaults: half width, no compact presence, not expandable, density-based height")
    func defaults() {
        let widget = StubWidget("x")
        #expect(widget.span == .half)
        #expect(widget.compactPresence == .none)
        #expect(widget.actions.isEmpty)
        #expect(widget.unlockAction == nil)
        #expect(widget.makeDetailView(context: IslandWidgetContext(density: .regular, width: 200)) == nil)
        #expect(widget.expandedHeight(for: .compact) < widget.expandedHeight(for: .regular))
        #expect(widget.expandedHeight(for: .regular) < widget.expandedHeight(for: .comfortable))
    }
}

@Suite("Widget composition")
struct IslandComposerTests {
    func item(_ id: String, _ span: IslandWidgetSpan, _ height: CGFloat = 54) -> IslandComposer.Item {
        IslandComposer.Item(id: IslandWidgetID(rawValue: id), span: span, height: height)
    }

    func ids(_ rows: [[IslandComposer.Item]]) -> [[String]] { rows.map { $0.map(\.id.rawValue) } }

    @Test("halves pair up in order and a full item takes its own row")
    func packing() {
        let rows = IslandComposer.rows(for: [item("a", .half), item("b", .half), item("c", .full), item("d", .half), item("e", .half)])
        #expect(ids(rows) == [["a", "b"], ["c"], ["d", "e"]])
    }

    @Test("a half left alone takes the whole row, and order is never changed")
    func loneHalf() {
        #expect(ids(IslandComposer.rows(for: [item("a", .half), item("b", .full), item("c", .half)])) == [["a"], ["b"], ["c"]])
        #expect(ids(IslandComposer.rows(for: [item("a", .half)])) == [["a"]])
        #expect(IslandComposer.rows(for: []).isEmpty)
    }

    @Test("height is the tallest item of each row plus the spacing between rows")
    func height() {
        let rows = IslandComposer.rows(for: [item("a", .half, 44), item("b", .half, 60), item("c", .full, 80)])
        // Tallest of the first row (60), the spacing (8), the second row (80).
        #expect(IslandComposer.height(of: rows, spacing: 8) == CGFloat(148))
        #expect(IslandComposer.height(of: [], spacing: 8) == 0)
    }

    @Test("the most prominent widget takes the leading compact slot; ties keep the user's order")
    func compactSlots() {
        func candidate(_ id: String, _ presence: IslandCompactPresence) -> IslandComposer.CompactCandidate {
            .init(id: IslandWidgetID(rawValue: id), presence: presence)
        }
        let resting = IslandComposer.compactSlots([candidate("battery", .standard), candidate("music", .none), candidate("calendar", .standard)])
        #expect(resting.leading?.rawValue == "battery")
        #expect(resting.trailing?.rawValue == "calendar")

        let playing = IslandComposer.compactSlots([candidate("battery", .standard), candidate("music", .prominent), candidate("calendar", .standard)])
        #expect(playing.leading?.rawValue == "music")
        #expect(playing.trailing?.rawValue == "battery")

        let nothing = IslandComposer.compactSlots([candidate("music", .none)])
        #expect(nothing.leading == nil && nothing.trailing == nil)
    }
}
