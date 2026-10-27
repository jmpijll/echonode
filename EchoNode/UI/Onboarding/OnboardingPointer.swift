import AppKit
import KeyboardShortcuts
import SwiftUI

/// Completion prevents reopening setup from scheduling a new pointer.
nonisolated enum OnboardingPointerPolicy {
    static func shouldShow(hasCompletedOnboarding: Bool) -> Bool {
        !hasCompletedOnboarding
    }
}

extension SettingsStore {
    var onboardingPointerPending: Bool {
        get { defaults.bool(forKey: Keys.onboardingPointerPending) }
        set { defaults.set(newValue, forKey: Keys.onboardingPointerPending) }
    }
}

/// Keeps the request pending if neither presentation could actually appear.
@MainActor enum OnboardingPointerPresentation {
    static func presentIfPending(
        isPending: Bool, showPopover: () -> Bool, showHUD: () -> Bool, markShown: () -> Void
    ) {
        guard isPending else { return }
        guard showPopover() || showHUD() else { return }
        markShown()
    }
}

/// Waits for the current capture or other operation to finish before presenting.
@MainActor final class OnboardingPointerRetry {
    private let appState: AppState
    private let isPending: () -> Bool
    private let present: () -> Void
    private var waiting = false
    private var observing = false

    init(appState: AppState, isPending: @escaping () -> Bool, present: @escaping () -> Void) {
        self.appState = appState
        self.isPending = isPending
        self.present = present
    }

    func attempt() {
        guard isPending() else { return }
        guard appState.phase == .idle else {
            waiting = true
            if !observing {
                observing = true
                appState.observePhase { [weak self] phase in
                    guard let self, phase == .idle, waiting else { return }
                    waiting = false
                    attempt()
                }
            }
            return
        }
        waiting = false
        present()
    }
}

/// Cleans up on menu tracking, timeout, or AppKit's own transient dismissal.
@MainActor final class OnboardingPointerDismissal: NSObject, NSPopoverDelegate {
    private let center: NotificationCenter
    private let close: () -> Void
    private let onClosed: () -> Void
    private var observer: NSObjectProtocol?
    private var cancelTimer: (() -> Void)?
    private var closed = false

    init(
        center: NotificationCenter = .default,
        schedule: (@escaping () -> Void) -> (() -> Void),
        close: @escaping () -> Void,
        onClosed: @escaping () -> Void = {}
    ) {
        self.center = center
        self.close = close
        self.onClosed = onClosed
        super.init()
        observer = center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        cancelTimer = schedule { [weak self] in self?.dismiss() }
    }

    func dismiss() {
        guard !closed else { return }
        close()
        cleanup()
    }

    func popoverDidClose(_: Notification) {
        cleanup()
    }

    private func cleanup() {
        guard !closed else { return }
        closed = true
        if let observer {
            center.removeObserver(observer)
        }
        observer = nil
        cancelTimer?()
        cancelTimer = nil
        onClosed()
    }
}

@MainActor enum OnboardingPointer {
    private static var popover: NSPopover?
    private static var dismissal: OnboardingPointerDismissal?
    private static var fallbackPanel: NSPanel?

    #if DEBUG
        static var windowForScreenshot: NSWindow? {
            popover?.contentViewController?.view.window
        }

        static var fallbackWindowForScreenshot: NSWindow? {
            fallbackPanel
        }

        static func showFallbackForScreenshot(shortcut: String) -> Bool {
            dismissal?.dismiss()
            return showHUD(shortcut: shortcut)
        }
    #endif

    static func presentPending(settings: SettingsStore, shortcut: String) {
        OnboardingPointerPresentation.presentIfPending(
            isPending: settings.onboardingPointerPending,
            showPopover: { showPopover(shortcut: shortcut) },
            showHUD: { showHUD(shortcut: shortcut) },
            markShown: { settings.onboardingPointerPending = false }
        )
    }

    static func shortcut(settings: SettingsStore) -> String {
        settings.fnKeyEnabled ? "Fn" : (KeyboardShortcuts.getShortcut(for: .dictation)?.description ?? "Fn")
    }

    @discardableResult
    static func show(shortcut: String) -> Bool {
        showPopover(shortcut: shortcut) || showHUD(shortcut: shortcut)
    }

    private static func showPopover(shortcut: String) -> Bool {
        guard let button = NSApp.windows.lazy.compactMap({ statusButton(in: $0.contentView) }).first,
              let window = button.window,
              !button.isHiddenOrHasHiddenAncestor,
              !button.visibleRect.isEmpty,
              anchorIsVisible(
                  windowVisible: window.isVisible,
                  frame: window.convertToScreen(button.convert(button.bounds, to: nil)),
                  screens: NSScreen.screens.map(\.frame)
              )
        else { return false }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: OnboardingPointerView(shortcut: shortcut))
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        guard popover.isShown, popover.contentViewController?.view.window?.isVisible == true else {
            popover.close()
            self.popover = nil
            return false
        }
        let dismissal = OnboardingPointerDismissal(schedule: { action in
            let work = DispatchWorkItem(block: action)
            DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
            return { work.cancel() }
        }, close: { [weak popover] in
            popover?.close()
        }, onClosed: { [weak popover] in
            if self.popover === popover {
                self.popover = nil
                self.dismissal = nil
            }
        })
        self.dismissal = dismissal
        popover.delegate = dismissal
        return true
    }

    static func anchorIsVisible(windowVisible: Bool, frame: CGRect, screens: [CGRect]) -> Bool {
        windowVisible && frame.width > 0 && frame.height > 0 && screens.contains { $0.intersects(frame) }
    }

    private static func showHUD(shortcut: String) -> Bool {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return false }
        let size = NSSize(width: 380, height: 90)
        let visible = screen.visibleFrame
        let panel = NSPanel(
            contentRect: NSRect(x: visible.midX - size.width / 2, y: visible.minY + 80, width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(
            rootView: OnboardingPointerFallbackView(shortcut: shortcut).frame(width: size.width, height: size.height)
        )
        panel.setContentSize(size)
        panel.orderFrontRegardless()
        guard anchorIsVisible(windowVisible: panel.isVisible, frame: panel.frame, screens: NSScreen.screens.map(\.frame)) else {
            panel.orderOut(nil)
            return false
        }
        fallbackPanel = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            panel.orderOut(nil)
            if fallbackPanel === panel {
                fallbackPanel = nil
            }
        }
        return true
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

private struct OnboardingPointerFallbackView: View {
    let shortcut: String

    var body: some View {
        VStack(spacing: 5) {
            Text("EchoNode lives in the menu bar").font(.headline)
            Text("Dictate with \(shortcut)").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
}
