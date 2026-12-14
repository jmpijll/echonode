import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Writes a meeting's Markdown beside its recording. Behind a seam so a test can
/// hold an export open and prove that a restarted meeting never publishes the
/// previous run's output.
nonisolated protocol MeetingNotesExporting: Sendable {
    func writeNew(_ text: String, beside source: URL) async throws -> URL
    func write(_ text: String, to destination: URL) async throws
}

nonisolated struct MeetingDocumentExporter: MeetingNotesExporting {
    func writeNew(_ text: String, beside source: URL) async throws -> URL {
        try await MeetingDocument.writeNew(text, beside: source)
    }

    func write(_ text: String, to destination: URL) async throws {
        try await MeetingDocument.write(text, to: destination)
    }
}

@MainActor @Observable final class MeetingNotesWindowController {
    let coordinator: MeetingNotesCoordinator
    private let history: HistoryStore
    private let exporter: any MeetingNotesExporting
    private var panel: NSPanel?
    private var entry: DictationHistoryEntry?
    private var runTask: Task<Void, Never>?
    /// Identifies the run that owns `runTask` and every value published below it,
    /// so cancelling or restarting a meeting never lands a prior run's output.
    private var runID: UUID?
    private(set) var source: URL?
    /// The Markdown file, tracked independently of the draft-note outcome: a
    /// failed note never means the transcript wasn't saved, and a failed export
    /// never hides behind a good note.
    private(set) var savedDestination: URL?
    private(set) var saveFailed = false
    /// Whether the Library entry currently holds the published document.
    private(set) var historySaved = false
    /// Why the last start was refused; `nil` when it was accepted.
    private(set) var failure: String?
    private(set) var isSaving = false
    var names: [String: String] = [:]
    var includeNotes = true

    init(
        coordinator: MeetingNotesCoordinator, history: HistoryStore,
        exporter: any MeetingNotesExporting = MeetingDocumentExporter()
    ) {
        self.coordinator = coordinator
        self.history = history
        self.exporter = exporter
    }

    func show() {
        let panel = panel ?? makePanel()
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        panel.makeKeyAndOrderFront(nil)
    }

    func chooseFile() {
        let picker = NSOpenPanel()
        picker.title = String(localized: "Choose an Audio or Video File")
        picker.allowedContentTypes = [.audio, .movie]
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        selectFile(url)
    }

    func selectFile(_ url: URL) {
        coordinator.reset()
        source = url
        runID = nil
        savedDestination = nil
        entry = nil
        names = [:]
        saveFailed = false
        historySaved = false
        failure = nil
    }

    func start() {
        guard let source else { return }
        guard coordinator.start(fileURL: source, includeNotes: includeNotes) else {
            failure = String(localized: "EchoNode is busy. Try again when it is ready.")
            return
        }
        let runID = UUID()
        self.runID = runID
        savedDestination = nil
        entry = nil
        names = [:]
        saveFailed = false
        historySaved = false
        failure = nil
        runTask = Task { await publish(runID: runID, beside: source) }
    }

    func waitUntilFinished() async {
        await runTask?.value
    }

    var document: String {
        guard let result = coordinator.result else { return "" }
        return MeetingDocument.render(lines: result.lines, notes: result.notes, names: names)
    }

    var speakers: [String] {
        Array(Set(coordinator.result?.lines.compactMap(\.speaker) ?? []))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The truthful state of the two independent outcomes, draft notes and the
    /// Markdown file, stated so neither one claims the other succeeded.
    var warning: String? {
        guard coordinator.result != nil else { return nil }
        return switch (coordinator.result?.notesFailed == true, saveFailed) {
        case (true, true):
            String(
                localized: "Draft notes could not be generated, and the Markdown file could not be saved. Copy the transcript below."
            )
        case (true, false):
            String(localized: "Draft notes could not be generated. The speaker transcript was saved.")
        case (false, true):
            String(localized: "The speaker transcript is ready, but the Markdown file could not be saved.")
        case (false, false):
            nil
        }
    }

    /// Publishes a finished run: speaker names, the Library entry and the first
    /// Markdown export. Only the run the window is still showing may publish.
    private func publish(runID: UUID, beside source: URL) async {
        await coordinator.waitUntilFinished()
        guard self.runID == runID, let result = coordinator.result else { return }
        for label in result.lines.compactMap(\.speaker) {
            names[label] = label
        }
        let text = document
        entry = history.record(text: text, rawText: text, targetAppBundleID: nil, duration: result.duration, engine: "meeting")
        historySaved = true
        do {
            let written = try await exporter.writeNew(text, beside: source)
            guard self.runID == runID else { return }
            savedDestination = written
            saveFailed = false
        } catch {
            guard self.runID == runID else { return }
            saveFailed = true
            Log.app.error("Could not save the meeting notes: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Writes the current document — including any speaker renames — and keeps
    /// the Library entry in step. Always useful once there is a result, even with
    /// no speakers: with no destination it is the only way to retry the export.
    func save() async {
        guard !isSaving, coordinator.result != nil, let runID else { return }
        isSaving = true
        defer { isSaving = false }
        let text = document
        let written: URL
        do {
            if let savedDestination {
                try await exporter.write(text, to: savedDestination)
                written = savedDestination
            } else if let source {
                written = try await exporter.writeNew(text, beside: source)
            } else {
                return
            }
        } catch {
            guard self.runID == runID else { return }
            saveFailed = true
            Log.app.error("Could not save the meeting notes: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard self.runID == runID else { return }
        savedDestination = written
        saveFailed = false
        if historySaved, let entry, entry.modelContext != nil, !entry.isDeleted {
            history.replaceText(of: entry, text: text, rawText: text, engine: "meeting")
        }
    }

    func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(document, forType: .string)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true
        )
        panel.title = String(localized: "Meeting Notes")
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(rootView: MeetingNotesView(controller: self))
        panel.center()
        self.panel = panel
        return panel
    }
}
