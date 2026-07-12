import SwiftUI

/// A plain, focusable text view — dictation and Command Mode insert into it
/// via the same Accessibility path used for any other app's text field, so
/// this needs no dedicated capture loop of its own (M8).
struct ScratchpadView: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        TextEditor(text: $settings.scratchpadText)
            .font(.body)
            .scrollContentBackground(.hidden)
            .padding(8)
            .frame(minWidth: 320, minHeight: 240)
    }
}
