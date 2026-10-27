import SwiftUI

struct MeetingNotesView: View {
    @Bindable var controller: MeetingNotesWindowController

    private var running: Bool {
        controller.coordinator.isRunning
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Speaker count can be wrong. Notes are a draft; check them against the recording.")
                .font(.callout)
            HStack {
                Button("Choose File…") { controller.chooseFile() }.disabled(running)
                Text(controller.source?.lastPathComponent ?? String(localized: "No file selected"))
                    .lineLimit(1)
            }
            Toggle("Generate draft notes", isOn: $controller.includeNotes).disabled(running)
            HStack {
                Button("Start") { controller.start() }.disabled(running || controller.source == nil)
                if running {
                    Button("Cancel") { controller.coordinator.cancel() }
                    if let progress = controller.coordinator.progress {
                        ProgressView(value: progress).frame(width: 120)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                stageLabel
            }
            if let failure = controller.failure {
                Text(failure).foregroundStyle(.red)
            }
            if controller.coordinator.result?.notesFailed == true {
                Text("Draft notes could not be generated. The speaker transcript was saved.")
                    .foregroundStyle(.orange)
            }
            if controller.coordinator.result != nil {
                ForEach(controller.speakers, id: \.self) { speaker in
                    HStack {
                        Text(speaker)
                        TextField("Speaker name", text: Binding(
                            get: { controller.names[speaker, default: speaker] },
                            set: { controller.names[speaker] = $0 }
                        ))
                    }
                }
                HStack {
                    Button("Save Names") { controller.saveNames() }
                    Button("Copy") { controller.copy() }
                    if let destination = controller.destination {
                        Text(destination.lastPathComponent).lineLimit(1)
                    }
                }
                ScrollView { Text(controller.document).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            }
            Spacer(minLength: 0)
        }
        .padding()
        .frame(minWidth: 480, minHeight: 400)
    }

    @ViewBuilder private var stageLabel: some View {
        switch controller.coordinator.stage {
        case .idle: EmptyView()
        case .transcribing: Text("Transcribing…")
        case .releasingSpeechModel: Text("Releasing speech models…")
        case .diarizing: Text("Identifying speakers…")
        case .summarizing: Text("Writing draft notes…")
        case .completed: Text("Finished")
        case .cancelled: Text("Cancelled")
        case .failed:
            if controller.coordinator.error as? MeetingTranscriptionError == .incompleteTimings {
                Text("Some transcript content has no timing. Try another Speech Engine.")
            } else {
                Text("Meeting processing failed. Try again.")
            }
        }
    }
}
