import Foundation

/// The long-form comparison: WER with paired intervals, window damage, the
/// `<unk>` rate, latency and memory, as markdown for the audition report.
enum LongFormStats {
    /// What one recording looks like once aligned against its references.
    struct RecordStats {
        let record: LongFormRecord
        let referenceWords: Int
        /// Reference words in clips whose single-clip control succeeded; the
        /// long-versus-alone figures below cover only these.
        let comparedWords: Int
        /// Clips left out of those figures because their control failed.
        let excludedClips: Int
        let wer: Double
        let longErrors: Int
        let aloneErrors: Int
        /// Words right when the clip is transcribed alone and wrong in the long recording.
        let newErrors: Int
        /// Words wrong when the clip is transcribed alone and right in the long recording.
        let fixedErrors: Int
        let duplicates: [(time: Double, event: LongFormAnalysis.Event)]
        let drops: [(time: Double, event: LongFormAnalysis.Event)]
        /// Duplicate and drop events in the same clips transcribed alone.
        let aloneDuplicates: Int
        let aloneDrops: Int
        /// Reference words, and the new errors among them, before any window
        /// seam can have an effect.
        let earlyWords: Int
        let earlyNewErrors: Int
        let unknownMarkers: Int

        /// Errors the long recording adds over the same clips on their own, per reference word.
        var excessRate: Double {
            Double(longErrors - aloneErrors) / Double(max(comparedWords, 1))
        }
    }

    /// Earliest time a window seam can matter. The first window runs to about
    /// 14.96 s and the next starts a nominal 12.96 s in (14.96 s window minus
    /// 2 s overlap), moved by up to 4 s to a quieter spot
    /// (`ChunkProcessor.silenceAlignedChunkStarts`), so nothing before 8.96 s
    /// can have been merged across a seam.
    static let firstSeamEarliestSeconds = 8.96

    static func analyze(_ record: LongFormRecord, stripUnknown: Bool) -> RecordStats {
        func clean(_ text: String) -> String {
            stripUnknown ? UnknownTokenFilter.strip(text) : text
        }
        let transcript = clean(record.transcript)
        let clipTokens = record.clips.map { WER.tokens($0.reference) }
        let ref = clipTokens.flatMap(\.self)
        let hyp = WER.tokens(transcript)
        let ops = LongFormAnalysis.align(ref: ref, hyp: hyp)
        let longPerWord = LongFormAnalysis.errorsPerReferenceWord(ref: ref, ops: ops)

        var clipStartIndex: [Int] = []
        var offset = 0
        for tokens in clipTokens {
            clipStartIndex.append(offset)
            offset += tokens.count
        }
        func seconds(atReference index: Int) -> Double {
            guard let clip = clipStartIndex.lastIndex(where: { $0 <= index }) else { return 0 }
            let span = record.clips[clip]
            let words = max(clipTokens[clip].count, 1)
            let fraction = Double(index - clipStartIndex[clip]) / Double(words)
            return span.startSeconds + min(max(fraction, 0), 1) * (span.endSeconds - span.startSeconds)
        }

        var longErrors = 0
        var comparedWords = 0
        var excludedClips = 0
        var aloneErrors = 0
        var newErrors = 0
        var fixedErrors = 0
        var aloneDuplicates = 0
        var aloneDrops = 0
        var earlyWords = 0
        var earlyNewErrors = 0
        for (index, tokens) in clipTokens.enumerated() {
            guard record.clips[index].aloneError == nil else {
                excludedClips += 1
                continue
            }
            comparedWords += tokens.count
            longErrors += longPerWord[clipStartIndex[index] ..< clipStartIndex[index] + tokens.count].reduce(0, +)
            let aloneHyp = WER.tokens(clean(record.clips[index].aloneTranscript))
            let aloneOps = LongFormAnalysis.align(ref: tokens, hyp: aloneHyp)
            let alonePerWord = LongFormAnalysis.errorsPerReferenceWord(ref: tokens, ops: aloneOps)
            let aloneDamage = LongFormAnalysis.damage(ref: tokens, hyp: aloneHyp, ops: aloneOps)
            aloneErrors += alonePerWord.reduce(0, +)
            aloneDuplicates += aloneDamage.duplicates.count
            aloneDrops += aloneDamage.drops.count
            for word in tokens.indices {
                let global = clipStartIndex[index] + word
                let long = longPerWord[global] > 0
                let single = alonePerWord[word] > 0
                let early = seconds(atReference: global) < firstSeamEarliestSeconds
                earlyWords += early ? 1 : 0
                if long, !single {
                    newErrors += 1
                    earlyNewErrors += early ? 1 : 0
                } else if single, !long {
                    fixedErrors += 1
                }
            }
        }

        let damage = LongFormAnalysis.damage(ref: ref, hyp: hyp, ops: ops)
        return RecordStats(
            record: record, referenceWords: ref.count, comparedWords: comparedWords, excludedClips: excludedClips,
            wer: WER.compute(reference: record.reference, hypothesis: transcript),
            longErrors: longErrors, aloneErrors: aloneErrors, newErrors: newErrors, fixedErrors: fixedErrors,
            duplicates: damage.duplicates.map { (seconds(atReference: $0.refIndex), $0) },
            drops: damage.drops.map { (seconds(atReference: $0.refIndex), $0) },
            aloneDuplicates: aloneDuplicates, aloneDrops: aloneDrops,
            earlyWords: earlyWords, earlyNewErrors: earlyNewErrors,
            unknownMarkers: record.transcript.components(separatedBy: UnknownTokenFilter.marker).count - 1
        )
    }

