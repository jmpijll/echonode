@testable import EchoNode
import Testing

@MainActor
struct LatestValueCacheTests {
    private final class Counter {
        var builds = 0
    }

    @Test func buildsOncePerKeyAcrossCalls() async {
        let cache = LatestValueCache<Int, String>()
        let counter = Counter()
        let build = { counter.builds += 1
            return "v\(counter.builds)"
        }

        let first = await cache.value(for: 1, build: build)
        let second = await cache.value(for: 1, build: build)

        #expect(first == second)
        #expect(counter.builds == 1)
    }

    @Test func rebuildsWhenTheKeyChanges() async {
        let cache = LatestValueCache<Int, Int>()
        let counter = Counter()
        let build = { counter.builds += 1
            return counter.builds
        }

        _ = await cache.value(for: 1, build: build)
        _ = await cache.value(for: 2, build: build)
        _ = await cache.value(for: 2, build: build)

        #expect(counter.builds == 2)
    }

    @Test func rebuildsAfterInvalidation() async {
        let cache = LatestValueCache<Int, Int>()
        let counter = Counter()
        let build = { counter.builds += 1
            return counter.builds
        }

        _ = await cache.value(for: 1, build: build)
        cache.invalidate()
        let rebuilt = await cache.value(for: 1, build: build)

        #expect(rebuilt == 2)
    }

    @Test func aBuildThatWasInvalidatedMidFlightIsNotStored() async {
        let cache = LatestValueCache<Int, Int>()
        let counter = Counter()

        _ = await cache.value(for: 1) {
            cache.invalidate()
            counter.builds += 1
            return counter.builds
        }
        let second = await cache.value(for: 1) {
            counter.builds += 1
            return counter.builds
        }

        #expect(second == 2)
    }

    @Test func aFailedBuildStoresNothing() async {
        struct Failure: Error {}
        let cache = LatestValueCache<Int, Int>()

        _ = try? await cache.value(for: 1) { throw Failure() }
        let value = await cache.value(for: 1) { 7 }

        #expect(value == 7)
    }

    // MARK: - The rescorer's key

    private func key(
        terms: [VocabularyBoostTerm] = [VocabularyBoostTerm(text: "Parakeet", aliases: ["para keet"])],
        generation: Int = 0, floor: Float = 0.70
    ) -> VocabularyBooster.RescorerKey {
        VocabularyBooster.RescorerKey(terms: terms, modelGeneration: generation, minSimilarityFloor: floor)
    }

    @Test func rescorerKeyIsEqualForIdenticalInputs() {
        #expect(key() == key())
    }

    @Test func rescorerKeyChangesWithEveryInput() {
        #expect(key() != key(terms: [VocabularyBoostTerm(text: "Parakeets", aliases: ["para keet"])]))
        #expect(key() != key(terms: [VocabularyBoostTerm(text: "Parakeet", aliases: ["parrot keet"])]))
        #expect(key() != key(terms: [VocabularyBoostTerm(text: "Parakeet", aliases: [])]))
        #expect(key() != key(terms: []))
        #expect(key() != key(generation: 1))
        #expect(key() != key(floor: 0.6))
    }

    @Test func invalidatingTheModelsRescorerCacheForcesARebuild() async {
        let model = VocabularyBoostingModel()
        let counter = Counter()
        let build = { counter.builds += 1
            return VocabularyBooster.PreparedRescorer?.none
        }

        _ = await model.rescorerCache.value(for: key(), build: build)
        _ = await model.rescorerCache.value(for: key(), build: build)
        #expect(counter.builds == 1)

        model.invalidateRescorerCache()
        _ = await model.rescorerCache.value(for: key(), build: build)
        #expect(counter.builds == 2)
    }
}
