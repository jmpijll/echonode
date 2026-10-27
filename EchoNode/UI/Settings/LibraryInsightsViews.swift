import SwiftUI

/// The Library's header strip: the headline numbers always visible, the
/// per-app breakdown and the Coach one disclosure away. The Coach only appears
/// once there are enough recent dictations for its trends to mean anything.
struct InsightsStrip: View {
    let snapshot: InsightsSnapshot
    /// `nil` until the Coach has been computed (it only is once expanded).
    let coach: DictationCoachInsights?
    @Binding var showsCoach: Bool
    @State private var showsByApp = false

    var body: some View {
        let insights = snapshot.insights
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                stat("Words dictated", value: insights.wordCount.formatted())
                    .settingsAnchor(.library, "Words dictated")
                stat("Dictation time", value: formatted(insights.dictationTime))
                    .settingsAnchor(.library, "Dictation time")
                stat("Time saved vs. typing", value: formatted(insights.estimatedTimeSaved))
                    .settingsAnchor(.library, "Time saved vs. typing")
                    .help("Time saved assumes an average typing speed of 40 words per minute.")
            }
            DisclosureGroup("By App", isExpanded: $showsByApp) {
                VStack(spacing: 4) {
                    ForEach(insights.perApp) { app in
                        LabeledContent(app.displayName, value: "\(app.wordCount.formatted()) · \(formatted(app.duration))")
                    }
                }
                .padding(.top, 4)
            }
            .settingsAnchor(.library, "By App")
            if snapshot.coachHasEnoughData {
                DisclosureGroup("Coach", isExpanded: $showsCoach) {
                    if let coach {
                        CoachRows(coach: coach)
                            .padding(.top, 4)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 4)
                    }
                }
                .settingsAnchor(.library, "Coach")
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func stat(_ label: LocalizedStringKey, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private func formatted(_ duration: TimeInterval) -> String {
        Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
    }
}

/// Stands in for `InsightsStrip` while the first computation runs, so the
/// list below doesn't jump when the numbers arrive.
struct InsightsStripPlaceholder: View {
    var body: some View {
        HStack {
            ProgressView()
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity, minHeight: 100)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Trends over the last 30 days, not all-time totals: a coach talks about
/// recent habits.
private struct CoachRows: View {
    let coach: DictationCoachInsights

    var body: some View {
        VStack(spacing: 6) {
            coachRow(
                label: Text("Filler words"), value: Text("\(perHundred(coach.fillerWordRate.current)) per 100 words"),
                trend: coach.fillerWordRate.percentChange, lowerIsBetter: true
            )
            .settingsAnchor(.library, "Filler words")
            coachRow(
                label: Text("Self-corrections"),
                value: Text("\(perHundred(coach.selfCorrectionRate.current)) per 100 words"),
                trend: coach.selfCorrectionRate.percentChange, lowerIsBetter: true
            )
            .settingsAnchor(.library, "Self-corrections")
            coachRow(
                label: Text("Pace"), value: Text("\(wordsPerMinute(coach.pace.current)) words/min"),
                trend: coach.pace.percentChange, lowerIsBetter: nil
            )
            .settingsAnchor(.library, "Pace")
            LabeledContent("Words you correct most") {
                if coach.topCorrectedWords.isEmpty {
                    Text("No corrections yet")
                        .foregroundStyle(.secondary)
                } else {
                    Text(coach.topCorrectedWords.map(\.word).joined(separator: ", "))
                }
            }
            .settingsAnchor(.library, "Words you correct most")
            Text("Filler words, self-corrections, and pace compare the last 30 days to the 30 days before that.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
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
}
