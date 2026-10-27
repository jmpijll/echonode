import SwiftUI

/// A button the pill offers: what it says, and what it does. The undo offer,
/// the language suggestion, the silent-microphone warning and flashes with a
/// fix all use this, so they look and behave alike.
struct HUDPillAction {
    /// The short word on the capsule and link styles.
    let title: String
    /// The glyph the icon style rests on, so it has to be unmistakable.
    let symbol: String
    /// The full action name, shown as the tooltip and read by VoiceOver, so the
    /// icon-only style never depends on the glyph alone.
    let label: String
    let perform: () -> Void
}

extension HUDFlashAction {
    var title: String {
        switch self {
        case .openSystemSettings: String(localized: "Open System Settings")
        case .copyLastDictation: String(localized: "Copy")
        }
    }

    var symbol: String {
        switch self {
        case .openSystemSettings: "lock.shield"
        case .copyLastDictation: "doc.on.doc"
        }
    }

    var label: String {
        switch self {
        case .openSystemSettings: String(localized: "Open the Microphone privacy settings")
        case .copyLastDictation: String(localized: "Copy the last dictation to the clipboard")
        }
    }
}

/// The pill never becomes key, so SwiftUI draws `.borderedProminent` in its
/// inactive grey. This fills with the accent colour whatever the window state.
struct HUDProminentButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .background(Color.accentColor.opacity(configuration.isPressed ? 0.75 : 1), in: Capsule())
            .contentShape(Capsule())
    }
}

/// The pill's button in whichever of the three `HUDActionStyle`s is set.
struct HUDActionButton: View {
    let action: HUDPillAction
    let style: HUDActionStyle

    var body: some View {
        Group {
            switch style {
            case .capsule:
                Button(action: action.perform) {
                    Text(action.title).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(HUDProminentButtonStyle())
            case .link:
                Button(action: action.perform) {
                    HStack(spacing: 3) {
                        Text(action.title).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "chevron.right").imageScale(.small)
                    }
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            case .icon:
                Button(action: action.perform) {
                    Image(systemName: action.symbol)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: RecordingHUDMetrics.actionIconDiameter, height: RecordingHUDMetrics.actionIconDiameter)
                        .background(Color.accentColor, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .help(Text(action.label))
        .accessibilityLabel(Text(action.label))
        .accessibilityAddTraits(.isButton)
    }
}
