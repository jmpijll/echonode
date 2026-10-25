import SwiftData
import SwiftUI

/// A local-only stats view over the history store (M18, "Local Insights") —
/// words dictated, dictation time, estimated time saved vs. typing, and a
/// per-app breakdown. Everything here is derived from `DictationHistoryEntry`
/// rows already on disk; nothing is measured or sent anywhere new.
struct InsightsSettingsTab: View {
    @Query(sort: \DictationHistoryEntry.timestamp, order: .reverse) private var entries: [DictationHistoryEntry]
    @State private var cache = InsightsCache()

    var body: some View {
        let snapshot = cache.snapshot(newestFirst: entries)
        let insights = snapshot.insights
        let coach = snapshot.coach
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

                coachSection(coach)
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
    private func coachSection(_ coach: DictationCoachInsights) -> some View {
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
