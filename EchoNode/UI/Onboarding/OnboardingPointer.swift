import AppKit
import SwiftUI

/// The completion flag also ensures that reopening setup never repeats the pointer.
nonisolated enum OnboardingPointerPolicy {
    static func shouldShow(hasCompletedOnboarding: Bool) -> Bool {
        !hasCompletedOnboarding
    }
}

@MainActor enum OnboardingPointer {
    private static var popover: NSPopover?

    #if DEBUG
        static var windowForScreenshot: NSWindow? {
            popover?.contentViewController?.view.window
        }
    #endif

    static func show(shortcut: String) {
        guard let button = NSApp.windows.lazy
            .compactMap({ statusButton(in: $0.contentView) }).first else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: OnboardingPointerView(shortcut: shortcut))
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    private static func statusButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton {
            return button
        }
        return view.subviews.lazy.compactMap { statusButton(in: $0) }.first
    }
}

struct OnboardingPointerView: View {
    let shortcut: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("EchoNode lives up here")
                .font(.headline)
            Text("Dictate with \(shortcut)")
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 240, alignment: .leading)
    }
}
