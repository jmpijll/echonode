import SwiftData
import SwiftUI

/// A local-only stats view over the history store (M18, "Local Insights") —
/// words dictated, dictation time, estimated time saved vs. typing, and a
/// per-app breakdown. Everything here is derived from `DictationHistoryEntry`
/// rows already on disk; nothing is measured or sent anywhere new.
struct InsightsSettingsTab: View {
    @Query private var entries: [DictationHistoryEntry]
    /// Survives across this view struct's re-creation the same way any
    /// other `@State` does; see `InsightsCache`'s own doc comment for why
    /// a plain, non-`@Observable` class is the right shape here (M61 fix,
    /// `docs/AUDIT-2026-07-30.md` §2.4).
    @State private var cache = InsightsCache()

    private var insights: HistoryInsights {
        cache.refresh(entries: entries)
        return cache.insights
    }

    private var coach: DictationCoachInsights {
        cache.refresh(entries: entries)
        return cache.coach
    }

    var body: some View {
        Form {
            if insights.wordCount == 0 {
                ContentUnavailableView(
                    "No Insights Yet",
                    systemImage: "chart.bar.xaxis",
                    description: Text("Dictate something, or transcribe an audio file, and your stats will show up here.")
                )
            } else {
                Section {
                    LabeledContent("Words dictated", value: insights.wordCount.formatted())
                    LabeledContent("Dictation time", value: formatted(insights.dictationTime))
                    LabeledContent("Time saved vs. typing", value: formatted(insights.estimatedTimeSaved))
                    Text("Time saved assumes an average typing speed of 40 words per minute.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("By App") {
                    ForEach(insights.perApp) { app in
                        LabeledContent(app.displayName, value: "\(app.wordCount.formatted()) · \(formatted(app.duration))")
                    }
                }

                coachSection
            }
        }
        .formStyle(.grouped)
    }

    /// M55 "Dictation Coach" — trends over the last 30 days, not the
    /// all-time totals above; a coach talks about *recent* habits, not a
    /// lifetime average. Shows its own "nothing recent yet" state
    /// independent of the top-level empty state, since a user with real
    /// history from months ago but no dictation in the last 30 days
    /// shouldn't see misleading zeroed trend numbers.
    private var coachSection: some View {
        Section("Coach") {
            if coach.pace.current == 0 {
                Text("No dictation in the last 30 days yet — your coach stats will pick back up once you do.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                coachRow(
                    label: Text("Filler words"), value: Text("\(perHundred(coach.fillerWordRate.current)) per 100 words"),
                    trend: coach.fillerWordRate.percentChange, lowerIsBetter: true
                )
                coachRow(
                    label: Text("Self-corrections"),
                    value: Text("\(perHundred(coach.selfCorrectionRate.current)) per 100 words"),
                    trend: coach.selfCorrectionRate.percentChange, lowerIsBetter: true
                )
                coachRow(
                    label: Text("Pace"), value: Text("\(wordsPerMinute(coach.pace.current)) words/min"),
                    trend: coach.pace.percentChange, lowerIsBetter: nil
                )
                if !coach.topCorrectedWords.isEmpty {
                    LabeledContent("Words you correct most") {
                        Text(coach.topCorrectedWords.map(\.word).joined(separator: ", "))
                    }
                }
                Text("Filler words, self-corrections, and pace compare the last 30 days to the 30 days before that.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// One coach stat row: the current value, plus a trend arrow/percent
    /// when there's a prior 30-day window to compare against. `lowerIsBetter`
    /// colors the trend green/orange when it's known which direction is
    /// good (filler words, self-corrections); `nil` for a stat with no
    /// inherent "better" direction (pace), which stays neutral either way.
    private func coachRow(label: Text, value: Text, trend: Double?, lowerIsBetter: Bool?) -> some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 2) {
                value
                if let trend {
                    let improving = lowerIsBetter.map { $0 ? trend < 0 : trend > 0 }
                    let arrow = trend < 0 ? "↓" : "↑"
                    let percent = (abs(trend) / 100).formatted(.percent.precision(.fractionLength(0)))
                    Text("\(arrow) \(percent) vs. previous 30 days")
                        .font(.caption)
                        .foregroundStyle(improving == true ? .green : (improving == false ? .orange : .secondary))
                } else {
                    Text("Not enough history yet to compare")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } label: {
            label
        }
    }

    private func perHundred(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)))
    }

    private func wordsPerMinute(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0)))
    }

    private func formatted(_ duration: TimeInterval) -> String {
        Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
    }
}

/// Caches `HistoryInsights`/`DictationCoachInsights` keyed on a cheap
/// signal of `entries`' current state — both are real O(entries) stats
/// passes (regex counting over every entry's raw text; M57 already fixed
/// the *inner* 3x language re-detection, this fixes the *outer*
/// recomputation) that previously re-ran on every SwiftUI render of this
/// tab, not just when history actually changed (M61 fix, `docs/AUDIT-2026
/// -07-30.md` §2.4).
///
/// A plain, non-`@Observable` class stored in `@State` — mutating it
/// inside a computed property during `body` evaluation doesn't itself
/// need to trigger a re-render, since `@Query`'s own change tracking on
/// `entries` is already what causes `body` to re-run in the first place;
/// this class only needs to decide, once `body` is already running,
/// whether the expensive part is worth redoing.
@MainActor
final class InsightsCache {
    private struct Key: Equatable {
        let count: Int
        let newestTimestamp: Date?
    }

    private var key: Key?
    private(set) var insights = HistoryInsights(wordCount: 0, dictationTime: 0, estimatedTimeSaved: 0, perApp: [])
    private(set) var coach = DictationCoachInsights(
        fillerWordRate: .init(current: 0, previous: nil), selfCorrectionRate: .init(current: 0, previous: nil),
        pace: .init(current: 0, previous: nil), topCorrectedWords: []
    )

    /// Recomputes only if `entries` actually changed since the last call.
    /// `count` + `newestTimestamp` is a complete signal for `HistoryStore`'s
    /// real mutation surface (verified against it, not assumed): `record`
    /// always timestamps the new row `Date()`, which — dictation always
    /// being recorded in real time, never backfilled — is always at least
    /// as new as every existing row, so any add changes `newestTimestamp`;
    /// every delete (`delete`/`deleteAll`) always changes `count`. There's
    /// no in-place edit of an existing entry in `HistoryStore` to miss.
    func refresh(entries: [DictationHistoryEntry]) {
        let newKey = Key(count: entries.count, newestTimestamp: entries.map(\.timestamp).max())
        guard newKey != key else { return }
        key = newKey
        insights = HistoryInsights.compute(from: entries)
        coach = DictationCoachInsights.compute(from: entries)
    }
}
