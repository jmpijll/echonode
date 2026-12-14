@testable import EchoNode
import Foundation
import os
import Testing

struct InstalledApplicationDirectoryTests {
    private final nonisolated class AsyncSignal: @unchecked Sendable {
        private struct State {
            var signaled = false
            var waiters: [CheckedContinuation<Void, Never>] = []
        }

        private let state = OSAllocatedUnfairLock(initialState: State())

        func signal() {
            let waiters: [CheckedContinuation<Void, Never>] = state.withLock { state in
                state.signaled = true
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
                    if state.signaled {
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

    private nonisolated static func app(_ name: String, bundleID: String) -> InstalledApplication {
        InstalledApplication(bundleID: bundleID, displayName: name, bundlePath: "/Applications/\(name).app")
    }

    @Test func concurrentColdLoadsShareASingleScan() async {
        let scanStarted = AsyncSignal()
        let allowScanFinish = DispatchSemaphore(value: 0)
        let scanCount = OSAllocatedUnfairLock(initialState: 0)

        let directory = InstalledApplicationDirectory {
            scanCount.withLock { $0 += 1 }
            scanStarted.signal()
            allowScanFinish.wait()
            return [
                Self.app("Zed", bundleID: "dev.zed.Zed"),
                Self.app("Alpha", bundleID: "com.example.alpha")
            ]
        }

        let results = await withTaskGroup(of: [InstalledApplication].self, returning: [[InstalledApplication]].self) { group in
            for _ in 0 ..< 6 {
                group.addTask {
                    await directory.loadAll()
                }
            }
            await scanStarted.wait()
            try? await Task.sleep(for: .milliseconds(30))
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

    @Test func concurrentSyncAndAsyncColdCallersShareASingleScan() async {
        let scanStarted = AsyncSignal()
        let allowScanFinish = DispatchSemaphore(value: 0)
        let scanCount = OSAllocatedUnfairLock(initialState: 0)

        let directory = InstalledApplicationDirectory {
            scanCount.withLock { $0 += 1 }
            scanStarted.signal()
            allowScanFinish.wait()
            return [Self.app("Notes", bundleID: "com.apple.Notes")]
        }

        let syncTask = Task.detached { directory.all() }
        let asyncTask = Task { await directory.loadAll() }

        await scanStarted.wait()
        try? await Task.sleep(for: .milliseconds(30))
        allowScanFinish.signal()

        let syncResult = await syncTask.value
        let asyncResult = await asyncTask.value

        #expect(scanCount.withLock { $0 } == 1)
        #expect(syncResult.map(\.bundleID) == ["com.apple.Notes"])
        #expect(asyncResult.map(\.bundleID) == ["com.apple.Notes"])
    }

    @Test func concurrentRegistrationsAndInFlightScanNeverLoseAnApp() async {
        let scanStarted = AsyncSignal()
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
