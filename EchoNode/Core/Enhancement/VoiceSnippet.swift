import SwiftData

/// A spoken cue that expands into a longer piece of stored text (e.g. "my
/// email" → the user's actual email address).
@Model
final class VoiceSnippet {
    var trigger: String
    var expansion: String

    init(trigger: String, expansion: String) {
        self.trigger = trigger
        self.expansion = expansion
    }
}
