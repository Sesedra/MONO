// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import MonoCore
import MonoDesignSystem
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Preview

struct CreativePreviewView: View {
    @Bindable var model: CreativePreviewModel

    var body: some View {
        VStack(spacing: CreativeMetrics.gap) {
            CreativeHeader(title: "Capture", onBack: { model.onBack?() }) {
                CreativeRoundButton(symbol: "trash", label: "Discard the capture") { model.onClose?() }
            }
            CreativeImagePane(image: model.image)
                .frame(height: imageHeight)
                .modifier(CreativeDrop())
                .overlay(alignment: .bottom) {
                    MonoTransientConfirmation($model.confirmation).padding(MonoSpacing.md)
                }
                .accessibilityElement()
                .accessibilityLabel("The capture")
                .accessibilityValue(Text(verbatim: CaptureGeometry.dimensions(model.image.pointSize)))
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: CaptureGeometry.dimensions(model.image.pointSize)).font(MonoFont.metric(size: 17, weight: .semibold))
                if model.image.scale > 1 {
                    Text(verbatim: CaptureGeometry.dimensions(model.image.pixelSize) + " px").monoText(.caption, .secondary)
                }
                Spacer()
                Text(model.isKept ? "Released when you close" : "In memory only until you choose").monoText(.caption, .secondary)
            }
            .padding(.horizontal, MonoSpacing.sm)
            HStack(alignment: .top, spacing: CreativeMetrics.gap) {
                act("doc.on.doc", "Copy", "⌘C", isMain: true, isBusy: model.work == .copying) { model.copy() }
                act("square.and.arrow.down", "Save…", "⌘S", isBusy: model.work == .saving) { model.save() }
                if let isAvailable = model.isShelfAvailable {
                    act(
                        "tray.and.arrow.down", isAvailable ? "Add to Shelf" : "Shelf is off", "⇧⌘S",
                        isBusy: model.work == .shelving
                    ) { model.addToShelf() }
                    .disabled(!isAvailable)
                }
                act("text.viewfinder", "Recognise Text", "⌘T") { model.recogniseText() }
            }
            if let failure = model.failure { CreativeNotice(text: LocalizedStringKey(failure), isError: true) }
        }
        .padding(.horizontal, CreativeMetrics.inset)
        .padding(.top, MonoSpacing.tight)
        .padding(.bottom, MonoSpacing.lg)
        .frame(width: CreativeMetrics.width)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview of the capture")
    }

    /// As tall as the image asks at full width, within what a panel can take.
    private var imageHeight: CGFloat {
        let size = model.image.pointSize
        let width = CreativeMetrics.width - 2 * CreativeMetrics.inset
        return min(max(width * size.height / max(size.width, 1), 120), 340).rounded()
    }

    private func act(
        _ symbol: String, _ title: LocalizedStringKey, _ keys: String,
        isMain: Bool = false, isBusy: Bool = false, action: @escaping () -> Void
    ) -> some View {
        CreativeActButton(symbol: symbol, title: title, keys: keys, isMain: isMain, isBusy: isBusy, action: action)
            .disabled(model.work != nil)
    }
}

private struct CreativeActButton: View {
    let symbol: String
    let title: LocalizedStringKey
    let keys: String
    let isMain: Bool
    let isBusy: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @ViewState private var isHovered = false

    var body: some View {
        let shape = MonoRadius.shape(MonoRadius.lg + 2)
        Button(action: action) {
            VStack(spacing: MonoSpacing.xs) {
                Group {
                    if isBusy { ProgressView().controlSize(.small) } else { MonoIcon(symbol, scale: .medium).modifier(CreativeHoverBounce(isHovered: isHovered)) }
                }
                .foregroundStyle(isMain ? MonoPalette.void : MonoHue.creative.accent)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(isMain ? MonoHue.creative.accent : MonoHue.creative.accent.opacity(isHovered ? 0.34 : 0.22), in: shape)
                .monoAnimation(.hover, value: isHovered)
                .padding(.bottom, MonoSpacing.xxs)
                Text(title).font(MonoFont.captionEmphasised).lineLimit(1).minimumScaleFactor(0.8)
                Text(verbatim: keys).monoText(.caption, .secondary).accessibilityHidden(true)
            }
            .opacity(isEnabled || isBusy ? 1 : MonoOpacity.disabled)
            .contentShape(Rectangle())
        }
        .buttonStyle(CreativePressStyle())
        .onHover { isHovered = $0 }
        .accessibilityLabel(title)
    }
}

