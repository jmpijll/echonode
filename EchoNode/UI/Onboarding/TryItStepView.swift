import AppKit
import SwiftUI

/// The last step: dictate into a text field and watch it work. The dictation
/// pipeline runs for real (permissions, model, shortcut), but the final text
/// is handed to the field in-process through `InProcessTextSink` rather than
/// through Accessibility, which would route a request for our own window
/// through our own main run loop.
struct TryItStepView: View {
    let settings: SettingsStore
    let customShortcut: String?
    let phase: AppPhase
    /// The selected Speech Engine's model status, `nil` when it has none to track.
    let engineStatus: ModelStatus?
    /// `statusDescription` of the latest dictation outcome while it is recent.
    let lastOutcome: String?
    let microphone: PermissionStatus
    let accessibility: PermissionStatus
    let sink: InProcessTextSink
    /// Restarts the engine download after a failure (`ModelManager.prepare`).
    let retryEngine: () -> Void

    @State private var text = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: text.isEmpty ? "mic.fill" : "checkmark.circle.fill")
                .font(.system(size: 36, weight: .medium))
                .frame(height: 44)
                .foregroundStyle(text.isEmpty ? Color.accentColor : Color.green)
            Text("Try It")
                .font(.title2.bold())

            instruction(
                TryItInstruction(
                    fnKeyEnabled: settings.fnKeyEnabled, fnKeyMode: settings.fnKeyMode,
                    customShortcut: customShortcut, customShortcutMode: settings.keyboardShortcutMode
                )
            )
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 420)

            TextField("Your dictation appears here", text: $text, axis: .vertical)
                .lineLimit(3 ... 6)
                .textFieldStyle(.roundedBorder)
                .focused($fieldFocused)
                .onChange(of: fieldFocused) { _, focused in sink.setFieldFocused(focused) }
                .frame(maxWidth: 420)

            status
                .font(.callout)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420, minHeight: 20)

            if !(microphone.isGranted && accessibility.isGranted) {
                missingPermissions
            }
            if AppInfo.isAdHocSigned {
                adHocNote
            }
        }
        .background(WindowReader { sink.attach(window: $0) })
        .onAppear {
            fieldFocused = true
            sink.register { dictated in
                text = text.isEmpty || text.hasSuffix(" ") ? text + dictated : text + " " + dictated
            }
            // Dictation targets whichever app is frontmost; make that us.
            WindowActivation.activateNewestWindow()
        }
        .onDisappear { sink.unregister() }
    }

    @ViewBuilder
    private func instruction(_ instruction: TryItInstruction) -> some View {
        switch instruction {
        case let .hold(key):
            Text("Click in the box below, then hold \(key) and say something.")
        case let .pressTwice(key):
            Text("Click in the box below, press \(key), say something, then press \(key) again.")
        case .noShortcut:
            Text("You haven't chosen a shortcut yet — go back one step to pick one.")
        }
    }

    /// One line about what is happening right now, most specific first.
    @ViewBuilder
    private var status: some View {
        if !text.isEmpty {
            Label("It works — this is all it takes. Your text lands wherever you're typing.", systemImage: "checkmark")
                .foregroundStyle(.green)
        } else if phase != .idle {
            Text(phase.displayName)
                .foregroundStyle(.secondary)
        } else if case let .downloading(progress) = engineStatus {
            let percent = "\(Int(progress * 100))%"
            Text("The Speech Engine is still downloading (\(percent)) — dictation works once it's ready.")
                .foregroundStyle(.secondary)
        } else if case let .failed(message) = engineStatus {
            VStack(spacing: 6) {
                Text("The Speech Engine download failed: \(message)")
                    .foregroundStyle(.red)
                Button("Try Again", action: retryEngine)
            }
        } else if let lastOutcome {
            Text(lastOutcome)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var missingPermissions: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            GridRow {
                Text("Microphone")
                PermissionStatusBadge(status: microphone)
            }
            GridRow {
                Text("Accessibility")
                PermissionStatusBadge(status: accessibility)
            }
        }
        Text("You can grant missing permissions later — reopen this window any time from the menu bar via “Setup & Permissions…”.")
            .font(.callout)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 420)
    }

    private var adHocNote: some View {
        Text(
            """
            Building from source resets these permissions on every rebuild. If dictation \
            stops working after you rebuild, just run “Setup & Permissions…” again.
            """
        )
        .font(.callout)
        .multilineTextAlignment(.center)
        .foregroundStyle(.secondary)
        .frame(maxWidth: 420)
    }
}

/// Reports the `NSWindow` hosting a SwiftUI view once it has one.
private struct WindowReader: NSViewRepresentable {
    let onChange: (NSWindow?) -> Void

    func makeNSView(context _: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onChange(view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context _: Context) {
        DispatchQueue.main.async { onChange(view.window) }
    }
}
