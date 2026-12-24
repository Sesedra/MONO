// SPDX-FileCopyrightText: 2026 The MONO contributors
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Searches file names in the system's Spotlight index with `NSMetadataQuery`.
///
/// MONO keeps no index of its own and remembers nothing about what was found:
/// a search exists from the moment it starts to the moment it answers, and
/// answers with at most a few dozen names. What the index does not hold
/// (volumes and folders excluded in System Settings ▸ Spotlight, most of
/// `~/Library`, hidden files) is simply not found. Querying the index needs
/// no permission and shows no prompt; nothing is opened or read.
@MainActor
public final class SpotlightFileSearch: FileSearching {
    /// The most results read from the index for one search, whatever the
    /// caller's limit: the ranker needs some choice, not the whole disk.
    public static let rawResultCap = 200
    /// Words of a query beyond this number are ignored.
    public static let maximumTokens = 4

    private final class Run {
        let query = NSMetadataQuery()
        var observer: (any NSObjectProtocol)?
        var timeout: Task<Void, Never>?
        var continuation: CheckedContinuation<FileSearchOutcome, Never>?
    }

    private var runs: [UUID: Run] = [:]
    private let scopeOverride: [URL]?

    /// - Parameter scopeOverride: folders to search instead of the request's
    ///   scope. For tests, which search an empty temporary folder.
    public init(scopeOverride: [URL]? = nil) {
        self.scopeOverride = scopeOverride
    }

    public var activeSearchCount: Int { runs.count }

    public func search(_ request: FileSearchRequest) async -> FileSearchOutcome {
        let tokens = Self.tokens(of: request.text)
        guard !tokens.isEmpty, request.limit > 0 else { return .hits([], isComplete: true) }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: .hits([], isComplete: false))
                } else {
                    start(id, request: request, tokens: tokens, continuation: continuation)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish(id, gatheredEverything: false) }
        }
    }

    public func cancelAll() {
        for id in Array(runs.keys) { finish(id, gatheredEverything: false) }
    }

    // MARK: One search

    private func start(
        _ id: UUID, request: FileSearchRequest, tokens: [String],
        continuation: CheckedContinuation<FileSearchOutcome, Never>
    ) {
        let run = Run()
        run.continuation = continuation
        run.query.predicate = Self.predicate(for: tokens)
        run.query.searchScopes = scopeOverride ?? Self.scopes(for: request.scope)
        // Delivered on the main queue, which is the main actor's executor.
        run.observer = NotificationCenter.default.addObserver(
            forName: .NSMetadataQueryDidFinishGathering, object: run.query, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(id, gatheredEverything: true) }
        }
        runs[id] = run
        guard run.query.start() else {
            runs[id] = nil
            if let observer = run.observer { NotificationCenter.default.removeObserver(observer) }
            continuation.resume(returning: .unavailable)
            return
        }
        let budget = max(request.timeBudget, 0.05)
        run.timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(budget))
            guard !Task.isCancelled else { return }
            self?.finish(id, gatheredEverything: false)
        }
    }

    private func finish(_ id: UUID, gatheredEverything: Bool) {
        guard let run = runs.removeValue(forKey: id) else { return }
        run.timeout?.cancel()
        if let observer = run.observer { NotificationCenter.default.removeObserver(observer) }
        run.query.disableUpdates()
        let count = run.query.resultCount
        var hits: [CommandFileHit] = []
        for index in 0..<min(count, Self.rawResultCap) {
            guard let item = run.query.result(at: index) as? NSMetadataItem, let hit = Self.hit(from: item) else { continue }
            hits.append(hit)
        }
        run.query.stop()
        run.continuation?.resume(returning: .hits(hits, isComplete: gatheredEverything && count <= Self.rawResultCap))
        run.continuation = nil
    }

    // MARK: Pure parts

    /// The words of a query, at most `maximumTokens`.
    static func tokens(of text: String) -> [String] {
        Array(text.split(whereSeparator: \.isWhitespace).map(String.init).prefix(maximumTokens))
    }

    /// The user's text inside a `LIKE` pattern: `*`, `?` and `\` are data,
    /// not wildcards.
    static func escapedForLike(_ text: String) -> String {
        var result = ""
        for character in text {
            if character == "*" || character == "?" || character == "\\" { result.append("\\") }
            result.append(character)
        }
        return result
    }

    /// Every word must appear in the file name or in the displayed name,
    /// whatever the case and the accents. The text is passed as an argument,
    /// never spliced into the format string.
    static func predicate(for tokens: [String]) -> NSPredicate {
        let perToken = tokens.map { token -> NSPredicate in
            let pattern = "*\(escapedForLike(token))*"
            return NSCompoundPredicate(orPredicateWithSubpredicates: [
                NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemFSNameKey, pattern),
                NSPredicate(format: "%K LIKE[cd] %@", NSMetadataItemDisplayNameKey, pattern),
            ])
        }
        // `NSMetadataQuery` raises an exception for an AND of one predicate.
        if perToken.count == 1 { return perToken[0] }
        return NSCompoundPredicate(andPredicateWithSubpredicates: perToken)
    }

    static func scopes(for scope: CommandFileScope) -> [Any] {
        switch scope {
        case .home:
            return [NSMetadataQueryUserHomeScope]
        case .commonFolders:
            let manager = FileManager.default
            return [FileManager.SearchPathDirectory.desktopDirectory, .documentDirectory, .downloadsDirectory]
                .compactMap { manager.urls(for: $0, in: .userDomainMask).first }
        }
    }

    private static func hit(from item: NSMetadataItem) -> CommandFileHit? {
        guard let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { return nil }
        let fileName = (path as NSString).lastPathComponent
        let tree = item.value(forAttribute: NSMetadataItemContentTypeTreeKey) as? [String] ?? []
        guard isPresentable(path: path, contentTypeTree: tree) else { return nil }
        return CommandFileHit(
            path: path,
            name: (item.value(forAttribute: NSMetadataItemDisplayNameKey) as? String) ?? fileName,
            kind: item.value(forAttribute: NSMetadataItemKindKey) as? String,
            isFolder: tree.contains("public.folder") && !tree.contains("com.apple.package"),
            contentTypeTree: tree
        )
    }

    /// Leaves out what is not a document of the user's: hidden files, the
    /// Library, the inside of packages, and applications (they have their
    /// own section).
    static func isPresentable(path: String, contentTypeTree: [String]) -> Bool {
        if contentTypeTree.contains("com.apple.application-bundle") { return false }
        let components = path.split(separator: "/")
        guard let last = components.last, !last.hasPrefix(".") else { return false }
        for component in components.dropLast() {
            if component.hasPrefix(".") || component == "Library" { return false }
            let lowered = component.lowercased()
            if lowered.hasSuffix(".app") || lowered.hasSuffix(".bundle") || lowered.hasSuffix(".framework") { return false }
        }
        return true
    }
}