/// The whole image, never cropped, on the same rounded surface whatever its
/// proportions, with the marks of the lines read in it.
struct CreativeImagePane: View {
    let image: CreativeImage
    var lines: [RecognisedLine] = []
    var isReading = false
    @Environment(\.monoReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let fit = Self.fit(image.pixelSize, in: proxy.size)
            Image(decorative: image.cgImage, scale: 1)
                .resizable()
                .interpolation(.high)
                .overlay { marks(in: fit) }
                .overlay { if isReading, !reduceMotion { CreativeScanLight().accessibilityHidden(true) } }
                .frame(width: fit.width, height: fit.height)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .background(MonoHue.neutral.canvas)
        .clipShape(MonoRadius.shape(CreativeMetrics.tileRadius))
    }

    /// Each line lights up in its turn, in step with its text.
    private func marks(in size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                MonoRadius.shape(3)
                    .fill(MonoHue.network.accent.opacity(0.28))
                    .frame(width: line.box.width * size.width + 4, height: line.box.height * size.height + 2)
                    .modifier(CreativeLineFade(index: index, count: lines.count))
                    .offset(x: line.box.minX * size.width - 2, y: line.box.minY * size.height - 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    static func fit(_ size: CGSize, in bounds: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

// MARK: - Text

struct CreativeTextView: View {
    @Bindable var model: CreativeTextModel
    @ViewState private var isTargeted = false
    /// The lines are still arriving; the editor takes their place after.
    @ViewState private var isRevealed = false
    @Environment(\.monoReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: CreativeMetrics.gap) {
            CreativeHeader(title: "Text", onBack: { model.onBack?() }) { CreativeGear(action: model.onSettings) }
            Group {
                if let image = model.image {
                    HStack(spacing: CreativeMetrics.gap) {
                        CreativeImagePane(image: image, lines: model.lines, isReading: model.isBusy).frame(width: 300)
                            .accessibilityElement()
                            .accessibilityLabel("The image")
                        result
                    }
                } else {
                    entry
                }
            }
            .frame(height: 300)
            footer
        }
        .padding([.horizontal, .bottom], CreativeMetrics.inset)
        .padding(.top, MonoSpacing.tight)
        .frame(width: CreativeMetrics.textWidth)
        .onDrop(of: [.fileURL, .image], isTargeted: $isTargeted, perform: drop)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recognise Text")
    }

    // MARK: Before an image

    private var entry: some View {
        pane {
            VStack(spacing: MonoSpacing.sm) {
                switch model.phase {
                case .opening: message("photo", "Opening the image…", nil)
                case .failed(let reason): message("exclamationmark.triangle", LocalizedStringKey(reason), "Another image may work.")
                default: message("text.viewfinder", "Drop an image here", "Or choose where the text is.")
                }
                HStack(spacing: MonoSpacing.sm) {
                    Button("Capture an Area") { model.onCapture?() }.buttonStyle(.mono(.primary))
                    Button("Open an Image…") { model.openImage() }.buttonStyle(.mono(.secondary))
                }
                .padding(.top, MonoSpacing.sm)
            }
        }
        .overlay(
            MonoRadius.shape(CreativeMetrics.tileRadius)
                .strokeBorder(MonoHue.network.accent.opacity(isTargeted ? 1 : 0.4), style: StrokeStyle(lineWidth: 2, dash: [6, 6]))
        )
    }

    // MARK: Result

    @ViewBuilder
    private var result: some View {
        switch model.phase {
        case .done:
            Group {
                if isRevealed { editor } else { arrivingLines }
            }
            .background(MonoHue.network.accent.opacity(0.1))
            .clipShape(MonoRadius.shape(CreativeMetrics.tileRadius))
            .overlay(MonoRadius.shape(CreativeMetrics.tileRadius).strokeBorder(MonoHue.network.accent, lineWidth: 2))
            .task(id: model.lines) {
                isRevealed = false
                let wait = reduceMotion ? MonoMotion.content.reducedDuration : CreativeReveal.duration(count: model.lines.count)
                try? await Task.sleep(for: .seconds(wait))
                isRevealed = true
            }
        case .reading(let value):
            pane {
                VStack(spacing: MonoSpacing.sm) {
                    message("text.viewfinder", "Reading the text…", "The image stays on this Mac")
                    // One band out of one tells nothing: a bar only when it moves.
                    if value > 0, value < 1 { MonoProgressBar(value: value).frame(width: 160) }
                    Button("Cancel") { model.cancelReading() }.buttonStyle(.mono(.secondary))
                }
            }
        case .empty:
            pane { message("character.cursor.ibeam", "No text found", "Try a larger area, or another language.") }
        case .cancelled:
            pane { retry("pause.circle", "Reading cancelled") }
        case .failed(let reason):
            pane { retry("exclamationmark.triangle", LocalizedStringKey(reason)) }
        case .ready, .opening:
            pane { EmptyView() }
        }
    }

    private var editor: some View {
        TextEditor(text: $model.text)
            .font(MonoFont.body)
            .lineSpacing(3)
            .scrollContentBackground(.hidden)
            .foregroundStyle(MonoPalette.snow)
            .padding(MonoSpacing.md)
            .accessibilityLabel("Recognised text")
    }

    /// The same lines at the same place, fading in one after the other. No
    /// more than the pane can show.
    private var arrivingLines: some View {
        let lines = Array(model.lines.prefix(24))
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                Text(verbatim: line.text).font(MonoFont.body).fixedSize(horizontal: false, vertical: true)
                    .modifier(CreativeLineFade(index: index, count: lines.count))
            }
        }
        // The inset a text view gives its lines.
        .padding(.horizontal, 5)
        .padding(MonoSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func retry(_ symbol: String, _ title: LocalizedStringKey) -> some View {
        VStack(spacing: MonoSpacing.md) {
            message(symbol, title, nil)
            Button("Try Again") { model.retry() }.buttonStyle(.mono(.secondary))
        }
    }

    private func pane(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MonoHue.network.accent.opacity(0.1))
            .clipShape(MonoRadius.shape(CreativeMetrics.tileRadius))
    }

    private func message(_ symbol: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey?) -> some View {
        VStack(spacing: MonoSpacing.tight) {
            Image(systemName: symbol).font(.system(size: MonoIconSize.xlarge)).foregroundStyle(MonoHue.network.accent)
                .accessibilityHidden(true)
            Text(title).font(MonoFont.title2)
            if let detail { Text(detail).font(MonoFont.caption).foregroundStyle(MonoHue.network.label) }
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }

    // MARK: Footer

    private var footer: some View {
        VStack(spacing: MonoSpacing.sm) {
            HStack(spacing: MonoSpacing.md) {
                Picker("Language", selection: $model.language) {
                    Text("Automatic").tag("")
                    ForEach(model.languages, id: \.self) { Text(verbatim: CreativeLanguage.name($0)).tag($0) }
                }
                .pickerStyle(.menu)
                .fixedSize()
                if model.phase == .done {
                    Text("\(model.lineCount) lines, read on this Mac").monoText(.caption, .secondary)
                }
                if model.image?.wasReduced == true { Text("Large image, reduced to be read").monoText(.caption, .secondary) }
                Spacer(minLength: MonoSpacing.sm)
                MonoTransientConfirmation($model.confirmation)
                if model.phase == .done {
                    Button("Export…") { model.export() }.buttonStyle(.mono(.secondary)).disabled(!model.hasText)
                        .accessibilityHint(Text("Command S"))
                    Button("Copy Text") { model.copy() }.buttonStyle(.mono(.primary)).disabled(!model.hasText)
                } else if model.image != nil, !model.isBusy {
                    Button("Open an Image…") { model.openImage() }.buttonStyle(.mono(.secondary))
                }
            }
            .frame(height: 28)
            if let failure = model.exportFailure { CreativeNotice(text: LocalizedStringKey(failure), isError: true) }
        }
        .padding(.horizontal, MonoSpacing.xs)
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        let model = model
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in model.open(url) }
            }
        } else {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                guard let data else { return }
                Task { @MainActor in model.open(data) }
            }
        }
        return true
    }
}

