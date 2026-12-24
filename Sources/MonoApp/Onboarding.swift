// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import AppKit
import MonoClipboard
import MonoCommand
import MonoCore
import MonoCreative
import MonoDesignSystem
import MonoShelf
import MonoMonitor
import MonoIsland
import MonoPermissions
import MonoShortcuts
import MonoWindows
import SwiftUI

/// What MONO remembers about the welcome tour, and the rules it follows.
///
/// - The tour is **completed** only by an explicit action: the button on the
///   last step. Nothing else sets the flag: not closing the window, not
///   quitting MONO, not a new version replacing a running copy.
/// - While it is unfinished, the step on screen is persisted, so the tour
///   comes back where it stopped. Nothing else is written: the steps edit
///   the same settings as MONO Control, live, and coming back to a step
///   shows them as they are now.
/// - At launch, an unfinished tour reopens by itself only if it was
///   **interrupted**: still on screen when MONO ended (quit, update, crash,
///   log-out). The user did not dismiss it, so it is owed to them. A tour
///   the user **closed** is deferred: it is not shown again unasked (a menu
///   bar app that starts at login must not put a window in front of the user
///   every morning), and "Show Welcome" resumes it at the step they left.
/// - Someone who completed the tour, in this version or an earlier one, is
///   never shown it unasked. Asked for, it starts from the beginning and
///   leaves the record alone.
@MainActor
struct OnboardingJournal {
    let settings: AppSettings

    /// The step to open at launch without being asked, or `nil` for none.
    var stepAtLaunch: OnboardingStep? {
        guard !settings.hasCompletedOnboarding, !settings.isOnboardingDeferred else { return nil }
        return storedStep ?? .welcome
    }

    /// The step to open when the user asks for the tour.
    var stepOnRequest: OnboardingStep {
        settings.hasCompletedOnboarding ? .welcome : (storedStep ?? .welcome)
    }

    /// A value written by a newer build with more steps reads as "the start".
    private var storedStep: OnboardingStep? {
        settings.onboardingStep.flatMap(OnboardingStep.init(rawValue:))
    }

    /// `step` is on screen: opened there, or reached with Continue, Back or Skip.
    func noteShown(_ step: OnboardingStep) {
        guard !settings.hasCompletedOnboarding else { return }
        if settings.onboardingStep != step.rawValue { settings.onboardingStep = step.rawValue }
        if settings.isOnboardingDeferred { settings.isOnboardingDeferred = false }
    }

    /// The user closed the window before the end.
    func noteClosedByUser() {
        guard !settings.hasCompletedOnboarding else { return }
        settings.isOnboardingDeferred = true
    }

    /// The user pressed "Start Using MONO".
    func noteCompleted() {
        settings.hasCompletedOnboarding = true
        if settings.onboardingStep != nil { settings.onboardingStep = nil }
        if settings.isOnboardingDeferred { settings.isOnboardingDeferred = false }
    }
}

/// One showing of the tour: what each thing that can happen to the window
/// means for the journal. No window here, so every path is unit-tested,
/// including the one iteration 02 got wrong (quitting with the tour open).
@MainActor
final class OnboardingSession {
    private let journal: OnboardingJournal
    /// False while the tour is shown for documentation (debug renders of a
    /// given step): nothing is remembered about such a visit.
    let recordsProgress: Bool
    /// MONO is quitting: the window going away is not the user closing it.
    private(set) var isAppTerminating = false

    init(settings: AppSettings, recordsProgress: Bool) {
        journal = OnboardingJournal(settings: settings)
        self.recordsProgress = recordsProgress
    }

    /// The window shows `step`.
    func didShow(_ step: OnboardingStep) {
        if recordsProgress { journal.noteShown(step) }
    }

    /// "Start Using MONO": the one explicit way to complete the tour.
    func userFinished() {
        if recordsProgress { journal.noteCompleted() }
    }

    /// MONO is about to quit. Whatever AppKit does to the window from here
    /// on, the tour stays "interrupted": it reopens at the same step.
    func appWillTerminate() {
        isAppTerminating = true
    }

