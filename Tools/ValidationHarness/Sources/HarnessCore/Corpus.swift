import Foundation

/// One synthetic test utterance. `say`-generated at run time (never
/// committed as audio — matching this project's standing practice of never
/// checking in generated test audio), text and metadata only.
public struct CorpusItem: Sendable {
    public enum Category: String, Codable, Sendable {
        case clean, disfluent, jargon, numbersAndDates, multiSentence, veryShort, edgeCase
    }

    public let id: String
    public let language: String // ISO 639-1
    public let voice: String // real installed `say` voice
    public let category: Category
    public let text: String
    /// Present only for `.jargon` items — run twice per capable engine
    /// (once with no vocabulary terms, once with these) to measure the
    /// real delta each engine's own boosting mechanism produces.
    public let vocabularyTerms: [String]?
    /// Extra trailing silence to append after synthesis, in seconds — used
    /// by the hallucination-guard probe (M31) to reproduce a long quiet
    /// stretch without a much longer spoken sentence.
    public let trailingSilenceSeconds: Double
    /// Marks items chosen for the streaming-chunked-delivery comparison
    /// (Nemotron / Apple Speech Streaming only): run once as one whole
    /// buffer, once fed in ~85ms chunks matching real capture cadence
    /// (M41's own method), and the two transcripts compared for consistency.
    public let testChunkedStreaming: Bool

    public init(
        _ id: String, _ language: String, _ voice: String, _ category: Category, _ text: String,
        vocabularyTerms: [String]? = nil, trailingSilenceSeconds: Double = 0, testChunkedStreaming: Bool = false
    ) {
        self.id = id
        self.language = language
        self.voice = voice
        self.category = category
        self.text = text
        self.vocabularyTerms = vocabularyTerms
        self.trailingSilenceSeconds = trailingSilenceSeconds
        self.testChunkedStreaming = testChunkedStreaming
    }
}

/// The shared vocabulary-boosting term list every jargon item is tested
/// against — the exact class of proper noun this project's own prior
/// research (M22/M38/M40/M41/M42) has repeatedly found every engine mangles.
let sharedVocabularyTerms = ["EchoNode", "FluidAudio", "Kubernetes", "CoreML", "NVIDIA", "Parakeet", "WhisperKit"]