/// A language of the recogniser, in the user's own.
public enum CreativeLanguage {
    public static func name(_ identifier: String, locale: Locale = .current) -> String {
        let name = locale.localizedString(forIdentifier: identifier) ?? identifier
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }
}

// MARK: - Permission and failure

/// The viewfinder with a glyph in it, a headline, and what can be done.
private struct CreativeStatement<Extra: View, Actions: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let onClose: () -> Void
    @ViewBuilder let extra: Extra
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: CreativeMetrics.gap) {
            CreativeHeader(title: "Capture", symbol: "viewfinder") {
                CreativeRoundButton(symbol: "xmark", label: "Close", action: onClose)
            }
            VStack(alignment: .leading, spacing: MonoSpacing.md) {
                CreativeViewfinder().stroke(MonoPalette.snow, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    .frame(width: 60, height: 60)
                    .overlay(MonoIcon(symbol, scale: .large).foregroundStyle(MonoHue.creative.accent))
                    .padding(.bottom, MonoSpacing.xs)
                    .accessibilityHidden(true)
                Text(title).font(MonoFont.metric(size: 22, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(message).monoText(.body, .secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                extra
                HStack(spacing: MonoSpacing.sm) { actions }.padding(.top, MonoSpacing.xs)
            }
            .padding(MonoSpacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MonoHue.neutral.canvas, in: MonoRadius.shape(CreativeMetrics.tileRadius))
        }
        .padding([.horizontal, .bottom], CreativeMetrics.inset)
        .padding(.top, MonoSpacing.tight)
        .frame(width: CreativeMetrics.width)
    }
}

/// Four corners.
public struct CreativeViewfinder: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let arm = min(rect.width, rect.height) * 0.28
        let radius = arm * 0.55
        return Path { path in
            for (x, dx) in [(rect.minX, 1.0), (rect.maxX, -1.0)] {
                for (y, dy) in [(rect.minY, 1.0), (rect.maxY, -1.0)] {
                    path.move(to: CGPoint(x: x + dx * arm, y: y))
                    path.addLine(to: CGPoint(x: x + dx * radius, y: y))
                    path.addQuadCurve(to: CGPoint(x: x, y: y + dy * radius), control: CGPoint(x: x, y: y))
                    path.addLine(to: CGPoint(x: x, y: y + dy * arm))
                }
            }
        }
    }
}