    /// The window is closing. "Not now", never "done": and not even that
    /// when it is MONO that is going away. (After `userFinished()` the
    /// journal ignores this.)
    func windowWillClose() {
        if recordsProgress, !isAppTerminating { journal.noteClosedByUser() }
    }
}

/// The first-run window: what MONO is, where it lives, which modules, what may
/// use the Internet, a first success. Every step between the first and the
/// last can be skipped. It asks for no permission: the feature that needs one
/// asks for it, when it is used.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private let services: AppServices
    private let onClose: @MainActor () -> Void
    private(set) var window: NSWindow?
    private var session: OnboardingSession

    init(services: AppServices, onClose: @escaping @MainActor () -> Void) {
        self.services = services
        session = OnboardingSession(settings: services.settings, recordsProgress: true)
        self.onClose = onClose
    }

    /// Shows the tour at `step`.
    /// - Parameter recordsProgress: `false` to look at a step without
    ///   touching what MONO remembers about the user's own tour.
    func show(step: OnboardingStep, recordsProgress: Bool = true) {
        let session = OnboardingSession(settings: services.settings, recordsProgress: recordsProgress)
        self.session = session
        let window = self.window ?? makeWindow()
        self.window = window
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? CGRect(origin: .zero, size: OnboardingView.size)
        let frame = WindowFit.centred(OnboardingView.size, in: visible)
        let hosting = NSHostingController(rootView: OnboardingView(
            services: services,
            initialStep: step,
            height: frame.height,
            onStepChange: { session.didShow($0) },
            finish: { [weak self] in
                session.userFinished()
                self?.window?.close()
            }
        ))
        // This controller owns the frame: SwiftUI must not resize the window.
        hosting.sizingOptions = []
        window.contentViewController = hosting
        // Placed once it has its size, and not before.
        window.setFrame(frame, display: false)
        session.didShow(step)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        WindowFit.keepOnScreen(window)
    }

    /// The tour is already on screen: show it again as it is.
    func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func prepareForTermination() {
        session.appWillTerminate()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: OnboardingView.size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        // Hidden on screen; it is what Mission Control and VoiceOver name
        // the window, so it follows the interface language (QA-D12).
        window.title = String(localized: "Welcome to MONO")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.delegate = self
        NotificationCenter.default.addObserver(
            self, selector: #selector(displaysChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        return window
    }

    /// A display was unplugged, or its resolution changed. AppKit brings the
    /// title bar back, not the rest of a window larger than what is left.
    @objc private func displaysChanged() {
        if let window { WindowFit.keepOnScreen(window) }
    }

    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        session.windowWillClose()
        window?.contentViewController = nil
        window?.delegate = nil
        window = nil
        onClose()
    }
}

/// The raw values are stored (`app.onboarding.step`). In 0.4.0, 2 was
/// "Permissions" and 3 "the Island": a tour interrupted there resumes at the
/// modules and at the connections, which that user has not been shown whole.
enum OnboardingStep: Int, CaseIterable {
    case welcome, home, modules, connections, ready

    /// Steps the user may skip without reading. Welcome and Ready frame the tour.
    var isOptional: Bool { self != .welcome && self != .ready }

    /// English key of the step's title, as its heading shows it.
    var title: String {
        switch self {
        case .welcome: "Welcome to MONO"
        case .home: "Where MONO lives"
        case .modules: "Choose your tools"
        case .connections: "Offline, unless you say so"
        case .ready: "Try it now"
        }
    }

    /// What VoiceOver hears when the tour moves to this step: where it is
    /// in the tour, then its title. The keyboard focus stays on the button
    /// that was pressed, so nothing else would say that the page changed.
    func announcement(localize: (String) -> String) -> String {
        let position = String(format: localize("Step %lld of %lld"), rawValue + 1, Self.allCases.count)
        return "\(position). \(localize(title))"
    }
}

struct OnboardingView: View {
    let services: AppServices
    /// Told each step the user arrives at, so an interrupted tour can resume there.
    var onStepChange: (OnboardingStep) -> Void = { _ in }
    let finish: () -> Void
    /// That of the window: less than `size` on a small display.
    private let height: CGFloat
    @ViewState private var step: OnboardingStep
    @ViewState private var isMovingForward = true
    @Environment(\.monoReduceMotion) private var reduceMotion

