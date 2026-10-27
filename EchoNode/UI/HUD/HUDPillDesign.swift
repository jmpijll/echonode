import Foundation

/// How a button in the pill is drawn. One design serves every offer and alert
/// (undo cleanup, language suggestion, silent microphone, flashes with an action).
nonisolated enum HUDActionStyle: String, CaseIterable {
    /// A filled accent capsule with the label in it, the macOS default-button look.
    case capsule
    /// Accent-coloured words with a chevron, no container.
    case link
    /// A round accent button with only a glyph; the words go to the tooltip and VoiceOver.
    case icon
}

/// Where the elapsed time sits in the recording pill, and how it reads.
nonisolated enum HUDTimerStyle: String, CaseIterable {
    /// "0:12" after the waveform, beside the cancel button.
    case trailingClock
    /// "0:12" in red next to the microphone, so it reads as part of "recording".
    case leadingClock
    /// "12 s" / "1 min 5 s" in a small badge after the waveform.
    case trailingBadgeWords
}

/// The two taste choices of the pill, in one place so a variant is one value.
nonisolated struct HUDDesign: Equatable {
    var action: HUDActionStyle
    var timer: HUDTimerStyle

    /// What ships.
    static let standard = HUDDesign(action: .icon, timer: .trailingBadgeWords)
}

/// The recording timer: hidden for the first seconds of a recording, then it
/// counts up.
nonisolated enum RecordingElapsed {
    /// Short dictations stay uncluttered; the timer is for long ones.
    static let threshold: TimeInterval = 10

    /// `nil` while the timer is not yet due (or the time is meaningless).
    static func text(elapsed: TimeInterval, style: HUDTimerStyle, locale: Locale = .current) -> String? {
        guard elapsed.isFinite, elapsed >= threshold else { return nil }
        let seconds = Int(elapsed)
        switch style {
        case .trailingClock, .leadingClock:
            return clock(seconds: seconds)
        case .trailingBadgeWords:
            return words(seconds: seconds, locale: locale)
        }
    }

    /// The system's own duration format, narrow where that reads clearly ("48s",
    /// "1m 6s") and abbreviated in Dutch, whose narrow minutes are a bare "m" that
    /// reads as metres ("1 min, 6 sec").
    static func words(seconds: Int, locale: Locale) -> String {
        let width: Duration.UnitsFormatStyle.UnitWidth = locale.language.languageCode?.identifier == "nl" ? .abbreviated : .narrow
        let style = Duration.UnitsFormatStyle(allowedUnits: [.hours, .minutes, .seconds], width: width, zeroValueUnits: .hide)
        return Duration.seconds(seconds).formatted(style.locale(locale))
    }

    /// "0:12", "1:05", "1:02:03".
    static func clock(seconds: Int) -> String {
        let hours = seconds / 3600, minutes = seconds % 3600 / 60, rest = seconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%d:%02d", minutes, rest)
    }

    /// The spoken form, for the accessibility label ("Recording time 1 minute 5 seconds").
    static func spoken(elapsed: TimeInterval) -> String {
        Duration.seconds(Int(max(0, elapsed))).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide, zeroValueUnits: .hide))
    }
}
