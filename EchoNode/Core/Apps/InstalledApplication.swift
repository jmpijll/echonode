import AppKit
import Foundation
import os

/// One installed macOS application, for the bundle-ID pickers in Settings
/// — replaces free-text bundle ID fields, which required a user to
/// already know (or go look up) an app's identifier.
nonisolated struct InstalledApplication: Identifiable, Hashable {
    let bundleID: String
    let displayName: String
    /// Filesystem path of the `.app` bundle — used to look up its icon
    /// lazily at render time (`NSWorkspace.icon(forFile:)` rather than
    /// storing an `NSImage`, which isn't safely `Sendable`).
    let bundlePath: String

    var id: String {
        bundleID
    }
}

/// Scans standard application directories for installed apps (a directory
/// listing plus reading each bundle's `Info.plist`, not touching file
/// contents). Callable from any thread, so the Library's background stats can
/// resolve app names without a first lookup stalling the main actor.
///
/// Cold callers share a single in-flight scan instead of scanning
/// `/Applications` redundantly. UI views should read `cachedAll()` /
/// `cachedDisplayName(forBundleID:)` synchronously and warm the directory with
/// `loadAll()` in `.task` so the main actor never blocks on filesystem I/O.
/// Externally browsed apps added via `register(_:)` are stored independently of
/// the latest scan snapshot and merged atomically so concurrent scans, refreshes,
/// or duplicate bundle IDs can never drop an explicit registration.
final nonisolated class InstalledApplicationDirectory: @unchecked Sendable {
    static let shared = InstalledApplicationDirectory()

    private final class SyncWaiter: @unchecked Sendable {
        let semaphore = DispatchSemaphore(value: 0)
        var result: [InstalledApplication] = []
    }

    private struct State {
        var scanned: [InstalledApplication]?
        var registered: [String: InstalledApplication] = [:]
        var merged: [InstalledApplication]?
        var scanInFlight = false
        var syncWaiters: [SyncWaiter] = []
        var asyncWaiters: [CheckedContinuation<[InstalledApplication], Never>] = []
    }

    private let state = OSAllocatedUnfairLock<State>(initialState: State())
    private let scanner: @Sendable () -> [InstalledApplication]
    private let onJoinInFlightScan: (@Sendable () -> Void)?

    init(
        scanner: @escaping @Sendable () -> [InstalledApplication] = InstalledApplicationDirectory.scanStandardDirectories,
        onJoinInFlightScan: (@Sendable () -> Void)? = nil
    ) {
        self.scanner = scanner
        self.onJoinInFlightScan = onJoinInFlightScan
    }

    /// Already-loaded apps if a scan has completed; `nil` while cold.
    var cached: [InstalledApplication]? {
        state.withLock { $0.merged }
    }

    /// Non-blocking snapshot of known apps (the last merged scan, or any
    /// explicitly registered apps while cold). Never scans or blocks.
    func cachedAll() -> [InstalledApplication] {
        state.withLock { state in
            if let merged = state.merged {
                return merged
            }
            return Self.sortedByName(Array(state.registered.values))
        }
    }

    /// Non-blocking friendly name lookup from the cached snapshot, falling back
    /// to `bundleID` when the cache is cold or the app isn't installed.
    func cachedDisplayName(forBundleID bundleID: String) -> String {
        cachedAll().first(where: { $0.bundleID == bundleID })?.displayName ?? bundleID
    }

    private enum ScanDecision {
        /// A completed scan already answers the caller.
        case cached([InstalledApplication])
        /// Another caller owns the scan; this caller was registered as a waiter.
        case joined
        /// This caller claimed the scan slot and must run it.
        case start
    }

    /// Atomically decides how a caller joins the single-flight scan: return a
    /// warm snapshot when one is acceptable, claim the scan when none is
    /// running, or register the caller as a waiter through `join` (called under
    /// the same lock, so no waiter can attach after a finished scan resumed the
    /// waiters it had). `finishScan` resumes whatever `join` registered.
    private func decideScan(
        forceRefresh: Bool,
        join: @Sendable (inout State) -> Void
    ) -> ScanDecision {
        state.withLock { state in
            if !forceRefresh, let merged = state.merged {
                return .cached(merged)
            }
            if state.scanInFlight {
                join(&state)
                return .joined
            }
            state.scanInFlight = true
            return .start
        }
    }

    /// Returns cached installed apps, running at most one single-flight scan
    /// across concurrent cold callers. Intended for background callers; main-actor
    /// views should use `cachedAll()` + `loadAll()`.
    func all() -> [InstalledApplication] {
        let waiter = SyncWaiter()
        switch decideScan(forceRefresh: false, join: { $0.syncWaiters.append(waiter) }) {
        case let .cached(apps):
            return apps
        case .joined:
            onJoinInFlightScan?()
            waiter.semaphore.wait()
            return waiter.result
        case .start:
            return finishScan(scanner())
        }
    }

    /// Asynchronous single-flight load that runs a cold scan off the caller's
    /// executor so UI surfaces don't stall the main actor.
    func loadAll() async -> [InstalledApplication] {
        if let cached {
            return cached
        }
        return await runAsyncScan(forceRefresh: false)
    }

    /// Re-scans application directories (joining an in-flight scan if one is
    /// already active) while keeping every app added via `register(_:)`.
    @discardableResult
    func refresh() -> [InstalledApplication] {
        let waiter = SyncWaiter()
        switch decideScan(forceRefresh: true, join: { $0.syncWaiters.append(waiter) }) {
        case let .cached(apps):
            // A forced refresh never takes this branch; it stays exhaustive.
            return apps
        case .joined:
            onJoinInFlightScan?()
            waiter.semaphore.wait()
            return waiter.result
        case .start:
            return finishScan(scanner())
        }
    }

    /// Asynchronous explicit refresh off the caller's executor.
    @discardableResult
    func refresh() async -> [InstalledApplication] {
        await runAsyncScan(forceRefresh: true)
    }

    /// A friendly name for `bundleID`, for background surfaces (like Insights)
    /// that only stored the identifier — falls back to the identifier
    /// itself if the app can't be found (e.g. it was since uninstalled).
    func displayName(forBundleID bundleID: String) -> String {
        all().first(where: { $0.bundleID == bundleID })?.displayName ?? bundleID
    }

    /// Adds an app found via `makeApplication(at:)` independently of the latest
    /// scan snapshot and merges it atomically so concurrent scans, refreshes, or
    /// duplicate bundle IDs can never drop the registration.
    func register(_ app: InstalledApplication) {
        state.withLock { state in
            state.registered[app.bundleID] = app
            if let scanned = state.scanned {
                state.merged = Self.merge(scanned: scanned, registered: state.registered)
            }
        }
    }

    // MARK: - Shared instance convenience

    static var cached: [InstalledApplication]? {
        shared.cached
    }

    static func cachedAll() -> [InstalledApplication] {
        shared.cachedAll()
    }

    static func cachedDisplayName(forBundleID bundleID: String) -> String {
        shared.cachedDisplayName(forBundleID: bundleID)
    }

    static func all() -> [InstalledApplication] {
        shared.all()
    }

    static func loadAll() async -> [InstalledApplication] {
        await shared.loadAll()
    }

    @discardableResult
    static func refresh() -> [InstalledApplication] {
        shared.refresh()
    }

    @discardableResult
    static func refresh() async -> [InstalledApplication] {
        await shared.refresh()
    }

    static func displayName(forBundleID bundleID: String) -> String {
        shared.displayName(forBundleID: bundleID)
    }

    static func register(_ app: InstalledApplication) {
        shared.register(app)
    }

    /// Reads app metadata directly from an arbitrary `.app` bundle URL —
    /// for the "Browse for App…" picker fallback, which lets a
    /// user pick an app living outside the standard scanned directories
    /// (`all()`'s own scan) via a real Finder-style open panel, the same
    /// pattern several other Mac apps use for this exact situation.
    static func makeApplication(at url: URL) -> InstalledApplication? {
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return nil }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        return InstalledApplication(bundleID: bundleID, displayName: name, bundlePath: url.path)
    }

    // MARK: - Scanning and merging

    private func runAsyncScan(forceRefresh: Bool) async -> [InstalledApplication] {
        await withCheckedContinuation { continuation in
            switch decideScan(forceRefresh: forceRefresh, join: { $0.asyncWaiters.append(continuation) }) {
            case let .cached(apps):
                continuation.resume(returning: apps)
            case .joined:
                onJoinInFlightScan?()
            case .start:
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: self.finishScan(self.scanner()))
                }
            }
        }
    }

    @discardableResult
    private func finishScan(_ scannedApps: [InstalledApplication]) -> [InstalledApplication] {
        struct CompletedScan {
            let result: [InstalledApplication]
            let syncWaiters: [SyncWaiter]
            let asyncWaiters: [CheckedContinuation<[InstalledApplication], Never>]
        }

        let completed: CompletedScan = state.withLock { state in
            state.scanned = scannedApps
            let merged = Self.merge(scanned: scannedApps, registered: state.registered)
            state.merged = merged
            state.scanInFlight = false
            let sync = state.syncWaiters
            state.syncWaiters = []
            for waiter in sync {
                waiter.result = merged
            }
            let asyncList = state.asyncWaiters
            state.asyncWaiters = []
            return CompletedScan(result: merged, syncWaiters: sync, asyncWaiters: asyncList)
        }
        for waiter in completed.syncWaiters {
            waiter.semaphore.signal()
        }
        for continuation in completed.asyncWaiters {
            continuation.resume(returning: completed.result)
        }
        return completed.result
    }

    private static func scanStandardDirectories() -> [InstalledApplication] {
        let directories = ([
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            FileManager.default.urls(for: .applicationDirectory, in: .userDomainMask).first
        ] as [URL?]).compactMap(\.self)

        var seenBundleIDs = Set<String>()
        var apps: [InstalledApplication] = []
        for directory in directories {
            collectApps(in: directory, descendingOneLevel: true, seen: &seenBundleIDs, into: &apps)
        }
        return sortedByName(apps)
    }

    /// Collects `.app` bundles in `directory` and — one level deep only —
    /// inside its plain subdirectories. Real apps live one folder down often
    /// enough to matter (`/System/Applications/Utilities` holds Terminal and
    /// Disk Utility; vendors like Adobe group their apps in a folder), but a
    /// full recursive walk of `/Applications` would be wasted work — anything
    /// deeper is reachable via the picker's "Browse for App…" fallback.
    private static func collectApps(
        in directory: URL,
        descendingOneLevel: Bool,
        seen: inout Set<String>,
        into apps: inout [InstalledApplication]
    ) {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey]
        ) else { return }
        for url in contents {
            if url.pathExtension == "app" {
                guard let app = makeApplication(at: url), seen.insert(app.bundleID).inserted else { continue }
                apps.append(app)
            } else if descendingOneLevel,
                      (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                collectApps(in: url, descendingOneLevel: false, seen: &seen, into: &apps)
            }
        }
    }

    private static func merge(
        scanned: [InstalledApplication],
        registered: [String: InstalledApplication]
    ) -> [InstalledApplication] {
        var byBundleID: [String: InstalledApplication] = [:]
        byBundleID.reserveCapacity(scanned.count + registered.count)
        for app in scanned where byBundleID[app.bundleID] == nil {
            byBundleID[app.bundleID] = app
        }
        for (bundleID, app) in registered {
            byBundleID[bundleID] = app
        }
        return sortedByName(Array(byBundleID.values))
    }

    private static func sortedByName(_ apps: [InstalledApplication]) -> [InstalledApplication] {
        apps.sorted { lhs, rhs in
            let nameOrder = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            // Two apps can share a display name (an alternate or beta copy);
            // the bundle ID keeps that order stable across refreshes and
            // registrations instead of leaving it to the sort's input order.
            return nameOrder == .orderedSame ? lhs.bundleID < rhs.bundleID : nameOrder == .orderedAscending
        }
    }
}
