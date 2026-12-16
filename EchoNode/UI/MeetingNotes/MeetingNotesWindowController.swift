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
    /// Every in-flight publication task started by this window, pruned as each
    /// task finishes so long-lived windows never retain completed tasks.
    /// `waitUntilFinished()` awaits every remaining task so a caller never has
    /// to poll for a replaced run's late export.
    private var publicationTasks: [UUID: Task<Void, Never>] = [:]
    #if DEBUG
        var activePublicationTaskCount: Int {
            publicationTasks.count
        }
    #endif
    /// Identifies the run that owns `publicationTasks` and every value published
    /// below it, so cancelling or restarting a meeting never lands a prior run's
    /// output.
    private var runID: UUID?
    private(set) var source: URL?
    /// The Markdown file, tracked independently of the draft-note outcome: a
    /// failed note never means the transcript wasn't saved, and a failed export
    /// never hides behind a good note.
    private(set) var savedDestination: URL?
    private(set) var saveFailed = false
    /// Whether saving this meeting's entry to History failed, tracked
    /// independently of the Markdown export and draft-notes outcome.
    private(set) var historySaveFailed = false
    /// The run whose Markdown write is in flight. Scoped to that run, so a
    /// previous run's pending write can never disable the current controls.
    private(set) var savingRunID: UUID?
    /// Why the last start or save was refused; `nil` once one is accepted.
    private(set) var failure: String?
    var names: [String: String] = [:]
    var includeNotes = true

    /// True only while *this* window's run is writing.
    var isSaving: Bool {
        runID != nil && savingRunID == runID
    }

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
        savingRunID = nil
        savedDestination = nil
        entry = nil
        names = [:]
        saveFailed = false
        historySaveFailed = false
        failure = nil
    }

    func start() {
        guard let source else { return }
        guard coordinator.start(fileURL: source, includeNotes: includeNotes) else {
            failure = coordinator.isRestartingToUpdate
                ? String(
                    localized:
                    "EchoNode is restarting to install an update. If it doesn\u{2019}t restart, quit and reopen EchoNode."
                )
                : String(localized: "EchoNode is busy. Try again when it is ready.")
            return
        }
        let runID = UUID()
        self.runID = runID
        savedDestination = nil
        entry = nil
        names = [:]
        saveFailed = false
        historySaveFailed = false
        failure = nil
        let taskID = UUID()
        let coordinator = coordinator
        coordinator.beginPublication()
        let task = Task { [weak self] in
            defer {
                self?.publicationTasks[taskID] = nil
                coordinator.endPublication()
            }
            await self?.publish(runID: runID, beside: source)
        }
        publicationTasks[taskID] = task
    }

    /// Awaits every publication this window has started, including a cancelled or
    /// replaced run's late export, until none remain active.
    func waitUntilFinished() async {
        while !publicationTasks.isEmpty {
            let pending = Array(publicationTasks.values)
            for task in pending {
                await task.value
            }
        }
    }

    var document: String {
        guard let result = coordinator.result else { return "" }
        return MeetingDocument.render(lines: result.lines, notes: result.notes, names: names)
    }

    var speakers: [String] {
        Array(Set(coordinator.result?.lines.compactMap(\.speaker) ?? []))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The truthful state of draft notes, the Markdown file, and the History
    /// entry, stated so none claims another succeeded.
    var warning: String? {
        guard let result = coordinator.result else { return nil }
        let baseWarning: String? = if result.notesFailed, saveFailed {
            String(
                localized: "Draft notes could not be generated, and the Markdown file could not be saved. Copy the transcript below."
            )
        } else if result.notesFailed {
            // "Saved" is only claimed once the file really exists; while the
            // export is still in flight the transcript is merely ready.
            if savedDestination == nil {
                String(localized: "Draft notes could not be generated. The speaker transcript is ready below.")
            } else {
                String(localized: "Draft notes could not be generated. The speaker transcript was saved.")
            }
        } else if saveFailed {
            String(localized: "The speaker transcript is ready, but the Markdown file could not be saved.")
        } else {
            nil
        }
        guard historySaveFailed else { return baseWarning }
        if let baseWarning {
            return String(localized: "\(baseWarning) The meeting transcript could not be saved to History.")
        }
        return String(localized: "The meeting transcript could not be saved to History.")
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
        let recorded = history.record(
            text: text, rawText: text, targetAppBundleID: nil, duration: result.duration, engine: InsightsEntry.meetingEngine
        )
        if history.lastSaveSucceeded {
            entry = recorded
            historySaveFailed = false
        } else {
            entry = nil
            historySaveFailed = true
            Log.app.error("Could not save the meeting notes to History")
        }
        await export(text, for: runID, beside: source)
    }

    /// The one place the Markdown file is written — the automatic export and
    /// every manual save both come through here. A write already in flight for
    /// this run is never joined by a second one: that would create a duplicate
    /// sibling, or overwrite the fresh file with an older snapshot.
    private func export(_ text: String, for runID: UUID, beside source: URL) async {
        guard self.runID == runID, savingRunID != runID else { return }
        savingRunID = runID
        defer {
            if savingRunID == runID {
                savingRunID = nil
            }
        }
        do {
            let written: URL
            if let savedDestination {
                try await exporter.write(text, to: savedDestination)
                written = savedDestination
            } else {
                written = try await exporter.writeNew(text, beside: source)
            }
            guard self.runID == runID else { return }
            savedDestination = written
            saveFailed = false
        } catch {
            guard self.runID == runID else { return }
            saveFailed = true
            Log.app.error("Could not save the meeting notes: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Saves the current document — including speaker renames — and keeps the
    /// Library entry in step. Always useful once there is a result, even with no
    /// speakers: with no destination it is the only way to retry the export.
    func save() async {
        guard coordinator.result != nil, let source, let runID else { return }
        // The automatic export (or an earlier click) is still writing this run;
        // it publishes the destination, so this click is not a second write.
        guard !isSaving else { return }
        guard !coordinator.isRestartingToUpdate else {
            failure = String(
                localized: """
                EchoNode is restarting to install an update, so saving has to wait. Copy the notes if you need them. \
                If it doesn\u{2019}t restart, quit and reopen EchoNode.
                """
            )
            return
        }
        // A save needs a result, so the start was accepted: any message here is an
        // earlier save refusal, and it no longer applies.
        failure = nil
        // Until the Markdown file and the History entry are written, the app must
        // not restart for an update.
        coordinator.beginPublication()
        defer { coordinator.endPublication() }
        let text = document
        await export(text, for: runID, beside: source)
        guard self.runID == runID, !saveFailed else { return }
        if let entry, entry.modelContext != nil, !entry.isDeleted {
            history.replaceText(of: entry, text: text, rawText: text, engine: InsightsEntry.meetingEngine)
            historySaveFailed = !history.lastSaveSucceeded
            if historySaveFailed {
                Log.app.error("Could not update the meeting notes in History")
            }
        } else if historySaveFailed, let result = coordinator.result {
            let recorded = history.record(
                text: text, rawText: text, targetAppBundleID: nil, duration: result.duration, engine: InsightsEntry.meetingEngine
            )
            if history.lastSaveSucceeded {
                entry = recorded
                historySaveFailed = false
            } else {
                Log.app.error("Could not save the meeting notes to History")
            }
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