    init(
        services: AppServices,
        initialStep: OnboardingStep = .welcome,
        height: CGFloat = OnboardingView.size.height,
        onStepChange: @escaping (OnboardingStep) -> Void = { _ in },
        finish: @escaping () -> Void
    ) {
        self.services = services
        self.height = height
        self.onStepChange = onStepChange
        self.finish = finish
        _step = ViewState(initialValue: initialStep)
    }

    /// One size for every step: the window never resizes under the hand.
    static let size = CGSize(width: 680, height: 590)

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                fitted
                    .id(step)
                    .transition(transition)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 40)
            .padding(.top, 40)
            .clipped()

            footer
        }
        .frame(width: Self.size.width, height: height)
        .background(MonoColor.windowBackground)
        // The window has no visible title bar: its strip belongs to the tour.
        .ignoresSafeArea()
        .monoEnvironment(motion: services.settings.motion, transparency: services.settings.transparency)
    }

    /// On a display too small for the window the step scrolls, at the size it
    /// was drawn for. The buttons below stay in place.
    @ViewBuilder
    private var fitted: some View {
        if height < Self.size.height {
            ScrollView { content.frame(height: Self.size.height - 110) }
        } else {
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome: WelcomeStep()
        case .home: HomeStep(settings: services.islandSettings)
        case .modules: ModulesStep(modules: services.modules)
        case .connections: ConnectionsStep(services: services)
        case .ready: ReadyStep(services: services)
        }
    }

    // The keyboard path: Return continues (and starts MONO on the last
    // step), ⌘[ goes back, as in a browser. Every control is also reached
    // with Tab when "Keyboard navigation" is on in macOS.

    /// Steps slide a few points in the direction of travel and fade; with
    /// reduced motion they only fade. Nothing scales.
    private var transition: MonoSlideTransition {
        .monoSlide(from: isMovingForward ? .trailing : .leading, distance: 24)
    }

    private var footer: some View {
        ZStack {
            // In the middle of the window, whatever the buttons beside it.
            HStack(spacing: MonoSpacing.tight) {
                ForEach(OnboardingStep.allCases, id: \.self) { item in
                    // The current step is a short bar, the others dots: a
                    // shape as well as a shade.
                    Capsule()
                        .fill(item == step ? MonoColor.textPrimary : MonoColor.textTertiary.opacity(0.6))
                        .frame(width: item == step ? 18 : 6, height: 6)
                }
            }
            .monoAnimation(.selection, value: step)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Step \(step.rawValue + 1) of \(OnboardingStep.allCases.count)"))

            HStack(spacing: MonoSpacing.md) {
                if step != .welcome {
                    Button("Back") { go(to: step.rawValue - 1) }
                        .buttonStyle(.mono(.quiet, large: true))
                        .keyboardShortcut("[", modifiers: .command)
                        .help("Back (⌘[)")
                }
                Spacer()
                if step.isOptional {
                    Button("Skip") { go(to: OnboardingStep.ready.rawValue) }
                        .buttonStyle(.mono(.quiet, large: true))
                        .help("Go to the last step")
                }
                if step == .ready {
                    Button("Start Using MONO", action: finish)
                        .buttonStyle(.mono(.primary, large: true))
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Continue") { go(to: step.rawValue + 1) }
                        .buttonStyle(.mono(.primary, large: true))
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(.horizontal, MonoSpacing.xl)
        .padding(.vertical, MonoSpacing.lg)
    }

    private func go(to index: Int) {
        guard let target = OnboardingStep(rawValue: index), target != step else { return }
        isMovingForward = target.rawValue > step.rawValue
        withMonoAnimation(.transition, reduceMotion: reduceMotion) {
            step = target
        }
        onStepChange(target)
        MonoAnnouncement.post(target.announcement { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) })
    }
}

/// What the tour says of each module. English keys.
enum OnboardingCopy {
    /// One benefit, in the words of somebody who has never seen MONO.
    static func benefit(of descriptor: ModuleDescriptor) -> String {
        switch descriptor.id {
        case .island: "Battery, music and your next event at the top of the screen."
        case .clipboard: "Find again what you copied, and copy it once more."
        case .command: "Open an app, find a file or do a sum from the keyboard."
        case .windows: "Put a window on half of the screen with two keys."
        case .monitor: "See what the processor, memory and network are doing."
        case .shelf: "Park files here while you go from one window to another."
        case .creative: "Pick a colour, capture the screen, copy text from an image."
        default: descriptor.summary
        }
    }

    /// What it needs or records, said before the switch is touched. `nil`:
    /// it needs no permission and keeps nothing personal.
    static func needs(of module: ModuleID) -> String? {
        switch module {
        case .island: "May ask for your calendar."
        case .clipboard: "Records what you copy, on this Mac."
        case .windows: "Will ask for Accessibility."
        case .creative: "Will ask for Screen Recording."
        default: nil
        }
    }

    /// What is on from the start comes first (decision D17).
    static var modules: [ModuleDescriptor] {
        let all = ModuleCatalog.all.filter { $0.availability == .available }
        return all.filter(\.enabledByDefault) + all.filter { !$0.enabledByDefault }
    }

    static func hue(of module: ModuleID) -> MonoHue {
        switch module {
        case .island: .media
        case .clipboard: .energy
        case .command: .network
        case .windows: .memory
        case .monitor: .cpu
        case .shelf: .shelf
        case .creative: .creative
        default: .neutral
        }
    }

    /// The Island's modes offered in the tour: the three that differ for
    /// somebody new, and the one in force if it was chosen in MONO Control.
    static func islandModes(current: IslandDisplayMode) -> [IslandDisplayMode] {
        let offered: [IslandDisplayMode] = [.auto, .onDemand, .menuBarOnly]
        return offered.contains(current) ? offered : offered + [current]
    }

    /// The shortcuts of the last step: the way into each module that is on,
    /// not the seventeen layouts of Windows. The Island and Command have
    /// their own tile above.
    static let mainShortcuts: [ShortcutID] = [
        .openControl, .showClipboardHistory, .showWindowsPicker, .toggleMonitor, .toggleShelf, .openCreative,
    ]
}

/// Title and lead paragraph shared by the steps.
private struct StepHeader: View {
    let title: String
    let message: LocalizedStringKey

    init(_ step: OnboardingStep, _ message: LocalizedStringKey) {
        title = step.title
        self.message = message
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.tight) {
            Text(LocalizedStringKey(title)).monoText(.display).accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.system(size: 14))
                .monoTextColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A module or a feature as the Island colours it.
private struct HueGlyph: View {
    let symbol: String
    let hue: MonoHue

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(hue.accent)
            .frame(width: 32, height: 32)
            .background(hue.canvas, in: MonoRadius.shape(MonoRadius.md))
            .accessibilityHidden(true)
    }
}

// MARK: - Steps

private struct WelcomeStep: View {
    @ViewState private var isOpen = false
    @ViewState private var hasNotch = false
    @Environment(\.monoReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: MonoSpacing.xl) {
            OnboardingStage(hasNotch: hasNotch, isOpen: isOpen || reduceMotion)
            Spacer(minLength: 0)
            VStack(spacing: MonoSpacing.sm) {
                HStack(spacing: MonoSpacing.md) {
                    MonoMarkGlyph(size: 30)
                    Text("Welcome to MONO").font(.system(size: 30, weight: .semibold)).accessibilityAddTraits(.isHeader)
                }
                Text(verbatim: "Less apps. More possibilities.")
                    .font(.system(size: 15))
                    .monoTextColor(.secondary)
            }
            Text("Seven small tools in one app: a live Island at the top of your screen, a keyboard launcher, clipboard history, window layouts and more. Use the ones you want, leave the others off.")
                .font(.system(size: 14))
                .monoTextColor(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 480)
            Spacer(minLength: 0)
        }
        .onAppear { hasNotch = ScreenDescriptor.current().contains(where: \.hasNotch) }
        .task {
            // Once, after the window has settled: the Island opens.
            try? await Task.sleep(for: .milliseconds(450))
            isOpen = true
        }
    }
}

