import Foundation

// M46 corpus additions on top of M44's 59-item base (Corpus.swift, untouched):
// code-switched speech (a documented category-wide weakness M44 never
// covered), long-form multi-minute dictation (where Whisper hallucination
// and streaming stability actually live), and a multi-voice matrix built
// from the voices really installed on this machine.

extension CorpusItem.Category {
    // New M46 categories are folded into `edgeCase` at the type level to
    // keep M44's Codable output stable; V2 items carry their own category
    // string in `BenchTask` instead.
}

/// Code-switched Dutch+English tech speech — the exact mixed-language shape
/// the 2026-07-19 field research flagged as poorly handled across the whole
/// category (and very common for this app's own primary user).
let codeSwitchedItems: [CorpusItem] = [
    .init(
        "cs-nlen-1", "nl", "Xander", .edgeCase,
        "Ik heb de pull request gereviewd en volgens mij kunnen we de feature branch nu mergen naar main."
    ),
    .init(
        "cs-nlen-2", "nl", "Xander", .edgeCase,
        "De deployment naar productie is gefaald omdat de database migration een timeout kreeg."
    ),
    .init(
        "cs-nlen-3", "nl", "Xander", .edgeCase,
        "Kun je in de meeting straks even de roadmap delen en de action items doornemen?"
    ),
    .init(
        "cs-nlen-4", "nl", "Xander", .edgeCase,
        "De frontend gebruikt een custom hook voor state management, maar de backend heeft nog geen caching layer."
    )
]

/// Long-form items — ~1 minute of continuous speech each. Long enough to
/// cross Whisper's 30s chunking boundary and exercise streaming-session
/// stability, short enough to keep a full bench run tractable.
let longFormItems: [CorpusItem] = [
    .init(
        "lf-en-1", "en", "Samantha", .multiSentence,
        """
        Thank you all for joining today's planning session. I want to start by reviewing where we landed last quarter, \
        because the numbers tell an interesting story. Revenue grew steadily in the European markets, but our costs \
        rose faster than expected, mostly due to infrastructure spending. The engineering team shipped fourteen \
        features, three of which drove most of the new signups. Looking ahead, we need to decide whether to invest \
        further in the enterprise segment or double down on the consumer product. My recommendation is to run a \
        short discovery phase first, talk to the ten largest customers, and only then commit the budget. If we rush \
        this decision, we risk building something nobody asked for. Let's also not forget the hiring plan: two \
        backend engineers and one designer are still open, and the recruiting pipeline has been slower than usual. \
        I'd like everyone to review the draft plan before Friday and leave comments in the shared document.
        """
    ),
    .init(
        "lf-nl-1", "nl", "Xander", .multiSentence,
        """
        Bedankt allemaal voor het aansluiten bij de planningssessie van vandaag. Ik wil beginnen met een terugblik op \
        het afgelopen kwartaal, want de cijfers vertellen een interessant verhaal. De omzet groeide gestaag in de \
        Europese markten, maar onze kosten stegen sneller dan verwacht, vooral door uitgaven aan infrastructuur. Het \
        ontwikkelteam leverde veertien nieuwe functies op, waarvan er drie het merendeel van de nieuwe aanmeldingen \
        veroorzaakten. Vooruitkijkend moeten we beslissen of we verder investeren in de zakelijke markt of juist \
        inzetten op het consumentenproduct. Mijn advies is om eerst een korte verkenningsfase te doen, met de tien \
        grootste klanten te praten, en pas daarna het budget vast te leggen. Als we deze beslissing overhaasten, \
        lopen we het risico iets te bouwen waar niemand om heeft gevraagd. Laten we ook het wervingsplan niet \
        vergeten: er staan nog twee vacatures open voor ontwikkelaars en één voor een ontwerper.
        """
    )
]

/// Extra numbers/formats items beyond M44's — emails, URLs, mixed formats.
let numbersV2Items: [CorpusItem] = [
    .init("num2-en-1", "en", "Samantha", .numbersAndDates, "Send the invoice to billing at example dot com by June 15th, and CC finance."),
    .init(
        "num2-en-2",
        "en",
        "Samantha",
        .numbersAndDates,
        "The total comes to one thousand two hundred forty-seven euros and fifty cents."
    ),
    .init("num2-nl-1", "nl", "Xander", .numbersAndDates, "Het totaalbedrag komt op twaalfhonderd zevenenveertig euro vijftig.")
]

