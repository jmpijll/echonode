import AppKit
@testable import EchoNode
import Foundation
import os
import Testing

@MainActor
struct AppIconCacheTests {
    private final nonisolated class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [String] = []

        func record(_ id: String) {
            lock.withLock { ids.append(id) }
        }

        var all: [String] {
            lock.withLock { ids }
        }
    }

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

    @Test func aLoadedIconIsServedFromTheCacheAfterwards() async {
        let calls = Calls()
        let cache = AppIconCache { id in
            calls.record(id)
            return NSImage(size: NSSize(width: 1, height: 1))
        }
        #expect(cache.cached("com.example.app") == nil)

        let first = await cache.icon(for: "com.example.app")
        let second = await cache.icon(for: "com.example.app")

        #expect(first != nil)
        #expect(first === second)
        #expect(cache.cached("com.example.app") === first)
        #expect(calls.all == ["com.example.app"])
    }

    @Test func anAppThatCannotBeFoundIsLookedUpAgainNextTime() async {
        let calls = Calls()
        let cache = AppIconCache { id in
            calls.record(id)
            return nil
        }

        #expect(await cache.icon(for: "com.example.gone") == nil)
        #expect(await cache.icon(for: "com.example.gone") == nil)

        #expect(calls.all.count == 2)
    }

    @Test func pruningDropsIconsOfAppsThatAreNoLongerListed() async {
        let cache = AppIconCache { _ in NSImage(size: NSSize(width: 1, height: 1)) }
        _ = await cache.icon(for: "com.example.kept")
        _ = await cache.icon(for: "com.example.removed")

        cache.prune(keeping: ["com.example.kept"])

        #expect(cache.cached("com.example.kept") != nil)
        #expect(cache.cached("com.example.removed") == nil)
    }

    @Test func concurrentRequestsForTheSameBundleIDCoalesceToOneLoadDeterministically() async {
        let calls = Calls()
        let started = AsyncSignal()
        let joined = AsyncSignal()
        let release = DispatchSemaphore(value: 0)

        let cache = AppIconCache(
            loader: { id in
                calls.record(id)
                started.signal()
                release.wait()
                return NSImage(size: NSSize(width: 1, height: 1))
            },
            onJoinInFlight: {
                joined.signal()
            }
        )

        let firstTask = Task { await cache.icon(for: "com.example.shared") }
        await started.wait()
        let secondTask = Task { await cache.icon(for: "com.example.shared") }
        // Deterministically confirm the second caller attached to the in-flight request before releasing.
        await joined.wait()
        release.signal()

        let first = await firstTask.value
        let second = await secondTask.value

        #expect(first != nil)
        #expect(first === second)
        #expect(calls.all == ["com.example.shared"])
    }

    @Test func cacheEvictsLeastRecentlyUsedEntriesPastItsLimit() async {
        let cache = AppIconCache(maxEntries: 2) { _ in NSImage(size: NSSize(width: 1, height: 1)) }

        _ = await cache.icon(for: "com.example.one")
        _ = await cache.icon(for: "com.example.two")
        // Touch "one" so "two" becomes the least recently used entry.
        #expect(cache.cached("com.example.one") != nil)

        _ = await cache.icon(for: "com.example.three")

        #expect(cache.count == 2)
        #expect(cache.cached("com.example.one") != nil)
        #expect(cache.cached("com.example.two") == nil)
        #expect(cache.cached("com.example.three") != nil)
    }

    @Test func anInFlightLoadForAPrunedBundleIDNeverRepopulatesTheCache() async {
        let removedStarted = AsyncSignal()
        let keptStarted = AsyncSignal()
        let releaseRemoved = DispatchSemaphore(value: 0)
        let releaseKept = DispatchSemaphore(value: 0)

        let cache = AppIconCache { id in
            if id == "com.example.removed" {
                removedStarted.signal()
                releaseRemoved.wait()
            } else {
                keptStarted.signal()
                releaseKept.wait()
            }
            return NSImage(size: NSSize(width: 1, height: 1))
        }

        let removedTask = Task { await cache.icon(for: "com.example.removed") }
        let keptTask = Task { await cache.icon(for: "com.example.kept") }
        await removedStarted.wait()
        await keptStarted.wait()

        // Prune while both loads are still running off the main actor.
        cache.prune(keeping: ["com.example.kept"])
        releaseRemoved.signal()
        releaseKept.signal()

        let removedResult = await removedTask.value
        let keptResult = await keptTask.value

        #expect(removedResult == nil)
        #expect(cache.cached("com.example.removed") == nil)
        #expect(keptResult != nil)
        #expect(cache.cached("com.example.kept") === keptResult)
    }

    @Test func thumbnailsAreOneBitmapSizedForTheLargestDrawing() throws {
        let original = NSImage(size: NSSize(width: 512, height: 512))
        for pixels in [512, 1024, 2048] {
            let rep = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0
            ))
            original.addRepresentation(rep)
        }

        let thumbnail = AppIconCache.thumbnail(of: original)

        let reps = thumbnail.representations.compactMap { $0 as? NSBitmapImageRep }
        #expect(thumbnail.representations.count == 1)
        #expect(reps.first?.pixelsWide == Int(AppIconCache.maxPointSize * 2))
        #expect(thumbnail.size == NSSize(width: AppIconCache.maxPointSize, height: AppIconCache.maxPointSize))
    }
}
