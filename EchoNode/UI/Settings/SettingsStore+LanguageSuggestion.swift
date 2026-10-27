import Foundation

extension SettingsStore {
    var lastLanguageSuggestionDates: [String: Date] {
        languageSuggestionDates.mapValues { Date(timeIntervalSince1970: $0) }
    }

    func recordLanguageSuggestion(for languageCode: String, at date: Date) {
        languageSuggestionDates[languageCode] = date.timeIntervalSince1970
    }
}