struct CreativePermissionView: View {
    let model: CreativePermissionModel

    var body: some View {
        statement
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Screen Recording permission for Creative")
            .onChange(of: model.isGranted) { _, granted in
                if granted { MonoAnnouncement.post(key: "Capture is allowed", priority: .high) }
            }
    }

    @ViewBuilder
    private var statement: some View {
        let close = { model.onClose?() }
        if model.isGranted, !model.wasRevoked {
            CreativeStatement(
                symbol: "checkmark", title: "Capture is allowed",
                message: "Ask for your capture again. If macOS still refuses, reopen MONO: it applies the change at the next launch.",
                onClose: { close() }
            ) {} actions: {
                Button("Done") { close() }.buttonStyle(.mono(.primary))
            }
        } else if model.wasRevoked {
            CreativeStatement(
                symbol: "lock", title: "The permission was withdrawn",
                message: "Allow MONO again in System Settings, then reopen MONO: macOS applies the change at the next launch.",
                onClose: { close() }
            ) {} actions: {
                settingsButton
                Button("Not Now") { close() }.buttonStyle(.mono(.secondary))
            }
        } else if model.hasAskedSystem {
            CreativeStatement(
                symbol: "nosign", title: "Capture is not allowed",
                message: "Allow MONO under Privacy & Security, Screen Recording. Colours, and text from an image file, still work.",
                onClose: { close() }
            ) {} actions: {
                settingsButton
                Button("Choose an Image…") { model.onChooseImage?() }.buttonStyle(.mono(.secondary))
            }
        } else {
            CreativeStatement(
                symbol: "viewfinder", title: "Capture needs Screen Recording",
                message: "macOS uses this name for any reading of the screen, even one still image.", onClose: { close() }
            ) {
                VStack(alignment: .leading, spacing: MonoSpacing.sm) {
                    promise("MONO reads the screen only when you capture.")
                    promise("The image stays in memory until you copy, save or keep it.")
                    promise("Nothing leaves this Mac.")
                }
            } actions: {
                Button("Continue…") { Task { await model.askSystem() } }
                    .buttonStyle(.mono(.primary))
                    .disabled(model.isAsking)
                    .accessibilityHint(Text("Shows the macOS request. Command Return"))
                ShortcutBadge(["⌘", "↩"]).accessibilityHidden(true)
                Button("Not Now") { close() }.buttonStyle(.mono(.secondary)).accessibilityHint(Text("Return or Escape"))
                Button("Open System Settings") { model.openSystemSettings() }.buttonStyle(.mono(.quiet))
            }
        }
    }

    private var settingsButton: some View {
        Button("Open System Settings") { model.openSystemSettings() }
            .buttonStyle(.mono(.primary))
            .accessibilityHint(Text("Command O"))
    }

    private func promise(_ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: MonoSpacing.snug) {
            Image(systemName: "checkmark").font(.system(size: MonoIconSize.small, weight: .bold))
                .foregroundStyle(MonoHue.creative.accent).accessibilityHidden(true)
            Text(text).monoText(.body)
        }
    }
}

struct CreativeFailureView: View {
    let model: CreativeFailureModel

    var body: some View {
        CreativeStatement(
            symbol: "exclamationmark", title: "This could not be captured", message: LocalizedStringKey(model.message),
            onClose: { model.onClose?() }
        ) {} actions: {
            Button("Try Again") { model.onRetry?() }.buttonStyle(.mono(.primary))
            Button("Close") { model.onClose?() }.buttonStyle(.mono(.secondary))
        }
    }
}
