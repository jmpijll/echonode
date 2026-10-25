import SwiftUI

/// Everything that shapes the text after it is recognized: cleanup and AI
/// polish, the words EchoNode should know (vocabulary, dictionary, snippets),
/// and Command Mode with its Transforms. Each group is its own sections view
/// so a pane stays a flat list of sections.
struct TextSettingsTab: View {
    var body: some View {
        Form {
            CleanupPolishSections()
            VocabularySections()
            DictionarySections()
            CommandModeSections()
            TransformsSections()
        }
        .formStyle(.grouped)
    }
}
