import AppKit
@testable import EchoNode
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
}