private struct HomeStep: View {
    @Bindable var settings: IslandSettings
    @ViewState private var hasNotch = false
    @ViewState private var isOpen = false

    var body: some View {
        let showsIsland = settings.displayMode != .menuBarOnly
        VStack(alignment: .leading, spacing: MonoSpacing.lg) {
            StepHeader(.home, "MONO has no window to keep open and no icon in the Dock. It waits in two places.")
            // The drawing answers like the real Island.
            OnboardingStage(hasNotch: hasNotch, showsIsland: showsIsland, isOpen: isOpen, pointsAtMenuBar: true)
                .contentShape(Rectangle())
                .onHover { isOpen = $0 }
            HStack(alignment: .top, spacing: MonoSpacing.xl) {
                place("The Island", symbol: "capsule.portrait.tophalf.filled", hue: .media, message: islandMessage)
                place(
                    "The menu bar", symbol: "circle.lefthalf.filled", hue: .energy,
                    message: "Click the half-filled circle for the quick panel, and from there for every setting."
                )
            }
            VStack(alignment: .leading, spacing: MonoSpacing.tight) {
                // The choice under its label: in French the two do not fit
                // on one line.
                Text("Show the Island").monoText(.bodyEmphasised).accessibilityHidden(true)
                MonoSegmentedControl(
                    "Show the Island", selection: $settings.displayMode,
                    options: OnboardingCopy.islandModes(current: settings.displayMode).map { (value: $0, title: Self.title(of: $0)) }
                )
                Text(settings.displayMode.explanation).monoText(.caption, .secondary)
            }
            Spacer(minLength: 0)
        }
        .onAppear { hasNotch = ScreenDescriptor.current().contains(where: \.hasNotch) }
    }

