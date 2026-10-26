import Foundation

enum AuditionStats {
    struct Cell {
        var base: [Double] = []
        var candidate: [Double] = []
    }

    /// Paired per-item WER difference (candidate − base) with a seeded
    /// bootstrap 95% interval over items. An interval that contains zero
    /// means the gap is within the noise of this item set.
    static func interval(_ cell: Cell, resamples: Int = 4000) -> (mean: Double, low: Double, high: Double) {
        let diffs = zip(cell.candidate, cell.base).map { $0 - $1 }
        guard !diffs.isEmpty else { return (0, 0, 0) }
        let mean = diffs.reduce(0, +) / Double(diffs.count)
        var rng = SplitMix64(seed: 8)
        var means: [Double] = []
        means.reserveCapacity(resamples)
        for _ in 0 ..< resamples {
            var sum = 0.0
            for _ in 0 ..< diffs.count {
                sum += diffs[Int.random(in: 0 ..< diffs.count, using: &rng)]
            }
            means.append(sum / Double(diffs.count))
        }
        means.sort()
        return (mean, means[Int(Double(resamples) * 0.025)], means[Int(Double(resamples) * 0.975)])
    }

    static func percent(_ value: Double) -> String {
        String(format: "%.2f%%", value * 100)
    }

    static func verdict(_ interval: (mean: Double, low: Double, high: Double)) -> String {
        if interval.low > 0 {
            return "worse"
        }
        if interval.high < 0 {
            return "better"
        }
        return "within noise"
    }

    static func row(_ label: String, _ cell: Cell) -> String {
        let n = cell.base.count
        guard n > 0 else { return "| \(label) | 0 | — | — | — | — | — |" }
        let baseMean = cell.base.reduce(0, +) / Double(n)
        let candidateMean = cell.candidate.reduce(0, +) / Double(n)
        let ci = interval(cell)
        return "| \(label) | \(n) | \(percent(baseMean)) | \(percent(candidateMean)) | "
            + String(format: "%+.2f", ci.mean * 100)
            + " pts | [" + String(format: "%+.2f, %+.2f", ci.low * 100, ci.high * 100) + "] | \(verdict(ci)) |"
    }

