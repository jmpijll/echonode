import Foundation
@testable import HarnessCore
import HarnessGate
import Testing

/// The gate's required coverage is only as good as this manifest: the
/// languages it promises must be the checked-in corpus' languages, and the
/// checked-in baseline must hold a cell for every engine × language × profile.
@Test func canonicalRegressionManifestCoversEveryRequiredCell() throws {
    let items = canonicalRegressionItems()

    // Every clean corpus item: all 59 except the 30s trailing-silence
    // hallucination probe, which stays M44-only.
    #expect(items.count == 58)
    #expect(Set(items.map(\.id)).count == items.count)
    #expect(Set(items.map(\.language)) == Set(regressionLanguages))
    #expect(Set(items.map(\.profile)) == ["clean"])
    #expect(regressionEngines.count * regressionLanguages.count == 25)

    let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let data = try Data(contentsOf: packageRoot.appendingPathComponent("baseline.json"))
    let baseline = try JSONDecoder().decode(Baseline.self, from: data)
    for engine in regressionEngines {
        for language in regressionLanguages {
            #expect(baseline.aggregates["\(engine)|\(language)|clean"] != nil)
        }
    }
}