    private static func title(of mode: IslandDisplayMode) -> LocalizedStringKey {
        switch mode {
        case .auto: "Always"
        case .onDemand: "When I call it"
        default: mode.title
        }
    }

    private var islandMessage: LocalizedStringKey {
        guard settings.displayMode != .menuBarOnly else {
            return "Not on screen, by your choice. Its widgets are in the quick panel."
        }
        return switch (hasNotch, settings.openTrigger) {
        case (true, .hover): "Around the notch of this Mac. Rest the pointer on it and it opens."
        case (true, .click): "Around the notch of this Mac. Click it and it opens."
        case (false, .hover): "A small tab at the top of the screen. Rest the pointer on it and it opens."
        case (false, .click): "A small tab at the top of the screen. Click it and it opens."
        }
    }

    private func place(_ title: LocalizedStringKey, symbol: String, hue: MonoHue, message: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: MonoSpacing.md) {
            HueGlyph(symbol: symbol, hue: hue)
            VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                Text(title).monoText(.headline)
                Text(message).monoText(.callout, .secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct ModulesStep: View {
    let modules: ModuleManager

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.lg) {
            StepHeader(.modules, "Two are on to begin with. Turn on what you would use: a tool that is off does nothing at all.")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: MonoSpacing.snug), count: 2), spacing: MonoSpacing.snug) {
                ForEach(OnboardingCopy.modules) { module in
                    ModuleCard(module: module, isOn: Binding(
                        get: { modules.isEnabled(module.id) },
                        set: { enabled in Task { await modules.setEnabled(module.id, enabled) } }
                    ))
                }
                note
            }
            Spacer(minLength: 0)
        }
    }

    private var note: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.xs) {
            HStack(spacing: MonoSpacing.sm) {
                MonoIcon("hand.raised", scale: .regular)
                Text("Permissions").monoText(.headline)
            }
            Text("None is asked now. macOS asks when you first use what needs one. You can refuse and keep the rest.")
                .monoText(.caption, .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(MonoSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(MonoRadius.shape(MonoRadius.lg).strokeBorder(MonoColor.separator, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        .accessibilityElement(children: .combine)
    }
}

private struct ModuleCard: View {
    let module: ModuleDescriptor
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .top, spacing: MonoSpacing.md) {
            HueGlyph(symbol: module.symbolName, hue: OnboardingCopy.hue(of: module.id))
            VStack(alignment: .leading, spacing: MonoSpacing.xxs) {
                Text(LocalizedStringKey(module.title)).monoText(.headline)
                    .frame(height: 20, alignment: .top)
                Text(LocalizedStringKey(OnboardingCopy.benefit(of: module)))
                    .monoText(.caption, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let needs = OnboardingCopy.needs(of: module.id) {
                    Text(LocalizedStringKey(needs))
                        .monoText(.captionEmphasised)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        // The words are one element, the switch another: a card merged into
        // one cannot be switched (QA-U5). The switch stands on the line of
        // the title, so the sentences have the width of the card.
        .accessibilityElement(children: .combine)
        .overlay(alignment: .topTrailing) { MonoToggle(LocalizedStringKey(module.title), isOn: $isOn) }
        .padding(MonoSpacing.md)
        .frame(maxWidth: .infinity, minHeight: 84, maxHeight: .infinity, alignment: .topLeading)
        .monoSurfaceLevel(.raised, radius: MonoRadius.lg)
    }
}

/// The connected features, all off. Each switch stands beside what it sends:
/// the words are the catalogue's, the same as in MONO Control ▸ Connections.
private struct ConnectionsStep: View {
    let services: AppServices

    var body: some View {
        VStack(alignment: .leading, spacing: MonoSpacing.lg) {
            StepHeader(.connections, "MONO works without the Internet. These can use it if you want them to, and send only what is written here.")
            ScrollView {
                VStack(spacing: MonoSpacing.md) {
                    ForEach(ConnectedCatalog.all.filter { !$0.isExperimental && services.canConnect($0) }) { feature in
                        ConnectionCard(feature: feature, services: services)
                    }
                    Text("You can change your mind at any time in MONO Control ▸ Connections. MONO has no account and no telemetry.")
                        .monoText(.caption, .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.bottom, MonoSpacing.sm)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

private struct ConnectionCard: View {
    let feature: ConnectedFeature
    let services: AppServices

    var body: some View {
        let isWeather = feature == ConnectedCatalog.weather
        let isOn = services.connectedConsent.isAllowed(feature)
        VStack(alignment: .leading, spacing: MonoSpacing.md) {
            HStack(alignment: .top, spacing: MonoSpacing.md) {
                HStack(alignment: .top, spacing: MonoSpacing.md) {
                    HueGlyph(symbol: isWeather ? "cloud.sun.fill" : "arrow.down.circle.fill", hue: isWeather ? .network : .shelf)
                    VStack(alignment: .leading, spacing: MonoSpacing.xs) {
                        Text(LocalizedStringKey(feature.title)).monoText(.headline)
                        Text(LocalizedStringKey(feature.purpose)).monoText(.callout, .secondary)
                        ConnectedDisclosure(feature: feature)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: MonoSpacing.sm)
                MonoToggle(LocalizedStringKey(feature.title), isOn: Binding(
                    get: { isOn }, set: { services.setConnected(feature, $0) }
                ))
            }
            if isWeather, isOn {
                MonoSeparator(hairline: true)
                WeatherTownRows(settings: services.weatherSettings, service: services.network, isBrief: true)
            }
        }
        .padding(MonoSpacing.md)
        .monoSurfaceLevel(.raised, radius: MonoRadius.lg)
    }
}

/// The first success: the user opens the Island and the palette, and the
/// tour sees it.
private struct ReadyStep: View {
    let services: AppServices
    @ViewState private var didOpenIsland = false
    @ViewState private var didOpenPalette = false
    @ViewState private var celebrations = 0

    private var canOpenIsland: Bool {
        services.island.isRunning && services.islandSettings.displayMode != .menuBarOnly
    }

    var body: some View {
        let loginItem = services.loginItem
        let isIslandOpen = services.island.state.isOpen
        VStack(alignment: .leading, spacing: MonoSpacing.lg) {
            StepHeader(.ready, "MONO is already running. This is all there is to learn.")
            HStack(spacing: MonoSpacing.md) {
                if canOpenIsland {
                    TryTile(
                        hue: .media, symbol: "capsule.portrait.tophalf.filled",
                        title: isIslandOpen ? "Close Island" : "Open Island",
                        message: isIslandOpen ? "There it is, at the top of the screen." : "Look at the top of the screen.",
                        keys: keys(.toggleIsland), isDone: didOpenIsland
                    ) { services.island.toggleExpanded() }
                }
                if services.command.isRunning {
                    TryTile(
                        hue: .network, symbol: "command", title: "Open Command",
                        message: didOpenPalette ? "It opens from any application." : "Then type the name of an app.",
                        keys: keys(.showCommandPalette), isDone: didOpenPalette
                    ) { services.command.show() }
                }
                if !canOpenIsland || !services.command.isRunning {
                    TryTile(
                        hue: .energy, symbol: "circle.lefthalf.filled", title: "Click MONO in the menu bar",
                        message: "The quick panel holds your tools and the settings.", keys: [], isDone: false, action: nil
                    )
                }
            }
            .frame(height: 150)
            .overlay { MonoBurst(trigger: celebrations, colors: [MonoHue.media, .energy, .creative, .network].map(\.accent)) }

            VStack(spacing: 0) {
                if !bindings.isEmpty {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: MonoSpacing.xl), count: 2), spacing: 0) {
                        ForEach(bindings) { binding in
                            HStack(spacing: MonoSpacing.sm) {
                                Text(LocalizedStringKey(binding.definition.title)).monoText(.callout).lineLimit(1).minimumScaleFactor(0.8)
                                Spacer(minLength: MonoSpacing.sm)
                                if let combo = binding.combo, binding.status == .active {
                                    ShortcutBadge(KeyComboFormatter.symbols(for: combo))
                                } else {
                                    // It informs: secondary, not tertiary (QA3-13).
                                    Text("Not set").monoText(.caption, .secondary)
                                }
                            }
                            .frame(height: 32)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .padding(.vertical, MonoSpacing.xs)
                    MonoSeparator(hairline: true)
                }
                SettingsRow("Launch at login", subtitle: "Optional. You can change it later in General.") {
                    MonoToggle("Launch at login", isOn: Binding(
                        get: { loginItem.isOn },
                        set: { loginItem.setEnabled($0) }
                    ))
                    .disabled(loginItem.status == .unavailable)
                }
                .padding(.vertical, MonoSpacing.sm)
                if let error = loginItem.lastError {
                    Text(verbatim: error).monoText(.caption, .secondary)
                }
            }
            .padding(.horizontal, MonoSpacing.md)
            .monoSurfaceLevel(.raised, radius: MonoRadius.lg)
            Spacer(minLength: 0)
        }
        .onAppear { loginItem.refresh() }
        .onChange(of: services.island.state.isOpen) { _, isOpen in
            guard isOpen, !didOpenIsland else { return }
            didOpenIsland = true
            celebrations += 1
        }
        .onChange(of: services.command.isPaletteVisible) { _, isVisible in
            guard isVisible, !didOpenPalette else { return }
            didOpenPalette = true
            celebrations += 1
        }
    }

    private func binding(_ id: ShortcutID) -> ShortcutBinding? { services.shortcuts.bindings.first { $0.id == id } }

    private func keys(_ id: ShortcutID) -> [String] {
        guard let binding = binding(id), binding.status == .active, let combo = binding.combo else { return [] }
        return KeyComboFormatter.symbols(for: combo)
    }

    /// The main shortcut of each other module that is on, in a fixed order.
    private var bindings: [ShortcutBinding] { OnboardingCopy.mainShortcuts.compactMap(binding) }
}

private struct TryTile: View {
    let hue: MonoHue
    let symbol: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let keys: [String]
    let isDone: Bool
    let action: (() -> Void)?

    var body: some View {
        MonoExpressiveTile(hue, radius: 20, padding: MonoSpacing.lg, action: action) {
            VStack(alignment: .leading, spacing: MonoSpacing.xs) {
                HStack(alignment: .top) {
                    Image(systemName: isDone ? "checkmark.circle.fill" : symbol)
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(hue.accent)
                        .accessibilityHidden(true)
                    Spacer()
                    if !keys.isEmpty { ShortcutBadge(keys, onDark: true) }
                }
                Spacer(minLength: 0)
                Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(MonoPalette.snow)
                Text(message).monoTextStyle(.callout).foregroundStyle(hue.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityValue(isDone ? Text("Done") : Text(verbatim: ""))
    }
}
