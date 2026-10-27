import FoundationModels
import SwiftUI

/// Cleanup intensity and the standing instruction for the Foundation Models
/// polish step.
struct CleanupPolishSections: View {
    @Environment(AppDependencies.self) private var dependencies

    var body: some View {
        @Bindable var settings = dependencies.settings

        Section("Cleanup & Polish") {
            Picker("Cleanup intensity", selection: $settings.cleanupIntensity) {
                ForEach(CleanupIntensity.allCases, id: \.self) { level in
                    Text(level.displayName).tag(level)
                }
            }
            .settingsAnchor(.text, "Cleanup intensity")
            .pickerStyle(.segmented)
            Text(settings.cleanupIntensity.explanation)
                .font(.callout)
                .foregroundStyle(.secondary)
            availabilityStatus
            RecordedShortcutRow(title: "Undo cleanup shortcut", name: .undoCleanup, purpose: .undoCleanup)
                .settingsAnchor(.text, "Undo cleanup shortcut")
            Text(
                """
                After a dictation whose text was cleaned up, a button appears on the pill for a few seconds. \
                This shortcut does the same, and is only active while that button shows. The original wording \
                goes back in only if the field is untouched; otherwise it is copied to the clipboard.
                """
            )
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .settingsAnchor(.text, "Cleanup & Polish")

        Section("Standing Instruction") {
            // A single literal (a multi-line string, not concatenated)
            // so the String Catalog extracts it as one translatable unit.
            Text(
                """
                An always-on style preference applied to every AI polish, on top of tone and intensity — \
                e.g. \u{201C}Never use em dashes\u{201D} or \u{201C}Always write numbers as digits.\u{201D} \
                Leave blank for none.
                """
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            TextEditor(text: $settings.standingInstruction)
                .frame(minHeight: 60, maxHeight: 100)
                .font(.body)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(.separator, lineWidth: 1)
                )
        }
        .settingsAnchor(.text, "Standing Instruction")
    }

    @ViewBuilder
    private var availabilityStatus: some View {
        switch SystemLanguageModel.default.availability {
        case .available:
            Label("Apple Intelligence is ready", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.callout)
        case let .unavailable(reason):
            Label(unavailableMessage(reason), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
                .font(.callout)
        }
    }

    private func unavailableMessage(_ reason: SystemLanguageModel.Availability.UnavailableReason) -> String {
        switch reason {
        case .deviceNotEligible:
            String(localized: "This Mac doesn't support Apple Intelligence, so text is cleaned up without AI polish.")
        case .appleIntelligenceNotEnabled:
            String(localized: "Turn on Apple Intelligence in System Settings to enable AI polish.")
        case .modelNotReady:
            String(localized: "Apple Intelligence is still downloading — text is cleaned up without AI polish for now.")
        @unknown default:
            String(localized: "Apple Intelligence is unavailable right now, so text is cleaned up without AI polish.")
        }
    }
}
