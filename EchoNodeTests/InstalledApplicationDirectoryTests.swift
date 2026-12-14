@testable import EchoNode
import Foundation
import os
import Testing

struct InstalledApplicationDirectoryTests {
    private final nonisolated class AsyncCountdown: @unchecked Sendable {
        private struct State {
            var remaining: Int
            var waiters: [CheckedContinuation<Void, Never>] = []
        }

        private let state: OSAllocatedUnfairLock<State>

        init(count: Int) {
            state = OSAllocatedUnfairLock(initialState: State(remaining: max(0, count)))
        }

        func signal() {
            let waiters: [CheckedContinuation<Void, Never>] = state.withLock { state in
                guard state.remaining > 0 else { return [] }
                state.remaining -= 1
                guard state.remaining == 0 else { return [] }
                let pending = state.waiters
                state.waiters = []
                return pending
            }
            for waiter in waiters {
                waiter.resume()
            }
        }

        func wait() async {
            await withCheckedContinuation { continuation in
                let shouldResume = state.withLock { state -> Bool in
                    if state.remaining == 0 {
                        return true
                    }
                    state.waiters.append(continuation)
                    return false
                }
                if shouldResume {
                    continuation.resume()
                }
            }
        }
    }

    private nonisolated static func app(
        _ name: String,
        bundleID: String,
        path: String? = nil
    ) -> InstalledApplication {
        InstalledApplication(bundleID: bundleID, displayName: name, bundlePath: path ?? "/Applications/\(name).app")
    }

    @Test func cachedLookupsNeverTriggerOrBlockOnAColdScanWhileAsyncLoadPopulatesCache() async {
        let scanStarted = AsyncCountdown(count: 1)
        let allowScanFinish = DispatchSemaphore(value: 0)
        let scanCount = OSAllocatedUnfairLock(initialState: 0)

        let directory = InstalledApplicationDirectory {
            scanCount.withLock { $0 += 1 }
            scanStarted.signal()
            allowScanFinish.wait()
            return [Self.app("Safari", bundleID: "com.apple.Safari")]
        }

        // Synchronous cached lookups on a cold directory must not trigger a scan.
        #expect(directory.cachedAll().isEmpty)
        #expect(directory.cachedDisplayName(forBundleID: "com.apple.Safari") == "com.apple.Safari")
        #expect(scanCount.withLock { $0 } == 0)

        // Start a cold background scan and verify cached lookups still return immediately without blocking.
        let loadTask = Task { await directory.loadAll() }
        await scanStarted.wait()

        #expect(directory.cachedAll().isEmpty)
        #expect(directory.cachedDisplayName(forBundleID: "com.apple.Safari") == "com.apple.Safari")

        allowScanFinish.signal()
        let loaded = await loadTask.value

        #expect(loaded.map(\.bundleID) == ["com.apple.Safari"])
        #expect(directory.cachedAll().map(\.bundleID) == ["com.apple.Safari"])
        #expect(directory.cachedDisplayName(forBundleID: "com.apple.Safari") == "Safari")
        #expect(scanCount.withLock { $0 } == 1)
    }

    @Test func concurrentColdLoadsShareASingleScanDeterministically() async {
        let scanStarted = AsyncCountdown(count: 1)
        let followersJoined = AsyncCountdown(count: 5)
        let allowScanFinish = DispatchSemaphore(value: 0)
        let scanCount = OSAllocatedUnfairLock(initialState: 0)

        let directory = InstalledApplicationDirectory(
            scanner: {
                scanCount.withLock { $0 += 1 }
                scanStarted.signal()
                allowScanFinish.wait()
                return [
                    Self.app("Zed", bundleID: "dev.zed.Zed"),
                    Self.app("Alpha", bundleID: "com.example.alpha")
                ]
            },
            onJoinInFlightScan: {
                followersJoined.signal()
            }
        )

        let results = await withTaskGroup(of: [InstalledApplication].self, returning: [[InstalledApplication]].self) { group in
            for _ in 0 ..< 6 {
                group.addTask {
                    await directory.loadAll()
                }
            }
            await scanStarted.wait()
            // Wait until all 5 sibling callers have genuinely attached to the in-flight scan.
            await followersJoined.wait()
            allowScanFinish.signal()

            var collected: [[InstalledApplication]] = []
            for await apps in group {
                collected.append(apps)
            }
            return collected
        }

        #expect(scanCount.withLock { $0 } == 1)
        #expect(results.count == 6)
        for apps in results {
            #expect(apps.map(\.bundleID) == ["com.example.alpha", "dev.zed.Zed"])
        }
    }

    @Test func concurrentSyncAndAsyncColdCallersShareASingleScanDeterministically() async {
        let scanStarted = AsyncCountdown(count: 1)
        let followerJoined = AsyncCountdown(count: 1)
        let allowScanFinish = DispatchSemaphore(value: 0)
        let scanCount = OSAllocatedUnfairLock(initialState: 0)

        let directory = InstalledApplicationDirectory(
            scanner: {
                scanCount.withLock { $0 += 1 }
                scanStarted.signal()
                allowScanFinish.wait()
                return [Self.app("Notes", bundleID: "com.apple.Notes")]
            },
            onJoinInFlightScan: {
                followerJoined.signal()
            }
        )

        let syncTask = Task.detached { directory.all() }
        let asyncTask = Task { await directory.loadAll() }

        await scanStarted.wait()
        await followerJoined.wait()
        allowScanFinish.signal()

        let syncResult = await syncTask.value
        let asyncResult = await asyncTask.value

        #expect(scanCount.withLock { $0 } == 1)
        #expect(syncResult.map(\.bundleID) == ["com.apple.Notes"])
        #expect(asyncResult.map(\.bundleID) == ["com.apple.Notes"])
    }

