import SwiftUI

/// A plain, focusable text view — dictation and Command Mode insert into it
/// via the same Accessibility path used for any other app's text field, so
/// this needs no dedicated capture loop of its own.
struct ScratchpadView: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $settings.scratchpadText)
                .font(.body)
                .scrollContentBackground(.hidden)

            // TextEditor has no built-in placeholder — an empty
            // scratchpad otherwise looks like a bare, unexplained rectangle.
            if settings.scratchpadText.isEmpty {
                Text("Dictate here, or use Command Mode — just like any other text field.")
                    .font(.body)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 8)
                    .padding(.leading, 5)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .padding(8)
        .frame(minWidth: 320, minHeight: 240)
    }
}
