@testable import EchoNode
import Foundation
import Testing

/// Gate for `Localizable.xcstrings`: valid JSON authored in English, a
/// non-empty `en` + `nl` value for every entry, format specifiers that agree
/// between the key and both languages, no static `String(localized:)` key
/// missing from the catalog, and a catalog that really loads at runtime.
///
/// The catalog is read from the source tree (`#filePath`-relative), not the
/// test host's bundle, so a broken or incomplete edit fails here instead of
/// silently falling back to the English key.
struct LocalizationIntegrityTests {
    private let catalogURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("EchoNode/Resources/Localizable.xcstrings")

    @Test func theCatalogIsValidJSONAuthoredInEnglish() throws {
        let catalog = try LocalizationCatalog(url: catalogURL)
        #expect(catalog.sourceLanguage == "en")
        #expect(catalog.entries.count > 400, "the catalog looks truncated: \(catalog.entries.count) entries")
        // Pinned keys: the app's own accessibility name and the site-rules
        // control that must only ever live on a site with an override.
        for key in [
            "Audio File",
            "Dictation for this site",
            "Disabled",
            "EchoNode",
            "Enabled",
            "EchoNode isn't ready yet — try again in a moment.",
            "EchoNode's Speech Engine is still downloading — try again once it's ready."
        ] {
            #expect(catalog.entries[key] != nil, "Missing catalog key: \(key)")
        }
        #expect(catalog.entries["Disable dictation for this site"] == nil)
    }

    @Test func everyEntryHasNonEmptyEnglishAndDutchText() throws {
        let catalog = try LocalizationCatalog(url: catalogURL)
        #expect(catalog.malformed.isEmpty, "Unreadable catalog entries: \(catalog.malformed.sorted())")
        var incomplete: [String] = []
        for (key, localizations) in catalog.entries.sorted(by: { $0.key < $1.key }) {
            for language in ["en", "nl"] where localizations[language]?.texts.contains(where: { !$0.isEmpty }) != true {
                incomplete.append("\(key) [\(language)]")
            }
        }
        #expect(incomplete.isEmpty, "Catalog entries missing a non-empty en or nl value: \(incomplete)")
    }

    @Test func formatSpecifiersAgreeBetweenTheKeyAndBothLanguages() throws {
        let catalog = try LocalizationCatalog(url: catalogURL)
        var disagreements: [String] = []
        for (key, localizations) in catalog.entries.sorted(by: { $0.key < $1.key }) {
            let keyPlaceholders = FormatSpecifiers.parse(key)
            for language in ["en", "nl"] {
                guard let value = localizations[language] else { continue }
                let agrees = value.texts.allSatisfy {
                    FormatSpecifiers.agree(key: keyPlaceholders, translation: FormatSpecifiers.parse($0))
                }
                guard !agrees else { continue }
                let translated = FormatSpecifiers.parse(value.texts.joined(separator: " "))
                disagreements.append(
                    "\(key) [\(language)] expects \(FormatSpecifiers.describe(keyPlaceholders)), "
                        + "found \(FormatSpecifiers.describe(translated))"
                )
            }
        }
        #expect(disagreements.isEmpty, "Format specifiers differ between a key and its translation: \(disagreements)")
    }

    @Test func everyLiteralSourceKeyExistsInTheCatalog() throws {
        let catalog = try LocalizationCatalog(url: catalogURL)
        var missing: [String] = []
        var unparseable: [String] = []
        var scanned = Set<String>()
        for url in try swiftSourceFiles() {
            let source = try #require(
                String(bytes: Data(contentsOf: url), encoding: .utf8), "not UTF-8: \(url.lastPathComponent)"
            )
            let parsed = SwiftSourceScanner.localizedKeys(in: source, file: url.lastPathComponent)
            unparseable += parsed.unparseable
            for literal in parsed.keys {
                scanned.insert(literal.key)
                if catalog.entries[literal.key] == nil {
                    missing.append("\(literal.key) — \(literal.file):\(literal.line)")
                }
            }
        }
        // Prove the scanner really read the sources, including a multi-line
        // literal, or this whole check would pass vacuously.
        #expect(scanned.count > 150, "the source scan found only \(scanned.count) localized keys")
        #expect(scanned.contains("EchoNode, recording"), "the scan missed a known single-line key")
        #expect(
            scanned.contains(
                "Fast, accurate on-device speech recognition covering 25 languages including Dutch. "
                    + "A good fit when disk space or memory is tight."
            ),
            "the scan did not parse a multi-line literal"
        )
        #expect(unparseable.isEmpty, "Could not read these localized literals: \(unparseable)")
        #expect(
            missing.isEmpty,
            """
            Static String(localized:) keys with no catalog entry: \(missing.sorted())
            Interpolations are matched as %@: pre-format any Int, Double or other \
            non-String value into a String first, exactly as ModelPreparingStatus does.
            """
        )
    }

    @Test func formatSpecifierParityRejectsSwapsDropsAndRetypes() {
        func agree(_ key: String, _ translation: String) -> Bool {
            FormatSpecifiers.agree(key: FormatSpecifiers.parse(key), translation: FormatSpecifiers.parse(translation))
        }
        // Accepted: identical arguments, a named reorder, an escaped percent,
        // and a changed precision (formatting only, not an argument).
        #expect(agree("%@ %@", "%@ %@"))
        #expect(agree("%@ %@", "%1$@ %2$@"), "implicit and named arguments may describe the same list")
        #expect(agree("%1$@ %2$lld", "%2$lld %1$@"), "a translation may reorder named arguments")
        #expect(agree("%@", "100%% %@"))
        #expect(agree("%.2f", "%.3f"))
        // Rejected: swapped positional arguments, an index outside the
        // source's range, a reused index (dropped argument) and retyped or
        // re-lengthened conversions.
        #expect(!agree("%1$@ %2$lld", "%2$@ %1$lld"), "swapped positional arguments")
        #expect(!agree("%1$@", "%2$@"), "position outside the source range")
        #expect(!agree("%1$@", "%1$@ %1$@"), "duplicate positional argument")
        #expect(!agree("%@ %@", "%1$@ %1$@"), "dropped argument")
        #expect(!agree("%lld", "%d"), "length modifier")
        #expect(!agree("%@", "%d"), "conversion type")
    }

    @Test func representativeLookupsResolveAtRuntime() throws {
        let catalog = try LocalizationCatalog(url: catalogURL)
        for key in ["Microphone", "Dictation", "Search Settings"] {
            let localizations = try #require(catalog.entries[key], "no catalog entry for \(key)")
            let expected = Set(localizations.values.flatMap(\.texts))
            #expect(
                expected.contains(String(localized: String.LocalizationValue(key))),
                "String(localized:) for \(key) did not resolve to a catalog value"
            )
        }
        // Interpolated entries keep their payload after formatting, so the
        // catalog's format specifiers really line up with the call site.
        #expect(String(localized: "Could not transcribe that file: \("sample-error")").contains("sample-error"))
        #expect(String(localized: "Last command: \u{201C}\("open the door")\u{201D}").contains("open the door"))
    }

    private func swiftSourceFiles() throws -> [URL] {
        let sources = catalogURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("EchoNode")
        return try FileManager.default.subpathsOfDirectory(atPath: sources.path)
            .filter { $0.hasSuffix(".swift") }
            .sorted()
            .map { sources.appendingPathComponent($0) }
    }
}
