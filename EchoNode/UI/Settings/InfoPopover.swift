import SwiftUI

/// An ⓘ button that opens `text` in a popover, for explanations too long to sit
/// under a control.
struct InfoPopoverButton: View {
    let text: Text
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "info.circle")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .accessibilityLabel(Text("More information"))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            text
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 300, alignment: .leading)
                .padding(14)
        }
    }
}

/// A control's title followed by an ⓘ button that explains it.
struct InfoLabel: View {
    let title: LocalizedStringKey
    let note: Text

    init(_ title: LocalizedStringKey, _ note: Text) {
        self.title = title
        self.note = note
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            InfoPopoverButton(text: note)
        }
    }
}
