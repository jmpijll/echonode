import os

/// Unified logging for the whole app — one `Logger` per subsystem area, never `print`.
///
/// Categories match the pipeline layers so Console.app filtering stays
/// predictable.
nonisolated enum Log {
    private static let subsystem = "com.jmpijll.EchoNode"

    /// App lifecycle, state machine, UI-level events.
    static let app = Logger(subsystem: subsystem, category: "app")
    /// Hotkeys, audio capture, VAD.
    static let audio = Logger(subsystem: subsystem, category: "audio")
    /// Transcription engines and model management.
    static let asr = Logger(subsystem: subsystem, category: "asr")
    /// Text insertion into other apps.
    static let insertion = Logger(subsystem: subsystem, category: "insertion")
    /// Rule pipeline and Foundation Models enhancement.
    static let ai = Logger(subsystem: subsystem, category: "ai")
}