public let corpus: [CorpusItem] = [
    // MARK: English (en_US, Samantha) — the fully-verified control language

    .init("en-clean-1", "en", "Samantha", .clean, "The weather has been really nice this week, so I've been going for walks in the park."),
    .init("en-clean-2", "en", "Samantha", .clean, "Please schedule the meeting for next Tuesday afternoon if that works for everyone."),
    .init("en-clean-3", "en", "Samantha", .clean, "I'd like to order a large coffee with oat milk and no sugar, please."),

    .init(
        "en-disfluent-1",
        "en",
        "Samantha",
        .disfluent,
        "So, um, I was thinking we should, you know, maybe push the deadline back a little."
    ),
    .init("en-disfluent-2", "en", "Samantha", .disfluent, "I mean, it's not that I don't like the idea, it's just, uh, kind of risky."),
    .init("en-disfluent-3", "en", "Samantha", .disfluent, "Wait, no, sorry, I meant Thursday, not Wednesday, my bad."),

    .init(
        "en-jargon-1", "en", "Samantha", .jargon,
        "I'm testing whether EchoNode's FluidAudio engine can run inside a Kubernetes cluster using CoreML for inference.",
        vocabularyTerms: sharedVocabularyTerms
    ),
    .init(
        "en-jargon-2", "en", "Samantha", .jargon,
        "The NVIDIA Nemotron model uses a TDT decoder architecture similar to Parakeet's.",
        vocabularyTerms: sharedVocabularyTerms
    ),
    .init(
        "en-jargon-3", "en", "Samantha", .jargon,
        "Can you check if the WhisperKit large-v3-turbo checkpoint supports Metal acceleration on Apple Silicon?",
        vocabularyTerms: sharedVocabularyTerms
    ),

    .init("en-numbers-1", "en", "Samantha", .numbersAndDates, "The meeting is scheduled for March 3rd, 2026, at 2:30 in the afternoon."),
    .init(
        "en-numbers-2",
        "en",
        "Samantha",
        .numbersAndDates,
        "We sold four hundred and twelve units last quarter, up twenty-three percent from the previous one."
    ),
    .init("en-numbers-3", "en", "Samantha", .numbersAndDates, "Call me at 555-0192 before 9 a.m. tomorrow."),

    .init(
        "en-multi-1", "en", "Samantha", .multiSentence,
        "The quarterly report shows steady growth across all regions. Revenue increased by twelve percent compared to last year. However, operating costs also rose due to inflation. The board will discuss these findings at Friday's meeting.",
        testChunkedStreaming: true
    ),
    .init(
        "en-multi-2", "en", "Samantha", .multiSentence,
        "Good morning everyone. Today we'll be covering three topics: the new release, the upcoming roadmap, and open questions from the team. Let's start with the release.",
        testChunkedStreaming: true
    ),

    .init("en-short-1", "en", "Samantha", .veryShort, "Yes."),
    .init("en-short-2", "en", "Samantha", .veryShort, "Okay, stop."),
    .init("en-short-3", "en", "Samantha", .veryShort, "No."),

    // MARK: Dutch (nl_NL, Xander) — the second fully-verified language

    .init("nl-clean-1", "nl", "Xander", .clean, "Het weer is deze week echt mooi geweest, dus ik ben veel gaan wandelen in het park."),
    .init("nl-clean-2", "nl", "Xander", .clean, "Kun je de vergadering verzetten naar volgende week dinsdagmiddag?"),
    .init("nl-clean-3", "nl", "Xander", .clean, "Ik wil graag een grote koffie met havermelk en zonder suiker, alstublieft."),

    .init("nl-disfluent-1", "nl", "Xander", .disfluent, "Dus, eh, ik dacht dat we misschien de deadline een beetje moesten verzetten."),
    .init(
        "nl-disfluent-2",
        "nl",
        "Xander",
        .disfluent,
        "Ik bedoel, het is niet dat ik het idee niet leuk vind, het is gewoon, eh, een beetje riskant."
    ),
    .init("nl-disfluent-3", "nl", "Xander", .disfluent, "Wacht, nee, sorry, ik bedoelde donderdag, niet woensdag."),

    .init(
        "nl-jargon-1", "nl", "Xander", .jargon,
        "Ik test of de FluidAudio-engine van EchoNode kan draaien in een Kubernetes-cluster met CoreML voor inferentie.",
        vocabularyTerms: sharedVocabularyTerms
    ),
    .init(
        "nl-jargon-2", "nl", "Xander", .jargon,
        "Het Nemotron-model van NVIDIA gebruikt een TDT-decoder, vergelijkbaar met die van Parakeet.",
        vocabularyTerms: sharedVocabularyTerms
    ),

    .init("nl-numbers-1", "nl", "Xander", .numbersAndDates, "De vergadering is gepland op 3 maart 2026 om half drie 's middags."),
    .init(
        "nl-numbers-2",
        "nl",
        "Xander",
        .numbersAndDates,
        "We hebben vorig kwartaal vierhonderdtwaalf eenheden verkocht, drieëntwintig procent meer dan het kwartaal ervoor."
    ),

    .init(
        "nl-multi-1", "nl", "Xander", .multiSentence,
        "Het kwartaalrapport laat een gestage groei zien in alle regio's. De omzet steeg met twaalf procent ten opzichte van vorig jaar. De operationele kosten stegen echter ook door de inflatie.",
        testChunkedStreaming: true
    ),
    // M37's own artifact-leak repro shape: a multi-sentence utterance with a
    // deliberate pause at a sentence boundary, the exact condition that
    // reproduced a leaked `<unk>` token during M37's research.
    .init(
        "nl-artifact-probe", "nl", "Xander", .edgeCase,
        "Dit is de eerste zin voor de pauze. [[slnc 1500]] En dit is de tweede zin na de pauze, om te zien of er een los token lekt."
    ),

    .init("nl-short-1", "nl", "Xander", .veryShort, "Ja."),
    .init("nl-short-2", "nl", "Xander", .veryShort, "Stop, oké."),
    .init("nl-short-3", "nl", "Xander", .veryShort, "Nee."),

    // MARK: German / French / Spanish (M21's "conservative, not yet

    // native-speaker verified" languages) — lighter coverage, same shape,
    // authored without native review same as M21 itself; findings here
    // carry that same caveat forward honestly, not silently upgraded.

    .init("de-clean-1", "de", "Anna", .clean, "Das Wetter war diese Woche wirklich schön, also bin ich viel im Park spazieren gegangen."),
    .init("de-clean-2", "de", "Anna", .clean, "Können wir das Meeting bitte auf nächsten Dienstagnachmittag verschieben?"),
    .init("de-disfluent-1", "de", "Anna", .disfluent, "Also, äh, ich dachte, wir sollten die Frist vielleicht ein bisschen verschieben."),
    .init(
        "de-jargon-1", "de", "Anna", .jargon,
        "Ich teste, ob die FluidAudio-Engine von EchoNode in einem Kubernetes-Cluster mit CoreML laufen kann.",
        vocabularyTerms: sharedVocabularyTerms
    ),
    .init("de-numbers-1", "de", "Anna", .numbersAndDates, "Das Treffen ist für den 3. März 2026 um vierzehn Uhr dreißig geplant."),
    .init(
        "de-multi-1", "de", "Anna", .multiSentence,
        "Der Quartalsbericht zeigt ein stetiges Wachstum in allen Regionen. Der Umsatz stieg im Vergleich zum Vorjahr um zwölf Prozent."
    ),
    .init("de-short-1", "de", "Anna", .veryShort, "Ja."),
    .init("de-short-2", "de", "Anna", .veryShort, "Nein."),

    .init("fr-clean-1", "fr", "Thomas", .clean, "Il a fait vraiment beau cette semaine, alors je suis allé me promener dans le parc."),
    .init("fr-clean-2", "fr", "Thomas", .clean, "Pouvons-nous déplacer la réunion à mardi après-midi prochain ?"),
    .init("fr-disfluent-1", "fr", "Thomas", .disfluent, "Enfin, euh, je pensais qu'on devrait peut-être repousser un peu la date limite."),
    .init(
        "fr-jargon-1", "fr", "Thomas", .jargon,
        "Je teste si le moteur FluidAudio d'EchoNode peut fonctionner dans un cluster Kubernetes avec CoreML.",
        vocabularyTerms: sharedVocabularyTerms
    ),
    .init("fr-numbers-1", "fr", "Thomas", .numbersAndDates, "La réunion est prévue le 3 mars 2026 à quatorze heures trente."),
    .init(
        "fr-multi-1", "fr", "Thomas", .multiSentence,
        "Le rapport trimestriel montre une croissance régulière dans toutes les régions. Le chiffre d'affaires a augmenté de douze pour cent par rapport à l'année dernière."
    ),
    .init("fr-short-1", "fr", "Thomas", .veryShort, "Oui."),
    .init("fr-short-2", "fr", "Thomas", .veryShort, "Non."),

    .init("es-clean-1", "es", "Monica", .clean, "El clima ha estado muy agradable esta semana, así que he estado paseando por el parque."),
    .init("es-clean-2", "es", "Monica", .clean, "¿Podemos mover la reunión al martes por la tarde de la próxima semana?"),
    .init("es-disfluent-1", "es", "Monica", .disfluent, "Bueno, eh, pensaba que quizás deberíamos retrasar un poco la fecha límite."),
    .init(
        "es-jargon-1", "es", "Monica", .jargon,
        "Estoy probando si el motor FluidAudio de EchoNode puede ejecutarse en un clúster de Kubernetes con CoreML.",
        vocabularyTerms: sharedVocabularyTerms
    ),
    .init(
        "es-numbers-1",
        "es",
        "Monica",
        .numbersAndDates,
        "La reunión está programada para el 3 de marzo de 2026 a las dos y media de la tarde."
    ),
    .init(
        "es-multi-1", "es", "Monica", .multiSentence,
        "El informe trimestral muestra un crecimiento constante en todas las regiones. Los ingresos aumentaron un doce por ciento respecto al año anterior."
    ),
    .init("es-short-1", "es", "Monica", .veryShort, "Sí."),
    .init("es-short-2", "es", "Monica", .veryShort, "No."),

    // MARK: Edge-case probes

    // M31's own hallucination-guard reproduction shape: a short real
    // sentence followed by a long quiet stretch, the exact condition that
    // made Whisper repeat "Thank you." five times before the fix.
    .init(
        "en-hallucination-probe", "en", "Samantha", .edgeCase,
        "This is a short sentence before a long quiet stretch.",
        trailingSilenceSeconds: 30
    ),
    // Silero VAD's minimumTranscribableSamples floor is 0.3s — these are
    // real single-syllable utterances close to that floor, on top of the
    // veryShort category above which is already sub-2-word but not
    // deliberately clipped this tight.
    .init("en-vad-floor-1", "en", "Samantha", .veryShort, "Hi."),
    .init("en-vad-floor-2", "en", "Samantha", .veryShort, "Go.")
]
