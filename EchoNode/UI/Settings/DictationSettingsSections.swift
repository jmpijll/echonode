import Foundation
import SwiftUI

/// Pure selection and summary logic for the Settings → Dictation
/// "Languages you speak" control.
nonisolated enum SpokenLanguagesSelection {
    /// Codes shown in the editor, with the user's system language and common
    /// languages first, followed by the rest of `DictationLanguage.selectable`.
    static func orderedCodes(systemCode: String?) -> [String] {
        OnboardingLanguages.all(
            systemCode: systemCode,
            available: DictationLanguage.selectable.compactMap(\.isoCode)
        )
    }

    /// Unique supported codes from `current`, ordered according to `orderedCodes`.
    /// Unsupported codes and duplicates are removed so the editor, summary, and
    /// last-language guard operate strictly on selectable languages. Returns `nil`
    /// when `current` is `nil` ("All languages").
    static func normalized(_ current: [String]?, orderedCodes: [String]) -> [String]? {
        guard let current else { return nil }
        let supported = Set(orderedCodes)
        var seen = Set<String>()
        let uniqueSupported = current
            .map { $0.lowercased() }
            .filter { supported.contains($0) && seen.insert($0).inserted }
        let order = Dictionary(uniqueKeysWithValues: orderedCodes.enumerated().map { ($1, $0) })
        return uniqueSupported.sorted { (order[$0] ?? .max) < (order[$1] ?? .max) }
    }

    /// Toggles `code` inside `current`. Bases selection on unique supported
    /// codes so duplicates or unsupported saved codes can never bypass the
    /// last-language guard (turn off "Suggest switching language" to disable
    /// suggestions altogether).
    static func toggling(_ code: String, in current: [String]?, orderedCodes: [String]) -> [String] {
        let normalizedCode = code.lowercased()
        guard Set(orderedCodes).contains(normalizedCode) else {
            return normalized(current, orderedCodes: orderedCodes) ?? []
        }
        guard var codes = normalized(current, orderedCodes: orderedCodes) else {
            return [normalizedCode]
        }
        if codes.contains(normalizedCode) {
            guard codes.count > 1 else { return codes }
            codes.removeAll { $0 == normalizedCode }
        } else {
            codes.append(normalizedCode)
        }
        let order = Dictionary(uniqueKeysWithValues: orderedCodes.enumerated().map { ($1, $0) })
        return codes.sorted { (order[$0] ?? .max) < (order[$1] ?? .max) }
    }

    /// Whether `code` can currently be deselected without leaving zero supported languages.
    static func canDeselect(_ code: String, in current: [String]?, orderedCodes: [String]) -> Bool {
        let normalizedCode = code.lowercased()
        guard let active = normalized(current, orderedCodes: orderedCodes),
              active.contains(normalizedCode)
        else { return true }
        return active.count > 1
    }

    /// Compact summary shown on the Settings row.
    static func summary(
        for codes: [String]?,
        orderedCodes: [String] = orderedCodes(systemCode: nil),
        displayName: (String) -> String = { DictationLanguage(isoCode: $0).displayName }
    ) -> String {
        guard let active = normalized(codes, orderedCodes: orderedCodes) else {
            return String(localized: "All languages")
        }
        guard !active.isEmpty else {
            return String(localized: "No languages selected")
        }
        let names = active.map(displayName)
        if names.count <= 3 {
            return names.joined(separator: ", ")
        }
        let visible = names.prefix(2).joined(separator: ", ")
        let remaining = "\(names.count - 2)"
        return String(localized: "\(visible), +\(remaining) more")
    }
}

/// The dictation language and the offer to switch it.
struct LanguageSections: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings
        let suggestNote = Text(
            """
            When a dictation is clearly in another language, the pill offers a one-click switch after it \
            has been inserted. Only for dictations of five words or more, at most once per language per \
            day, and only for languages the current Speech Engine can transcribe. What was typed stays as \
            it is.
            """
        )

        Section {
            Picker("Language", selection: $settings.dictationLanguage) {
                ForEach(DictationLanguage.selectable) { language in
                    Text(language.displayName).tag(language)
                }
            }
            .settingsAnchor(.dictation, "Language")
            Text(settings.transcriptionEngine.languageAdvice(for: settings.dictationLanguage))
                .font(.callout)
                .foregroundStyle(.secondary)
            Toggle(isOn: $settings.languageSuggestionEnabled) {
                InfoLabel("Suggest switching language", suggestNote)
            }
            .settingsAnchor(.dictation, "Suggest switching language")
            SpokenLanguagesRow(spokenLanguageCodes: $settings.spokenLanguageCodes)
                .disabled(!settings.languageSuggestionEnabled)
                .settingsAnchor(.dictation, "Languages you speak")
        }
    }
}

private struct SpokenLanguagesRow: View {
    @Binding var spokenLanguageCodes: [String]?
    @State private var isEditing = false

    private var systemCode: String? {
        Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier).language.languageCode?.identifier
    }

    private var orderedCodes: [String] {
        SpokenLanguagesSelection.orderedCodes(systemCode: systemCode)
    }

    var body: some View {
        LabeledContent("Languages you speak") {
            HStack(spacing: 8) {
                Text(SpokenLanguagesSelection.summary(for: spokenLanguageCodes, orderedCodes: orderedCodes))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Button("Edit…") {
                    isEditing = true
                }
                .accessibilityLabel(Text("Edit languages you speak"))
                .popover(isPresented: $isEditing, arrowEdge: .trailing) {
                    popoverContent
                }
            }
        }
    }

    private var popoverContent: some View {
        let activeCodes = SpokenLanguagesSelection.normalized(spokenLanguageCodes, orderedCodes: orderedCodes)
        return VStack(alignment: .leading, spacing: 10) {
            Text("EchoNode only suggests switching to languages you select here.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(orderedCodes, id: \.self) { code in
                        let isSelected = activeCodes?.contains(code) == true
                        let canDeselect = SpokenLanguagesSelection.canDeselect(
                            code,
                            in: spokenLanguageCodes,
                            orderedCodes: orderedCodes
                        )
                        Toggle(
                            DictationLanguage(isoCode: code).displayName,
                            isOn: Binding(
                                get: { isSelected },
                                set: { _ in
                                    spokenLanguageCodes = SpokenLanguagesSelection.toggling(
                                        code,
                                        in: spokenLanguageCodes,
                                        orderedCodes: orderedCodes
                                    )
                                }
                            )
                        )
                        .disabled(isSelected && !canDeselect)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }
            .frame(height: 220)

            Divider()

            HStack {
                Button("All languages") {
                    spokenLanguageCodes = nil
                }
                .disabled(spokenLanguageCodes == nil)
                Spacer()
                Button("Done") {
                    isEditing = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 280)
    }
}

/// Recognition of quiet speech.
struct WhisperSection: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings
        let note = Text(
            """
            Detects quiet or whispered speech that would otherwise be missed entirely. Turn this on before \
            dictating quietly in a shared space — leaving it on all the time may pick up more background \
            noise as speech.
            """
        )

        Section {
            Toggle(isOn: $settings.whisperModeEnabled) {
                InfoLabel("Recognize whispered speech", note)
            }
            .settingsAnchor(.dictation, "Recognize whispered speech")
        }
    }
}
