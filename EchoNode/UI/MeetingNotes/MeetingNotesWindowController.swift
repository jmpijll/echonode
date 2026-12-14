import AppKit
import Foundation
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class MeetingNotesWindowController {
    let coordinator: MeetingNotesCoordinator
    private let history: HistoryStore
    private var panel: NSPanel?
    private var entry: DictationHistoryEntry?
    private var runTask: Task<Void, Never>?
    private(set) var source: URL?
    private(set) var destination: URL?
    private(set) var failure: String?
    var names: [String: String] = [:]
    var includeNotes = true

    init(coordinator: MeetingNotesCoordinator, history: HistoryStore) {
        self.coordinator = coordinator
        self.history = history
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
        destination = nil
        entry = nil
        names = [:]
        failure = nil
    }

    func start() {
        guard let source else { return }
        guard coordinator.start(fileURL: source, includeNotes: includeNotes) else {
            failure = String(localized: "EchoNode is busy. Try again when it is ready.")
            return
        }
        destination = nil
        entry = nil
        names = [:]
        failure = nil
        runTask = Task {
            await coordinator.waitUntilFinished()
            guard let result = coordinator.result else { return }
            for label in result.lines.compactMap(\.speaker) {
                names[label] = label
            }
            let text = document
            entry = history.record(text: text, rawText: text, targetAppBundleID: nil, duration: result.duration, engine: "meeting")
            do {
                destination = try MeetingDocument.writeNew(text, beside: source)
            } catch {
                failure = String(localized: "Could not save the meeting notes beside the file.")
            }
        }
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

    func saveNames() {
        guard coordinator.result != nil else { return }
        let text = document
        do {
            if let destination {
                try text.write(to: destination, atomically: true, encoding: .utf8)
            } else if let source {
                destination = try MeetingDocument.writeNew(text, beside: source)
            }
            failure = nil
        } catch {
            failure = String(localized: "Could not save the meeting notes beside the file.")
            return
        }
        if let entry, entry.modelContext != nil, !entry.isDeleted {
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