/// All V2 synthetic additions in one list.
let corpusV2Extra: [CorpusItem] = codeSwitchedItems + longFormItems + numbersV2Items

// MARK: - Voice inventory

/// Discovers the voices actually installed on this machine by parsing
/// `say -v ?` at runtime — voice display names are locale-dependent (this
/// machine shows Dutch names like "Duits (Duitsland)"), so hardcoding full
/// display names would break on any other machine. Matching is by base name
/// (first word) + locale prefix instead.
enum VoiceInventory {
    struct Voice {
        let name: String // full display name, exactly as `say -v` wants it
        let locale: String
    }

    static let all: [Voice] = {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        task.arguments = ["-v", "?"]
        let pipe = Pipe()
        task.standardOutput = pipe
        guard (try? task.run()) != nil else { return [] }
        task.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return output.split(separator: "\n").compactMap { line -> Voice? in
            guard let hashIndex = line.firstIndex(of: "#") else { return nil }
            let head = line[..<hashIndex].trimmingCharacters(in: .whitespaces)
            // Locale is the last whitespace-separated token of the head.
            guard let localeRange = head.range(of: "[a-z]{2,3}_[A-Z]{2}$", options: .regularExpression) else { return nil }
            let locale = String(head[localeRange])
            let name = head[..<localeRange.lowerBound].trimmingCharacters(in: .whitespaces)
            return Voice(name: name, locale: locale)
        }
    }()

    /// Locales eligible per corpus language — deliberately includes real
    /// regional variants (Belgian Dutch, Mexican Spanish) as accent coverage.
    private static let localePrefixes: [String: [String]] = [
        "en": ["en_US"], "nl": ["nl_NL", "nl_BE"], "de": ["de_DE"],
        "fr": ["fr_FR"], "es": ["es_ES", "es_MX"]
    ]

    /// Alternate-voice base names per language, beyond each language's
    /// default corpus voice. A mix of classic natural voices and the
    /// Eloquence family (Grandma/Rocko/Shelley — speech-like but clearly
    /// different speakers), which conveniently exists in en/de/fr/es alike.
    private static let alternateBases: [String: [String]] = [
        "en": ["Fred", "Kathy", "Grandma", "Rocko", "Shelley"],
        "nl": ["Ellen"], // the only other Dutch voice installed (nl_BE)
        "de": ["Grandma", "Rocko", "Shelley"],
        "fr": ["Jacques", "Grandma", "Shelley"],
        "es": ["Paulina", "Grandma", "Shelley"]
    ]

    /// Resolved alternate voices for a language — full display names ready
    /// for `say -v`, only those actually installed.
    static func alternateVoices(for language: String) -> [String] {
        guard let prefixes = localePrefixes[language], let bases = alternateBases[language] else { return [] }
        return bases.compactMap { base in
            all.first { voice in
                prefixes.contains(voice.locale) && voice.name.hasPrefix(base)
            }?.name
        }
    }
}

/// The texts each language's multi-voice matrix re-synthesizes: one clean,
/// one disfluent, one jargon item per language, reused from the M44 corpus
/// so voice-tier results are directly comparable to the default voice's.
let multiVoiceTextIDs: Set<String> = [
    "en-clean-1", "en-disfluent-1", "en-jargon-1",
    "nl-clean-1", "nl-disfluent-1", "nl-jargon-1",
    "de-clean-1", "de-disfluent-1", "de-jargon-1",
    "fr-clean-1", "fr-disfluent-1", "fr-jargon-1",
    "es-clean-1", "es-disfluent-1", "es-jargon-1"
]

/// Items that get the four degradation profiles applied (bounded subset —
/// clean + jargon in the two verified languages, plus one clean item per
/// M21 language, keeps the degraded tier at ~40 runs per engine).
let degradationTextIDs: Set<String> = [
    "en-clean-1", "en-clean-2", "en-jargon-1",
    "nl-clean-1", "nl-clean-2", "nl-jargon-1",
    "de-clean-1", "fr-clean-1", "es-clean-1"
]
