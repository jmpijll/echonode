#if DEBUG
    import Foundation
    import KeyboardShortcuts
    import SwiftData

    extension ScreenshotRun {
        /// The sample state the README screenshots show: a finished setup with the
        /// default engine ready, and a few days of believable dictation.
        enum Fixture {
            static func seedDefaults(_ defaults: UserDefaults) {
                typealias Keys = SettingsStore.Keys
                defaults.set(true, forKey: Keys.hasCompletedOnboarding)
                // Written explicitly: once any key exists, an unset engine reads as
                // an upgraded install and falls back to Parakeet.
                defaults.set(TranscriptionEngineKind.parakeetUltra.rawValue, forKey: Keys.transcriptionEngine)
                defaults.set("en", forKey: Keys.dictationLanguageCode)
                defaults.set(true, forKey: Keys.parakeetUltraModelReady)
                defaults.set(true, forKey: Keys.parakeetModelReady)
                // Left off: turning boosting on makes the Words pane download its model.
                defaults.set("Never use em dashes. Write numbers as digits.", forKey: Keys.standingInstruction)
                // The Fn key's event tap needs Accessibility, which the run never
                // starts, so the Dictation pane would show a warning. A recorded
                // shortcut works without it.
                defaults.set(false, forKey: Keys.fnKeyEnabled)
                defaults.set(CleanupIntensity.standard.rawValue, forKey: Keys.cleanupIntensity)
                // A first-ever Settings window opens its sidebar narrower than
                // its own minimum; this is the width a used install saves.
                defaults.set(
                    ["0.000000, 0.000000, 208.000000, 672.000000, NO, NO", "0.000000, 0.000000, 800.000000, 672.000000, NO, NO"],
                    forKey: "NSSplitView Subview Frames com_apple_SwiftUI_Settings_window, SidebarNavigationSplitView"
                )
            }

            /// Kept apart from `seedDefaults`: the shortcut library writes to the
            /// process's standard defaults, which only the screenshot run may touch.
            static func recordDictationShortcut() {
                KeyboardShortcuts.setShortcut(KeyboardShortcuts.Shortcut(.space, modifiers: [.option]), for: .dictation)
            }

            @MainActor static func seedStores(_ context: ModelContext) {
                seedHistory(HistoryStore(context: context), context: context)

                let vocabulary = VocabularyStore(context: context)
                vocabulary.add(text: "Kubernetes", aliasesText: "kubernetties, cooper nettys")
                vocabulary.add(text: "PostgreSQL", aliasesText: "post gress, postgres equal")
                vocabulary.add(text: "Grafana")
                vocabulary.add(text: "Okonkwo")

                let dictionary = DictionaryStore(context: context)
                dictionary.add(phrase: "e mail", correction: "email")
                dictionary.add(phrase: "cube control", correction: "kubectl")
                dictionary.learn(phrase: "gonna", correction: "going to")

                let snippets = SnippetStore(context: context)
                snippets.add(trigger: "sign off", expansion: "Kind regards,\nAlex Example")
                snippets.add(trigger: "standup link", expansion: "https://meet.example.com/standup")

                let transforms = TransformStore(context: context)
                transforms.add(name: "Make it concise", instruction: "Rewrite this to be as short as possible without losing any facts.")
                transforms.add(
                    name: "Fix spelling and grammar",
                    instruction: "Correct spelling and grammar only. Do not change the wording or tone."
                )
                transforms.add(name: "Friendly tone", instruction: "Rewrite this in a warm, friendly tone.")

                let categories = AppCategoryStore(context: context)
                categories.set(bundleID: "com.apple.mail", category: .email)
                categories.set(bundleID: "com.apple.MobileSMS", category: .personal)
                categories.set(bundleID: "com.apple.Notes", category: .work)
                categories.set(bundleID: "com.apple.dt.Xcode", category: .code)
                categories.set(bundleID: "com.apple.Terminal", category: .code)

                let overrides = AppOverrideStore(context: context)
                overrides.update(bundleID: "com.apple.Terminal") { $0.cleanupIntensity = CleanupIntensity.off.rawValue }
                overrides.update(bundleID: "com.apple.MobileSMS") {
                    $0.cleanupIntensity = CleanupIntensity.light.rawValue
                    $0.transcriptionEngine = TranscriptionEngineKind.parakeet.rawValue
                }
                overrides.update(bundleID: "com.apple.Safari") { appOverride in
                    overrides.updateURLOverride(on: appOverride, pattern: "mail.example.com") {
                        $0.cleanupIntensity = CleanupIntensity.aggressive.rawValue
                    }
                    overrides.updateURLOverride(on: appOverride, pattern: "bank.example.com") { $0.isDisabled = true }
                }
            }

            private struct Sample {
                let text: String
                let rawText: String
                let bundleID: String
                let minutesAgo: Double
                let seconds: Double
            }

            private static let samples: [Sample] = [
                Sample(
                    text: "Hi Priya, thanks for sending the report over. I'll read it "
                        + "this afternoon and send my comments before the standup tomorrow.",
                    rawText: "hi priya um thanks for sending the report over i'll read it "
                        + "this afternoon and uh send my comments before the standup tomorrow",
                    bundleID: "com.apple.mail", minutesAgo: 6, seconds: 9.4
                ),
                Sample(
                    text: "Remember to rotate the database credentials before Friday's release.",
                    rawText: "remember to uh rotate the database credentials before fridays release",
                    bundleID: "com.apple.Notes", minutesAgo: 41, seconds: 5.1
                ),
                Sample(
                    text: "Running late, be there in ten minutes!",
                    rawText: "running late be there in like ten minutes",
                    bundleID: "com.apple.MobileSMS", minutesAgo: 95, seconds: 3.2
                ),
                Sample(
                    text: "kubectl get pods --namespace staging",
                    rawText: "cube control get pods dash dash namespace staging",
                    bundleID: "com.apple.Terminal", minutesAgo: 180, seconds: 4.6
                ),
                Sample(
                    text: "The Grafana dashboard shows the PostgreSQL connection pool "
                        + "running out of free connections around nine o'clock every morning.",
                    rawText: "the grafana dashboard shows the post gress connection pool "
                        + "running out of um free connections around nine o'clock every morning",
                    bundleID: "com.apple.Notes", minutesAgo: 60 * 5, seconds: 11.8
                ),
                Sample(
                    text: "Dear Mr. Okonkwo, I'm writing to confirm our meeting on Thursday at two o'clock. Kind regards, Alex Example",
                    rawText: "dear mister okonkwo i'm writing to uh confirm our meeting on thursday at two o'clock sign off",
                    bundleID: "com.apple.mail", minutesAgo: 60 * 26, seconds: 12.9
                ),
                Sample(
                    text: "Let's move the retro to Wednesday so the whole team can join.",
                    rawText: "let's like move the retro to wednesday so the whole team can join",
                    bundleID: "com.apple.MobileSMS", minutesAgo: 60 * 27, seconds: 5.7
                ),
                Sample(
                    text: "Check whether the settings sidebar keeps its selection when the window is resized.",
                    rawText: "check whether the settings sidebar uh keeps its selection when the window is resized",
                    bundleID: "com.apple.dt.Xcode", minutesAgo: 60 * 30, seconds: 6.3
                ),
                Sample(
                    text: "Ideas for the offsite: a morning hike, a long lunch, and a short workshop on how we plan the next quarter.",
                    rawText: "ideas for the offsite um a morning hike a long lunch and uh a short workshop on how we plan the next quarter",
                    bundleID: "com.apple.Notes", minutesAgo: 60 * 52, seconds: 10.2
                ),
                Sample(
                    text: "Thanks again for the quick turnaround. The invoice is "
                        + "attached, and I'll follow up on Monday if anything is unclear.",
                    rawText: "thanks again for the quick turnaround the invoice is "
                        + "attached and i'll uh follow up on monday if anything is unclear",
                    bundleID: "com.apple.mail", minutesAgo: 60 * 55, seconds: 11.1
                ),
                Sample(
                    text: "Can you pick up milk on the way home?",
                    rawText: "can you pick up milk on the way home",
                    bundleID: "com.apple.MobileSMS", minutesAgo: 60 * 75, seconds: 2.9
                ),
                Sample(
                    text: "Draft the migration plan, then review it with the platform team before we schedule the cutover.",
                    rawText: "draft the um migration plan then review it with the platform team before we schedule the cutover",
                    bundleID: "com.apple.Notes", minutesAgo: 60 * 98, seconds: 8.4
                )
            ]

            /// Enough older dictations for the Library's Coach (20 in the last 30 days, some before that to compare).
            @MainActor static func seedMonthOfHistory(_ context: ModelContext) {
                let history = HistoryStore(context: context)
                let now = Date()
                for index in 0 ..< 40 {
                    let entry = history.record(
                        text: "Older dictation number \(index + 1), um, with a filler word or two.",
                        rawText: "older dictation number \(index + 1) um with a filler word or two",
                        targetAppBundleID: "com.apple.Notes", duration: 6 + Double(index % 5),
                        engine: TranscriptionEngineKind.parakeetUltra.rawValue
                    )
                    entry.timestamp = now.addingTimeInterval(-Double(index + 3) * 86400 * 1.4)
                }
                try? context.save()
            }

            /// Marks the newest dictations as having a kept recording, so the Library shows its
            /// play buttons. The files themselves do not exist; nothing here plays them.
            @MainActor static func attachKeptRecordingNames(_ context: ModelContext, count: Int = 6) {
                var descriptor = FetchDescriptor<DictationHistoryEntry>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
                descriptor.fetchLimit = count
                for entry in (try? context.fetch(descriptor)) ?? [] {
                    entry.audioFileName = "\(Int(entry.timestamp.timeIntervalSince1970))-\(UUID().uuidString).m4a"
                }
                try? context.save()
            }

            @MainActor private static func seedHistory(_ history: HistoryStore, context: ModelContext) {
                let now = Date()
                for sample in samples {
                    let entry = history.record(
                        text: sample.text, rawText: sample.rawText, targetAppBundleID: sample.bundleID,
                        duration: sample.seconds, engine: TranscriptionEngineKind.parakeetUltra.rawValue
                    )
                    entry.timestamp = now.addingTimeInterval(-sample.minutesAgo * 60)
                }
                try? context.save()
            }
        }
    }
#endif
