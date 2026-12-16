#!/usr/bin/env swift
// Checks a release's appcast.xml before anything is published (ADR 0009).
//
//   scripts/verify-appcast.swift <appcast.xml> <EchoNode-X.Y.Z.dmg> <EchoNode.app> <X.Y.Z>
//   scripts/verify-appcast.swift --self-test
//
// generate_appcast signs the DMG and the feed with the private key it was given,
// and quietly leaves the DMG unsigned when that key does not belong to the app
// (it prints a warning and exits 0). So nothing here uses the private key. Both
// signatures are checked against the SUPublicEDKey inside the built app, the
// only key an installed EchoNode will ever trust, which proves the shipped app
// accepts this feed. The signed bytes follow Sparkle 2.11.0: the feed's
// signature covers everything before its last `<!-- sparkle-signatures:` block
// (SPUExtractAppcastContent), the DMG's covers the whole file.
//
// It also requires what the app's Info.plist demands of a feed
// (SURequireFeedBundleIdentifier): one `sparkle:bundleIdentifier` directly under
// `<channel>`, and exactly one `<item>` that names this version and this tag's DMG.
import CryptoKit
import Foundation

let sparkleNamespace = "http://www.andymatuschak.org/xml-namespaces/sparkle"
let expectedBundleIdentifier = "com.jmpijll.EchoNode"
let downloadPrefix = "https://github.com/jmpijll/echonode/releases/download/"

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) {
        self.description = description
    }
}

func require(_ condition: Bool, _ message: @autoclosure () -> String) throws {
    if !condition {
        throw Failure(message())
    }
}

/// The app's EdDSA public key, and the identity and version the feed has to match.
func readApp(_ app: URL, version: String) throws -> Curve25519.Signing.PublicKey {
    let plistURL = app.appendingPathComponent("Contents/Info.plist")
    guard let plist = NSDictionary(contentsOf: plistURL) as? [String: Any] else {
        throw Failure("cannot read \(plistURL.path)")
    }
    try require(
        plist["CFBundleIdentifier"] as? String == expectedBundleIdentifier,
        "the app's bundle identifier is not \(expectedBundleIdentifier)"
    )
    try require(
        plist["CFBundleShortVersionString"] as? String == version,
        "the app's CFBundleShortVersionString is not \(version)"
    )
    try require(
        plist["CFBundleVersion"] as? String == version,
        "the app's CFBundleVersion is not \(version) (Sparkle orders updates by it)"
    )
    guard let encoded = plist["SUPublicEDKey"] as? String,
          let raw = Data(base64Encoded: encoded), raw.count == 32,
          let key = try? Curve25519.Signing.PublicKey(rawRepresentation: raw)
    else {
        throw Failure("the app's SUPublicEDKey is not an EdDSA public key (still the placeholder?)")
    }
    return key
}