    static func markdown(base: AuditionReport, candidate: AuditionReport) -> String {
        let candidateByID = Dictionary(candidate.records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var paired: [(base: AuditionRecord, candidate: AuditionRecord)] = []
        var unpaired = 0
        for record in base.records {
            if let other = candidateByID[record.id] {
                paired.append((record, other))
            } else {
                unpaired += 1
            }
        }
        let errored = paired.filter { $0.base.error != nil || $0.candidate.error != nil }.count
        let languages = ["en", "nl", "de", "fr", "es"]

        func cell(_ keep: (AuditionRecord) -> Bool) -> Cell {
            var result = Cell()
            for pair in paired where keep(pair.base) {
                result.base.append(pair.base.wer)
                result.candidate.append(pair.candidate.wer)
            }
            return result
        }

        var out: [String] = []
        let header = "| Slice | n | \(base.variant) | \(candidate.variant) | Δ (cand − base) | 95% CI | Verdict |"
        let rule = "| --- | ---: | ---: | ---: | ---: | --- | --- |"
        out.append("Paired items: \(paired.count) (unpaired \(unpaired), with an error \(errored)).\n")

        for (title, keep) in [
            ("FLEURS (real speech)", { (r: AuditionRecord) in r.source == "fleurs" }),
            ("Synthetic, clean profile", { (r: AuditionRecord) in r.source == "synthetic" && r.profile == "clean" }),
            ("Synthetic, other voices", { (r: AuditionRecord) in r.profile == "voice" }),
            (
                "Synthetic, degraded audio",
                { (r: AuditionRecord) in r.source == "synthetic" && r.profile != "clean" && r.profile != "voice" }
            )
        ] {
            out.append("### \(title)\n")
            out.append(header)
            out.append(rule)
            var languageMeans: [(Double, Double)] = []
            for language in languages {
                let c = cell { keep($0) && $0.language == language }
                out.append(row(language, c))
                if !c.base.isEmpty {
                    languageMeans.append((c.base.reduce(0, +) / Double(c.base.count), c.candidate.reduce(0, +) / Double(c.candidate.count)))
                }
            }
            if !languageMeans.isEmpty {
                let b = languageMeans.map(\.0).reduce(0, +) / Double(languageMeans.count)
                let c = languageMeans.map(\.1).reduce(0, +) / Double(languageMeans.count)
                out
                    .append("| **mean of languages** | | \(percent(b)) | \(percent(c)) | " + String(format: "%+.2f pts", (c - b) * 100) +
                        " | | |")
            }
            out.append(row("all items pooled", cell(keep)))
            out.append("")
        }

        out.append("### Per category (clean synthetic, all languages)\n")
        out.append(header)
        out.append(rule)
        let categories = Set(paired.filter { $0.base.source == "synthetic" && $0.base.profile == "clean" }.map(\.base.category)).sorted()
        for category in categories {
            out.append(row(category, cell { $0.source == "synthetic" && $0.profile == "clean" && $0.category == category }))
        }
        out.append("")

        let candidateMovers = paired.sorted { ($0.candidate.wer - $0.base.wer) > ($1.candidate.wer - $1.base.wer) }
        out.append("### Largest per-item regressions (candidate worse)\n")
        out.append("| id | lang | base WER | cand WER | reference | base | candidate |")
        out.append("| --- | --- | ---: | ---: | --- | --- | --- |")
        for pair in candidateMovers.prefix(8) where pair.candidate.wer > pair.base.wer {
            out.append(
                "| \(pair.base.id) | \(pair.base.language) | \(percent(pair.base.wer)) | \(percent(pair.candidate.wer)) | "
                    + "\(cut(pair.base.reference)) | \(cut(pair.base.transcript)) | \(cut(pair.candidate.transcript)) |"
            )
        }
        out.append("")

        let flips = paired.filter { $0.candidate.wer - $0.base.wer >= 0.2 }.count
        let gains = paired.filter { $0.base.wer - $0.candidate.wer >= 0.2 }.count
        out.append("Items where the candidate is worse by ≥20 WER points: \(flips); better by ≥20 points: \(gains).\n")

        out.append("### Latency, memory, disk\n")
        func rtf(_ report: AuditionReport) -> (rtf: Double, rtfx: Double) {
            let usable = report.records.filter { $0.error == nil }
            let elapsed = usable.map(\.elapsedSeconds).reduce(0, +)
            let audio = usable.map(\.audioSeconds).reduce(0, +)
            return (elapsed / max(audio, 0.001), audio / max(elapsed, 0.001))
        }
        func perItem(_ report: AuditionReport) -> Double {
            let usable = report.records.filter { $0.error == nil }.map(\.elapsedSeconds).sorted()
            return usable.isEmpty ? 0 : usable[usable.count / 2]
        }
        out.append("| | \(base.variant) | \(candidate.variant) |")
        out.append("| --- | ---: | ---: |")
        out.append(String(format: "| Model load (s) | %.2f | %.2f |", base.loadSeconds, candidate.loadSeconds))
        out.append(String(
            format: "| First transcription (s) | %.2f | %.2f |",
            base.firstTranscriptSeconds ?? 0,
            candidate.firstTranscriptSeconds ?? 0
        ))
        out.append(String(format: "| Warm RTF (processing / audio) | %.4f | %.4f |", rtf(base).rtf, rtf(candidate).rtf))
        out.append(String(format: "| Warm RTFx (audio / processing) | %.0f× | %.0f× |", rtf(base).rtfx, rtf(candidate).rtfx))
        out.append(String(format: "| Median per-item latency (ms) | %.0f | %.0f |", perItem(base) * 1000, perItem(candidate) * 1000))
        out.append(String(
            format: "| Peak footprint after load (MB) | %.0f | %.0f |",
            Double(base.peakFootprintAfterLoadBytes) / 1e6,
            Double(candidate.peakFootprintAfterLoadBytes) / 1e6
        ))
        out.append(String(
            format: "| Peak footprint, whole run (MB) | %.0f | %.0f |",
            Double(base.peakFootprintBytes) / 1e6,
            Double(candidate.peakFootprintBytes) / 1e6
        ))
        out.append(String(
            format: "| Peak resident, whole run (MB) | %.0f | %.0f |",
            Double(base.maxResidentBytes) / 1e6,
            Double(candidate.maxResidentBytes) / 1e6
        ))
        out.append(String(
            format: "| Model on disk (MB) | %.0f | %.0f |",
            Double(base.modelBytes) / 1e6,
            Double(candidate.modelBytes) / 1e6
        ))
        out.append("| Model directory | `\(base.modelDirectory)` | `\(candidate.modelDirectory)` |")
        return out.joined(separator: "\n")
    }

    static func cut(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ")
        return flat.count > 90 ? String(flat.prefix(90)) + "…" : flat
    }
}
