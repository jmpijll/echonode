import SwiftUI

/// The "enroll your voice" flow (M51), presented as a sheet from Settings →
/// General → Advanced. A thin view over `VoiceEnrollmentRecorder`'s `state` — see
/// that type's own doc comment for why the recording logic lives there
/// instead of here.
struct VoiceEnrollmentSheet: View {
    @Environment(\.dismiss) private var dismiss
    let recorder: VoiceEnrollmentRecorder

    var body: some View {
        VStack(spacing: 16) {
            Text("Enroll Your Voice")
                .font(.title2.bold())

            switch recorder.state {
            case .idle:
                Text(
                    """
                    Speak naturally for a few seconds — read a sentence out loud, or just talk about your day. \
                    This stays entirely on this Mac.
                    """
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                Button("Start Recording") {
                    recorder.startRecording()
                }
                .buttonStyle(.borderedProminent)

            case let .recording(elapsed):
                Image(systemName: "mic.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.red)
                ProgressView(value: min(elapsed, VoiceEnrollmentRecorder.maximumDuration), total: VoiceEnrollmentRecorder.maximumDuration)
                    .frame(width: 200)
                Text("Keep talking…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button("Stop & Save") {
                    Task { await recorder.finishRecording() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!recorder.canStopManually)

            case .processing:
                ProgressView()
                Text("Saving…")
                    .font(.callout)
                    .foregroundStyle(.secondary)

            case .succeeded:
                Image(systemName: "checkmark.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.green)
                Text("Voice enrolled")
                    .font(.callout)
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(.borderedProminent)

            case let .failed(message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.red)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Try Again") {
                    recorder.cancel()
                }
                .buttonStyle(.borderedProminent)
            }

            if recorder.state != .succeeded {
                Button("Cancel") {
                    recorder.cancel()
                    dismiss()
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(32)
        .frame(width: 360, height: 280)
        .onDisappear { recorder.cancel() }
    }
}