/// Splits a signed feed the way Sparkle's SPUExtractAppcastContent does, but strictly:
/// the block must hold one signature and the exact length of the content it signs.
func splitSignedFeed(_ feed: Data) throws -> (content: Data, signature: Data) {
    let prefix = Data("<!-- sparkle-signatures:\n".utf8)
    guard let start = feed.range(of: prefix, options: .backwards) else {
        throw Failure("the feed has no embedded signature (no sparkle-signatures block)")
    }
    guard let end = feed.range(of: Data("-->".utf8), in: start.upperBound ..< feed.endIndex) else {
        throw Failure("the feed's signature block is not closed")
    }
    try require(feed[end.upperBound...].allSatisfy { [0x20, 0x09, 0x0A, 0x0D].contains($0) }, "the feed has data after its signature block")
    // Strict UTF-8, then Foundation's line splitting, which is what SPUExtractAppcastContent uses (enumerateLinesUsingBlock).
    guard let block = String(data: feed[start.upperBound ..< end.lowerBound], encoding: .utf8) else {
        throw Failure("the feed's signature block is not valid UTF-8")
    }
    var signatures: [String] = [], lengths: [String] = []
    block.enumerateLines { line, _ in
        if line.hasPrefix("edSignature:") {
            signatures.append(line.dropFirst("edSignature:".count).trimmingCharacters(in: .whitespacesAndNewlines))
        } else if line.hasPrefix("length:") {
            lengths.append(line.dropFirst("length:".count).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
    try require(signatures.count == 1 && lengths.count == 1, "the feed's signature block must hold one edSignature and one length")
    let content = feed[feed.startIndex ..< start.lowerBound]
    try require(Int(lengths[0]) == content.count, "the feed's signed length (\(lengths[0])) is not its content length (\(content.count))")
    guard let signature = Data(base64Encoded: signatures[0]), signature.count == 64 else {
        throw Failure("the feed's edSignature is not a 64-byte base64 signature")
    }
    return (Data(content), signature)
}

func texts(_ parent: XMLElement, local name: String, uri: String?) -> [String] {
    (parent.children ?? []).compactMap { $0 as? XMLElement }
        .filter { $0.localName == name && ($0.uri ?? "") == (uri ?? "") }
        .map { ($0.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
}

func verify(feed: Data, dmg: URL, app: URL, version: String, log: (String) -> Void = { print($0) }) throws {
    let key = try readApp(app, version: version)
    let (content, feedSignature) = try splitSignedFeed(feed)
    try require(
        key.isValidSignature(feedSignature, for: content),
        "the feed's signature does not verify against the public key in the app"
    )
    log("ok: the feed's signature verifies against the app's SUPublicEDKey")

    let document = try XMLDocument(data: content, options: [.nodeLoadExternalEntitiesNever])
    guard let root = document.rootElement(), root.name == "rss" else { throw Failure("the feed's root element is not <rss>") }
    let channels = root.elements(forName: "channel")
    try require(channels.count == 1, "the feed must have one <channel>, found \(channels.count)")
    let channel = channels[0]
    let identifiers = texts(channel, local: "bundleIdentifier", uri: sparkleNamespace)
    try require(
        identifiers == [expectedBundleIdentifier],
        "<channel> must hold exactly one sparkle:bundleIdentifier \(expectedBundleIdentifier), found \(identifiers)"
    )
    let items = channel.elements(forName: "item")
    try require(items.count == 1, "the feed must have exactly one <item>, found \(items.count)")
    let item = items[0]
    try require(
        texts(item, local: "version", uri: sparkleNamespace) == [version],
        "sparkle:version is not \(version)"
    )
    try require(
        texts(item, local: "shortVersionString", uri: sparkleNamespace) == [version],
        "sparkle:shortVersionString is not \(version)"
    )
    log("ok: one item for \(version), the channel names \(expectedBundleIdentifier)")

    let enclosures = item.elements(forName: "enclosure")
    try require(enclosures.count == 1, "the item must have one <enclosure>, found \(enclosures.count)")
    let enclosure = enclosures[0]
    let expectedURL = "\(downloadPrefix)v\(version)/EchoNode-\(version).dmg"
    try require(dmg.lastPathComponent == "EchoNode-\(version).dmg", "the DMG is not named EchoNode-\(version).dmg")
    try require(
        enclosure.attribute(forName: "url")?.stringValue == expectedURL,
        "the enclosure URL is not \(expectedURL)"
    )
    let archive = try Data(contentsOf: dmg, options: .mappedIfSafe)
    try require(
        enclosure.attribute(forName: "length")?.stringValue == String(archive.count),
        "the enclosure length is not the DMG's size (\(archive.count))"
    )
    guard let encoded = enclosure.attribute(forLocalName: "edSignature", uri: sparkleNamespace)?.stringValue else {
        throw Failure("the enclosure has no sparkle:edSignature (generate_appcast skips it when its key is not the app's)")
    }
    guard let signature = Data(base64Encoded: encoded), signature.count == 64 else {
        throw Failure("the enclosure's sparkle:edSignature is not a 64-byte base64 signature")
    }
    try require(
        key.isValidSignature(signature, for: archive),
        "the DMG's signature does not verify against the public key in the app"
    )
    log("ok: the enclosure is \(expectedURL), \(archive.count) bytes, signed with the app's key")
}

// MARK: - Self-test

/// A feed shaped like generate_appcast's, built by hand so each case can break one thing.
struct Sample {
    var version = "9.9.9"
    var channelIdentifier: String? = expectedBundleIdentifier
    var items = 1
    var url: String?
    var lengthDelta = 0
    var enclosureSigner: Curve25519.Signing.PrivateKey?
    var feedSigner: Curve25519.Signing.PrivateKey?
    var signedLengthDelta = 0
    var afterSigning: (String) -> String = { $0 }
    var trailer = ""
    var blockBytes = Data()
}

func selfTest() throws {
    let key = Curve25519.Signing.PrivateKey(), other = Curve25519.Signing.PrivateKey()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("verify-appcast-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }

    let dmg = directory.appendingPathComponent("EchoNode-9.9.9.dmg")
    let archive = Data((0 ..< 5000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    try archive.write(to: dmg)

    func writeApp(publicKey: Curve25519.Signing.PublicKey) throws -> URL {
        let app = directory.appendingPathComponent("\(UUID().uuidString)/EchoNode.app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": expectedBundleIdentifier, "CFBundleShortVersionString": "9.9.9", "CFBundleVersion": "9.9.9",
            "SUPublicEDKey": publicKey.rawRepresentation.base64EncodedString()
        ]
        try (plist as NSDictionary).write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    func feed(_ sample: Sample) throws -> Data {
        let url = sample.url ?? "\(downloadPrefix)v9.9.9/EchoNode-9.9.9.dmg"
        let signature = try (sample.enclosureSigner ?? key).signature(for: archive).base64EncodedString()
        let identifier = sample.channelIdentifier.map { "<sparkle:bundleIdentifier>\($0)</sparkle:bundleIdentifier>" } ?? ""
        let item = """
        <item><title>EchoNode</title><sparkle:version>\(sample.version)</sparkle:version>
        <sparkle:shortVersionString>\(sample.version)</sparkle:shortVersionString>
        <enclosure url="\(url)" length="\(archive.count + sample.lengthDelta)" type="application/octet-stream"
        sparkle:edSignature="\(signature)"/></item>
        """
        let content = """
        <?xml version="1.0" encoding="utf-8"?>
        <rss version="2.0" xmlns:sparkle="\(sparkleNamespace)"><channel><title>EchoNode</title>
        \(identifier)\(String(repeating: item, count: sample.items))</channel></rss>

        """
        let bytes = Data(content.utf8)
        guard let signer = sample.feedSigner else { return Data(sample.afterSigning(content).utf8) }
        let block = try "<!-- sparkle-signatures:\nedSignature: \(signer.signature(for: bytes).base64EncodedString())\n"
            + "length: \(bytes.count + sample.signedLengthDelta)\n"
        let closing = Data("-->\n".utf8) + Data(sample.trailer.utf8)
        return Data(sample.afterSigning(content).utf8) + Data(block.utf8) + sample.blockBytes + closing
    }

    func attempt(_ sample: Sample, appKey: Curve25519.Signing.PublicKey? = nil, dmg file: URL? = nil) -> String? {
        do {
            let app = try writeApp(publicKey: appKey ?? key.publicKey)
            try verify(feed: feed(sample), dmg: file ?? dmg, app: app, version: "9.9.9", log: { _ in })
            return nil
        } catch {
            return String(describing: error)
        }
    }

    func signed(_ change: (inout Sample) -> Void = { _ in }) -> Sample {
        var sample = Sample(feedSigner: key)
        change(&sample)
        return sample
    }

    let tampered = directory.appendingPathComponent("tampered/EchoNode-9.9.9.dmg")
    try FileManager.default.createDirectory(at: tampered.deletingLastPathComponent(), withIntermediateDirectories: true)
    var changed = archive
    changed[100] ^= 1
    try changed.write(to: tampered)

    var failures: [String] = []
    if let error = attempt(signed()) {
        failures.append("a correct feed was rejected: \(error)")
    }
    let rejected: [(String, String, Sample, Curve25519.Signing.PublicKey?, URL?)] = [
        (
            "a feed edited after signing",
            "feed's signature does not verify",
            signed { $0.afterSigning = { $0.replacingOccurrences(of: "EchoNode</title>", with: "EchoNodX</title>") } },
            nil,
            nil
        ),
        ("a feed signed with another key", "feed's signature does not verify", signed { $0.feedSigner = other }, nil, nil),
        ("an app that trusts another key", "feed's signature does not verify", signed(), other.publicKey, nil),
        ("an unsigned feed", "no embedded signature", Sample(), nil, nil),
        ("a wrong signed length", "signed length", signed { $0.signedLengthDelta = 1 }, nil, nil),
        (
            "an invalid byte inside the signature block",
            "not valid UTF-8",
            signed { $0.blockBytes = Data("x-note: ".utf8) + Data([0xFF, 0x0A]) },
            nil,
            nil
        ),
        ("data after the signature block", "data after its signature block", signed { $0.trailer = "<item/>" }, nil, nil),
        ("a DMG changed after signing", "DMG's signature does not verify", signed(), nil, tampered),
        ("a DMG signed with another key", "DMG's signature does not verify", signed { $0.enclosureSigner = other }, nil, nil),
        ("a wrong enclosure length", "enclosure length", signed { $0.lengthDelta = 1 }, nil, nil),
        ("a wrong enclosure URL", "enclosure URL", signed { $0.url = "https://example.com/EchoNode-9.9.9.dmg" }, nil, nil),
        ("a wrong version", "sparkle:version", signed { $0.version = "9.9.8" }, nil, nil),
        ("no bundle identifier under the channel", "sparkle:bundleIdentifier", signed { $0.channelIdentifier = nil }, nil, nil),
        ("another app's bundle identifier", "sparkle:bundleIdentifier", signed { $0.channelIdentifier = "com.example.Other" }, nil, nil),
        ("two items", "exactly one <item>", signed { $0.items = 2 }, nil, nil)
    ]
    for (name, expected, sample, appKey, file) in rejected {
        if let error = attempt(sample, appKey: appKey, dmg: file) {
            if !error.contains(expected) {
                failures.append("\(name): rejected for another reason: \(error)")
            }
        } else {
            failures.append("\(name): accepted")
        }
    }
    try require(failures.isEmpty, "self-test failed:\n" + failures.joined(separator: "\n"))
    print("verify-appcast self-test: ok (a correct feed, and \(rejected.count) tampered or mismatched ones rejected)")
}

// MARK: - Main

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if arguments == ["--self-test"] {
        try selfTest()
    } else if arguments.count == 4 {
        try verify(
            feed: Data(contentsOf: URL(fileURLWithPath: arguments[0])),
            dmg: URL(fileURLWithPath: arguments[1]),
            app: URL(fileURLWithPath: arguments[2]),
            version: arguments[3]
        )
        print("appcast verified")
    } else {
        FileHandle.standardError
            .write(Data("usage: verify-appcast.swift <appcast.xml> <EchoNode-X.Y.Z.dmg> <EchoNode.app> <X.Y.Z> | --self-test\n".utf8))
        exit(2)
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