    @Test func concurrentRegistrationsAndInFlightScanNeverLoseAnApp() async {
        let scanStarted = AsyncCountdown(count: 1)
        let allowScanFinish = DispatchSemaphore(value: 0)

        let directory = InstalledApplicationDirectory {
            scanStarted.signal()
            allowScanFinish.wait()
            return [Self.app("Mail", bundleID: "com.apple.mail")]
        }

        let loadTask = Task { await directory.loadAll() }
        await scanStarted.wait()

        // Register several apps concurrently while the cold scan is still running.
        await withTaskGroup(of: Void.self) { group in
            for index in 0 ..< 12 {
                group.addTask {
                    directory.register(Self.app("Custom \(index)", bundleID: "com.example.custom.\(index)"))
                }
            }
        }

        allowScanFinish.signal()
        let initial = await loadTask.value

        let expectedIDs = Set(["com.apple.mail"] + (0 ..< 12).map { "com.example.custom.\($0)" })
        #expect(Set(initial.map(\.bundleID)) == expectedIDs)

        // Concurrent registrations on an already-warm cache also keep every addition.
        await withTaskGroup(of: Void.self) { group in
            for index in 12 ..< 24 {
                group.addTask {
                    directory.register(Self.app("Custom \(index)", bundleID: "com.example.custom.\(index)"))
                }
            }
        }
        let afterWarmRegistrations = directory.all()
        let allExpectedIDs = Set(["com.apple.mail"] + (0 ..< 24).map { "com.example.custom.\($0)" })
        #expect(Set(afterWarmRegistrations.map(\.bundleID)) == allExpectedIDs)
    }

    @Test func registeringAnAlternateCopyOfAScannedBundleIDSurvivesRefreshThatDropsOriginal() async {
        let refreshStarted = AsyncCountdown(count: 1)
        let allowRefreshFinish = DispatchSemaphore(value: 0)
        let scanStep = OSAllocatedUnfairLock(initialState: 0)

        let originalMail = Self.app("Mail", bundleID: "com.apple.mail", path: "/Applications/Mail.app")
        let alternateMail = Self.app("Mail Beta", bundleID: "com.apple.mail", path: "/Users/test/Apps/Mail.app")

        let directory = InstalledApplicationDirectory {
            let step = scanStep.withLock { value -> Int in
                value += 1
                return value
            }
            if step == 1 {
                return [originalMail]
            }
            if step == 2 {
                refreshStarted.signal()
                allowRefreshFinish.wait()
                // Refreshed scan omits originalMail completely.
                return [Self.app("Safari", bundleID: "com.apple.Safari")]
            }
            // Third scan re-includes originalMail; the explicit registration must still win without duplicates.
            return [originalMail, Self.app("Safari", bundleID: "com.apple.Safari")]
        }

        let initial = await directory.loadAll()
        #expect(initial == [originalMail])

        // Start a refresh that will drop originalMail, and register alternateMail mid-refresh.
        let refreshTask = Task { await directory.refresh() }
        await refreshStarted.wait()
        directory.register(alternateMail)
        allowRefreshFinish.signal()

        let afterDropRefresh = await refreshTask.value
        let matchingAfterDrop = afterDropRefresh.filter { $0.bundleID == "com.apple.mail" }
        #expect(matchingAfterDrop == [alternateMail])
        #expect(Set(afterDropRefresh.map(\.bundleID)) == ["com.apple.mail", "com.apple.Safari"])

        // A later refresh that includes originalMail again keeps alternateMail with no duplicates.
        let afterRestoreRefresh = await directory.refresh()
        let matchingAfterRestore = afterRestoreRefresh.filter { $0.bundleID == "com.apple.mail" }
        #expect(matchingAfterRestore == [alternateMail])
    }

    @Test func appsWithTheSameDisplayNameSortByBundleIDAcrossRefreshes() async {
        let generation = OSAllocatedUnfairLock(initialState: 0)
        let alphaMail = Self.app("Mail", bundleID: "com.example.mail.alpha", path: "/Applications/Mail Alpha.app")
        let betaMail = Self.app("Mail", bundleID: "com.example.mail.beta", path: "/Applications/Mail Beta.app")
        let directory = InstalledApplicationDirectory {
            let step = generation.withLock { value -> Int in
                value += 1
                return value
            }
            return step.isMultiple(of: 2) ? [alphaMail, betaMail] : [betaMail, alphaMail]
        }

        let firstLoad = await directory.loadAll()
        let refreshed = await directory.refresh()

        #expect(firstLoad.map(\.bundleID) == ["com.example.mail.alpha", "com.example.mail.beta"])
        #expect(refreshed.map(\.bundleID) == firstLoad.map(\.bundleID))
    }

    @Test func refreshPicksUpNewAppsAndPreservesRegisteredOnes() async {
        let generation = OSAllocatedUnfairLock(initialState: 0)
        let directory = InstalledApplicationDirectory {
            let step = generation.withLock { value -> Int in
                value += 1
                return value
            }
            if step == 1 {
                return [Self.app("Mail", bundleID: "com.apple.mail")]
            }
            return [
                Self.app("Mail", bundleID: "com.apple.mail"),
                Self.app("Safari", bundleID: "com.apple.Safari")
            ]
        }

        _ = await directory.loadAll()
        directory.register(Self.app("Browsed Tool", bundleID: "com.example.browsed"))

        let refreshed = await directory.refresh()
        #expect(Set(refreshed.map(\.bundleID)) == ["com.apple.mail", "com.apple.Safari", "com.example.browsed"])
        #expect(directory.displayName(forBundleID: "com.example.browsed") == "Browsed Tool")
        #expect(directory.displayName(forBundleID: "com.example.unknown") == "com.example.unknown")
    }
}
