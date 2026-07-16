import SwiftData
import SwiftUI

/// A local-only stats view over the history store (M18, "Local Insights") —
/// words dictated, dictation time, estimated time saved vs. typing, and a
/// per-app breakdown. Everything here is derived from `DictationHistoryEntry`
/// rows already on disk; nothing is measured or sent anywhere new.
struct InsightsSettingsTab: View {
    @Query private var entries: [DictationHistoryEntry]

    private var insights: HistoryInsights {
        HistoryInsights.compute(from: entries)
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
            }
        }
        .formStyle(.grouped)
    }

    private func formatted(_ duration: TimeInterval) -> String {
        Duration.seconds(duration).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
    }
}