    // MARK: - Report

    static let languages = ["en", "nl", "de", "fr", "es"]

    static func markdown(
        base: LongFormReport, candidate: LongFormReport, stripUnknown: Bool, eventLimit: Int = 12
    ) -> String {
        let candidateByID = Dictionary(candidate.records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var pairs: [(base: RecordStats, candidate: RecordStats)] = []
        var skipped = 0
        for record in base.records {
            guard let other = candidateByID[record.id], record.error == nil, other.error == nil else {
                skipped += 1
                continue
            }
            pairs.append((analyze(record, stripUnknown: false), analyze(other, stripUnknown: stripUnknown)))
        }
        let baseName = base.variant
        let candidateName = candidate.variant + (stripUnknown ? " (unk stripped)" : "")
        var out: [String] = []
        out.append("Paired recordings: \(pairs.count) (skipped or errored \(skipped)).\n")

        out.append(contentsOf: corpusTable(pairs.map(\.base)))
        out.append(contentsOf: werTables(pairs, baseName: baseName, candidateName: candidateName))
        out.append(contentsOf: damageTables(pairs, baseName: baseName, candidateName: candidateName))
        out.append(contentsOf: unknownTable(pairs, baseName: baseName, candidateName: candidateName))
        out.append(contentsOf: speedTable(base: base, candidate: candidate, baseName: baseName, candidateName: candidateName))
        out.append(contentsOf: eventList(pairs, baseName: baseName, candidateName: candidateName, limit: eventLimit))
        return out.joined(separator: "\n")
    }

    private static func percent(_ value: Double) -> String {
        AuditionStats.percent(value)
    }

    private static func corpusTable(_ stats: [RecordStats]) -> [String] {
        var out = [
            "### Corpus\n",
            "| Language | Recordings | Clips | Reference words | Audio (min) | Mean length (s) |",
            "| --- | ---: | ---: | ---: | ---: | ---: |"
        ]
        for language in languages {
            let own = stats.filter { $0.record.language == language && $0.record.condition == "gap" }
            guard !own.isEmpty else { continue }
            let audio = own.map(\.record.audioSeconds).reduce(0, +)
            out.append(
                "| \(language) | \(own.count) | \(own.map(\.record.clips.count).reduce(0, +)) | "
                    + "\(own.map(\.referenceWords).reduce(0, +)) | " + String(format: "%.0f", audio / 60) + " | "
                    + String(format: "%.0f", audio / Double(own.count)) + " |"
            )
        }
        out
            .append(
                "\nEach recording exists in two conditions built from the same clips (`gap`: 0.5–1 s of near-silence between clips; `tight`: clips butted together), so the counts above are per condition.\n"
            )
        return out
    }

    private static func werTables(
        _ pairs: [(base: RecordStats, candidate: RecordStats)], baseName: String, candidateName: String
    ) -> [String] {
        var out: [String] = []
        for condition in LongFormCorpus.conditions {
            out.append("### Long-form WER, `\(condition)` condition\n")
            out.append("| Slice | n | \(baseName) | \(candidateName) | Δ (cand − base) | 95% CI | Verdict |")
            out.append("| --- | ---: | ---: | ---: | ---: | --- | --- |")
            var means: [(Double, Double)] = []
            for language in languages {
                var cell = AuditionStats.Cell()
                for pair in pairs where pair.base.record.language == language && pair.base.record.condition == condition {
                    cell.base.append(pair.base.wer)
                    cell.candidate.append(pair.candidate.wer)
                }
                out.append(AuditionStats.row(language, cell))
                if !cell.base.isEmpty {
                    means.append((
                        cell.base.reduce(0, +) / Double(cell.base.count),
                        cell.candidate.reduce(0, +) / Double(cell.candidate.count)
                    ))
                }
            }
            if !means.isEmpty {
                let b = means.map(\.0).reduce(0, +) / Double(means.count)
                let c = means.map(\.1).reduce(0, +) / Double(means.count)
                out
                    .append("| **mean of languages** | | \(percent(b)) | \(percent(c)) | " + String(format: "%+.2f pts", (c - b) * 100) +
                        " | | |")
            }
            var pooled = AuditionStats.Cell()
            for pair in pairs where pair.base.record.condition == condition {
                pooled.base.append(pair.base.wer)
                pooled.candidate.append(pair.candidate.wer)
            }
            out.append(AuditionStats.row("all recordings pooled", pooled))
            out.append("")
        }
        return out
    }

    private static func damageTables(
        _ pairs: [(base: RecordStats, candidate: RecordStats)], baseName: String, candidateName: String
    ) -> [String] {
        var out: [String] = []
        out.append("### Window damage\n")
        out.append(
            "Errors are counted against the joined reference. *Alone* is the same clips transcribed one by one (no windows to cross); "
                + "*excess* is long-form errors minus alone errors, so it is what the long recording adds. *New* counts reference words "
                + "right alone and wrong in the long recording, *fixed* the reverse. *Duplicates* are inserted word runs that repeat the "
                + "words beside them; *drops* are runs of three or more reference words missing from the text. Rates are per 1,000 reference words.\n"
        )
        out
            .append(
                "| Condition | Language | Model | Words | Long errors | Alone errors | Excess | New | Fixed | Duplicates (long / alone) | Drops (long / alone) |"
            )
        out.append("| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
        for condition in LongFormCorpus.conditions {
            for language in languages + ["all"] {
                let scoped = pairs.filter {
                    $0.base.record.condition == condition && (language == "all" || $0.base.record.language == language)
                }
                guard !scoped.isEmpty else { continue }
                for (name, picks) in [(baseName, scoped.map(\.base)), (candidateName, scoped.map(\.candidate))] {
                    let words = Double(picks.map(\.comparedWords).reduce(0, +))
                    func rate(_ total: Int) -> String {
                        String(format: "%.1f", Double(total) / words * 1000)
                    }
                    out.append(
                        "| \(condition) | \(language) | \(name) | \(Int(words)) | \(rate(picks.map(\.longErrors).reduce(0, +))) | "
                            + "\(rate(picks.map(\.aloneErrors).reduce(0, +))) | "
                            + String(format: "%+.1f", Double(picks.map { $0.longErrors - $0.aloneErrors }.reduce(0, +)) / words * 1000)
                            + " | \(rate(picks.map(\.newErrors).reduce(0, +))) | \(rate(picks.map(\.fixedErrors).reduce(0, +))) | "
                            + "\(picks.map(\.duplicates.count).reduce(0, +)) / \(picks.map(\.aloneDuplicates).reduce(0, +)) | "
                            + "\(picks.map(\.drops.count).reduce(0, +)) / \(picks.map(\.aloneDrops).reduce(0, +)) |"
                    )
                }
            }
        }
        out.append("\nDuplicate and drop columns are event counts across all recordings in the row, not rates.")
        for (name, picks) in [(baseName, pairs.map(\.base)), (candidateName, pairs.map(\.candidate))] {
            let excluded = picks.map(\.excludedClips).reduce(0, +)
            let total = picks.map(\.record.clips.count).reduce(0, +)
            out.append("Clips left out because the single-clip control failed, \(name): \(excluded) of \(total).")
        }
        out.append("")

        out.append("### Where the new errors fall\n")
        out.append(
            "New errors per 1,000 reference words in the first \(String(format: "%.2f", firstSeamEarliestSeconds)) s of a recording "
                + "(before any window seam can matter) against the rest. Damage from crossing windows would show as a higher rate after.\n"
        )
        out.append("| Condition | Model | Words before | New / 1,000 before | Words after | New / 1,000 after |")
        out.append("| --- | --- | ---: | ---: | ---: | ---: |")
        for condition in LongFormCorpus.conditions {
            let scoped = pairs.filter { $0.base.record.condition == condition }
            for (name, picks) in [(baseName, scoped.map(\.base)), (candidateName, scoped.map(\.candidate))] {
                let early = picks.map(\.earlyWords).reduce(0, +)
                let late = picks.map(\.comparedWords).reduce(0, +) - early
                let earlyNew = picks.map(\.earlyNewErrors).reduce(0, +)
                let lateNew = picks.map(\.newErrors).reduce(0, +) - earlyNew
                out.append(
                    "| \(condition) | \(name) | \(early) | " + String(format: "%.1f", Double(earlyNew) / Double(max(early, 1)) * 1000)
                        + " | \(late) | " + String(format: "%.1f", Double(lateNew) / Double(max(late, 1)) * 1000) + " |"
                )
            }
        }
        out.append("")

        out.append("### Excess errors, paired (candidate − base, per reference word)\n")
        out.append("| Slice | n | \(baseName) | \(candidateName) | Δ | 95% CI | Verdict |")
        out.append("| --- | ---: | ---: | ---: | ---: | --- | --- |")
        for condition in LongFormCorpus.conditions {
            for language in languages {
                var cell = AuditionStats.Cell()
                for pair in pairs where pair.base.record.condition == condition && pair.base.record.language == language {
                    cell.base.append(pair.base.excessRate)
                    cell.candidate.append(pair.candidate.excessRate)
                }
                out.append(AuditionStats.row("\(condition) / \(language)", cell))
            }
        }
        out.append("")
        return out
    }

    private static func unknownTable(
        _ pairs: [(base: RecordStats, candidate: RecordStats)], baseName: String, candidateName: String
    ) -> [String] {
        let words = Double(pairs.map(\.base.referenceWords).reduce(0, +))
        func line(_ name: String, _ picks: [RecordStats]) -> String {
            let withMarker = picks.filter { $0.unknownMarkers > 0 }.count
            let markers = picks.map(\.unknownMarkers).reduce(0, +)
            return "| \(name) | \(withMarker) of \(picks.count) | \(markers) | " + String(format: "%.2f", Double(markers) / words * 1000) +
                " |"
        }
        return [
            "### `<unk>` in the raw transcripts\n",
            "| Model | Recordings with a marker | Markers | Per 1,000 words |",
            "| --- | ---: | ---: | ---: |",
            line(baseName, pairs.map(\.base)),
            line(candidateName, pairs.map(\.candidate)),
            ""
        ]
    }

    private static func speedTable(
        base: LongFormReport, candidate: LongFormReport, baseName: String, candidateName: String
    ) -> [String] {
        func figures(_ report: LongFormReport) -> (rtfx: Double, median: Double, p95: Double, perMinute: Double) {
            let usable = report.records.filter { $0.error == nil }
            let audio = usable.map(\.audioSeconds).reduce(0, +)
            let elapsed = usable.map(\.elapsedSeconds).reduce(0, +)
            let times = usable.map(\.elapsedSeconds).sorted()
            guard !times.isEmpty else { return (0, 0, 0, 0) }
            return (
                audio / max(elapsed, 0.001),
                times[times.count / 2],
                times[min(times.count - 1, Int(Double(times.count) * 0.95))],
                elapsed / (audio / 60)
            )
        }
        let b = figures(base)
        let c = figures(candidate)
        func megabytes(_ bytes: Int) -> Double {
            Double(bytes) / 1e6
        }
        return [
            "### Latency and memory\n",
            "| | \(baseName) | \(candidateName) |",
            "| --- | ---: | ---: |",
            String(format: "| Audio ÷ processing (RTFx) | %.0f× | %.0f× |", b.rtfx, c.rtfx),
            String(format: "| Processing per minute of audio (s) | %.2f | %.2f |", b.perMinute, c.perMinute),
            String(format: "| Median time per recording (s) | %.2f | %.2f |", b.median, c.median),
            String(format: "| 95th-percentile time per recording (s) | %.2f | %.2f |", b.p95, c.p95),
            String(
                format: "| Peak footprint after load (MB) | %.0f | %.0f |",
                megabytes(base.peakFootprintAfterLoadBytes),
                megabytes(candidate.peakFootprintAfterLoadBytes)
            ),
            String(
                format: "| Peak footprint after all long recordings (MB) | %.0f | %.0f |",
                megabytes(base.peakFootprintAfterLongFormBytes),
                megabytes(candidate.peakFootprintAfterLongFormBytes)
            ),
            String(
                format: "| Peak resident after all long recordings (MB) | %.0f | %.0f |",
                megabytes(base.maxResidentAfterLongFormBytes),
                megabytes(candidate.maxResidentAfterLongFormBytes)
            ),
            ""
        ]
    }

    private static func eventList(
        _ pairs: [(base: RecordStats, candidate: RecordStats)], baseName: String, candidateName: String, limit: Int
    ) -> [String] {
        var out = ["### Duplicate and drop events (gap condition)\n"]
        for (name, picks) in [(baseName, pairs.map(\.base)), (candidateName, pairs.map(\.candidate))] {
            out.append("**\(name)**\n")
            let own = picks.filter { $0.record.condition == "gap" }
            let events = own.flatMap { stats in
                stats.duplicates.map { (stats.record.id, $0.time, "duplicate “\($0.event.words.joined(separator: " "))”") }
                    + stats.drops.map { (stats.record.id, $0.time, "dropped \($0.event.length) words") }
            }
            if events.isEmpty {
                out.append("None.\n")
                continue
            }
            for (id, time, what) in events.prefix(limit) {
                out.append("- \(id) at about \(String(format: "%.0f", time)) s: \(what)")
            }
            out.append(events.count > limit ? "- … and \(events.count - limit) more\n" : "")
        }
        return out
    }
}
