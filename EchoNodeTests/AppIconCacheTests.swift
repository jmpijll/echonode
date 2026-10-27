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

    @Test func pruningDropsIconsOfAppsThatAreNoLongerListed() async {
        let cache = AppIconCache { _ in NSImage(size: NSSize(width: 1, height: 1)) }
        _ = await cache.icon(for: "com.example.kept")
        _ = await cache.icon(for: "com.example.removed")

        cache.prune(keeping: ["com.example.kept"])

        #expect(cache.cached("com.example.kept") != nil)
        #expect(cache.cached("com.example.removed") == nil)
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
