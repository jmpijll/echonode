import os

/// Unified logging for the whole app — one `Logger` per subsystem area, never `print`.
///
/// Categories match the pipeline layers in docs/ARCHITECTURE.md so Console.app
/// filtering stays predictable as later milestones add code.
nonisolated enum Log {
    private static let subsystem = "com.jmpijll.EchoNode"

    /// App lifecycle, state machine, UI-level events.
    static let app = Logger(subsystem: subsystem, category: "app")
    /// Hotkeys, audio capture, VAD (M2).
    static let audio = Logger(subsystem: subsystem, category: "audio")
    /// Transcription engines and model management (M3).
    static let asr = Logger(subsystem: subsystem, category: "asr")
    /// Text insertion into other apps (M4).
    static let insertion = Logger(subsystem: subsystem, category: "insertion")
    /// Rule pipeline and Foundation Models enhancement (M5/M6).
    static let ai = Logger(subsystem: subsystem, category: "ai")
}
