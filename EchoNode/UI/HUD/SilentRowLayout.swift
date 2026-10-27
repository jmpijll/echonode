import Foundation

/// Fits the whole silent-microphone row (glyphs, message, button, elapsed badge, cancel
/// slot) into the width the screen allows, so the pill can never run off it.
///
/// What gives way, in order, until the row fits: the device name (down to a few
/// characters), then the elapsed badge (first in its compact "19:59" form, then
/// not at all), and only then the message text itself. The button and the cancel
/// slot are never dropped.
nonisolated enum SilentRowLayout {
    /// What the row will show.
    struct Plan: Equatable {
        let message: String
        /// `nil` when the badge is hidden, or was never due.
        let timer: HUDTimerStyle?
        let timerText: String?
    }

    /// Widths of the parts that are not text, in points (SF Symbols at the callout size,
    /// the round button, the HStack spacing), measured from the drawn pill.
    static let padding: CGFloat = 28
    static let spacing: CGFloat = 8
    static let microphoneGlyph: CGFloat = 12
    static let warningGlyph: CGFloat = 16
    static let commandGlyph: CGFloat = 16
    static let cancelSlot: CGFloat = 18
    static let badgePadding: CGFloat = 16
    /// The shortest device name worth showing ("Al…ro").
    static let shortestName = 5

    /// Extra room for font rendering and rounding the measurements do not capture.
    static let safetyPad: CGFloat = 8

    /// What a row consists of.
    struct Row {
        let message: String
        /// The badge text, if any; drawn in a capsule when `timerStyle` is `.trailingBadgeWords`.
        let timerText: String?
        let timerStyle: HUDTimerStyle?
        let mode: HUDMode
        /// Command Mode's label next to its glyph, in the language it is drawn in.
        let commandLabel: String
    }

    /// Width of `row`, with `measure` giving text widths. Every text width is rounded
    /// up to whole points and `safetyPad` is added, so this can only over-estimate.
    static func width(of row: Row, measure: (String) -> CGFloat) -> CGFloat {
        func text(_ string: String) -> CGFloat {
            measure(string).rounded(.up)
        }
        // Children of the pill's HStack: the glyph(s), the row, the badge, the cancel slot.
        let leading = row.mode == .command ? commandGlyph + spacing + text(row.commandLabel) : microphoneGlyph
        var total = padding + leading + spacing
        // The row: warning glyph, message, flexible gap, button.
        total += warningGlyph + spacing + text(row.message) + spacing + spacing + spacing + RecordingHUDMetrics.actionIconDiameter
        if let timerText = row.timerText {
            total += spacing + text(timerText) + (row.timerStyle == .trailingBadgeWords ? badgePadding : 0)
        }
        return total + spacing + cancelSlot + safetyPad
    }

    /// The width the pill may have on a screen `screenWidth` points wide.
    static func availableWidth(screenWidth: CGFloat) -> CGFloat {
        min(RecordingHUDMetrics.maximumWidth, screenWidth - RecordingHUDMetrics.screenMargin)
    }

    /// What the row is drawn for.
    struct Context {
        let mode: HUDMode
        let elapsed: TimeInterval
        let timerStyle: HUDTimerStyle
        let screenWidth: CGFloat
        var locale: Locale = .current
        var commandLabel = String(localized: "Command")
    }

    static func plan(deviceName: String?, context: Context, measure: (String) -> CGFloat) -> Plan {
        let (mode, elapsed, timerStyle, locale) = (context.mode, context.elapsed, context.timerStyle, context.locale)
        let available = availableWidth(screenWidth: context.screenWidth)
        func measured(_ text: String) -> CGFloat {
            measure(text).rounded(.up)
        }
        // Badge forms, richest first; a style that is already compact has no shorter form.
        var forms: [(style: HUDTimerStyle?, text: String?)] = []
        if let text = RecordingElapsed.text(elapsed: elapsed, style: timerStyle, locale: locale) {
            forms.append((timerStyle, text))
            if timerStyle == .trailingBadgeWords, let compact = RecordingElapsed.text(elapsed: elapsed, style: .trailingClock) {
                forms.append((.trailingClock, compact))
            }
        }
        forms.append((nil, nil))

        for form in forms {
            let reserved = width(
                of: Row(message: "", timerText: form.text, timerStyle: form.style, mode: mode, commandLabel: context.commandLabel),
                measure: measured
            )
            let message = SilentInputWarning.message(
                deviceName: deviceName, fittingWidth: available - reserved, measure: measured, shortestName: shortestName
            )
            if measured(message) + reserved <= available {
                return Plan(message: message, timer: form.style, timerText: form.text)
            }
        }
        // Nothing but the message itself can give: cut its text.
        let reserved = width(
            of: Row(message: "", timerText: nil, timerStyle: nil, mode: mode, commandLabel: context.commandLabel), measure: measured
        )
        let shortest = SilentInputWarning.message(
            deviceName: deviceName, fittingWidth: 0, measure: measured, shortestName: 2
        )
        return Plan(message: tailTruncated(shortest, to: available - reserved, measure: measured), timer: nil, timerText: nil)
    }

    /// `text` cut at the end, with "…", to the widest that fits `maxWidth`.
    static func tailTruncated(_ text: String, to maxWidth: CGFloat, measure: (String) -> CGFloat) -> String {
        guard measure(text) > maxWidth else { return text }
        var low = 0, high = text.count - 1, best = "…"
        while low <= high {
            let middle = (low + high) / 2
            let candidate = String(text.prefix(middle)) + "…"
            if measure(candidate) <= maxWidth {
                best = candidate
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return best
    }
}
