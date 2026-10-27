import AppKit
import SwiftUI

/// Owns the floating recording pill's window.
///
/// The panel is a borderless, non-activating `NSPanel` so it can never steal
/// *keyboard* focus from the app being dictated into — that would redirect
/// the inserted text. `.nonactivatingPanel` means it can still accept mouse
/// events (needed so the user can drag it, below) without ever becoming key
/// or activating the app, so dragging is safe with respect to insertion
/// targeting. It joins every Space (including full-screen apps) and floats
/// at status-bar level, by default near the bottom of the active screen.
///
/// The pill decides its own size from what it says; the panel follows it
/// (`RecordingHUDView.onSizeChange`) and stays centred on the same point.
@MainActor final class HUDPanelController: NSObject, NSWindowDelegate {
    private let appState: AppState
    private let audio: AudioCaptureService
    private let settings: SettingsStore
    private let design: HUDDesign
    private var panel: DraggableHUDPanel?
    private var announcer: HUDAnnouncer?
    private lazy var flashPresenter = HUDFlashPresenter(
        appState: appState,
        present: { [weak self] in self?.showPanel() },
        dismiss: { [weak self] in self?.panel?.orderOut(nil) }
    )

    /// Right-click menu actions; wired by `AppDependencies`, which owns the
    /// windows they open.
    var onOpenSettings: (() -> Void)?
    var onOpenHistory: (() -> Void)?
    var onOpenMicrophoneSettings: (() -> Void)?
    /// The Privacy pane where microphone access is granted.
    var onOpenSystemMicrophoneSettings: (() -> Void)?
    /// The text of the most recent dictation, for the Copy button.
    var lastDictationText: (() -> String?)?
    /// Called whenever something other than the undo offer shows, replaces or
    /// hides the panel, so the offer can end with it.
    var onTakeover: (() -> Void)?

    init(appState: AppState, audio: AudioCaptureService, settings: SettingsStore, design: HUDDesign = .standard) {
        self.appState = appState
        self.audio = audio
        self.settings = settings
        self.design = design
        super.init()
        announcer = HUDAnnouncer(content: { [appState, audio] in
            HUDPillContent.resolve(HUDPillContent.Inputs(
                phase: appState.phase, mode: appState.hudMode, cancelConfirmationPending: appState.cancelConfirmationPending,
                hasLiveTranscript: !appState.liveTranscript.isEmpty, inputIsSilent: audio.inputIsSilent,
                inputDeviceName: audio.inputDeviceName, flaggedLowConfidence: appState.lastInsertionFlaggedLowConfidence,
                flash: appState.hudFlash, undoOffered: appState.requestCleanupUndo != nil,
                suggestedLanguageName: appState.languageSuggestion?.languageName
            ))
        })
    }

    func show() {
        onTakeover?()
        flashPresenter.cancel()
        showPanel()
    }

    /// Briefly shows an outcome message ("No speech detected") while idle,
    /// then hides again. A recording that starts meanwhile takes the panel
    /// over via `show`. `after` runs once the message has gone — the pill's
    /// next content waits behind what just happened to the text.
    func flash(_ flash: HUDFlash, then after: (() -> Void)? = nil) {
        onTakeover?()
        flashPresenter.flash(flash, then: after)
    }

    /// The low-confidence review state — its own size call (not another
    /// `expanded` case) since the review content (highlighted text + two
    /// buttons) needs meaningfully more room than either existing size.
    /// Still the same non-activating panel as every other HUD state — see
    /// this type's own doc comment on why that matters, and
    /// `DictationCoordinator.awaitLowConfidenceReview`'s doc comment for
    /// what specifically depends on it never stealing key focus here.
    func showReview() {
        onTakeover?()
        flashPresenter.cancel()
        showPanel()
    }

    /// Shows the pill with its "Undo cleanup" button; the caller owns how long
    /// it stays up (`CleanupUndoOffer`).
    func showUndoOffer() {
        flashPresenter.cancel()
        showPanel()
    }

    /// Shows the pill with its "Dictate in German?" offer; the
    /// caller owns how long it stays up (`LanguageSuggestionOffer`).
    func showLanguageSuggestion() {
        flashPresenter.cancel()
        showPanel()
    }

    func hide() {
        onTakeover?()
        flashPresenter.cancel()
        panel?.orderOut(nil)
    }

    private func showPanel() {
        let panel = panel ?? makePanel()
        panel.orderFrontRegardless()
    }

    /// The pill drew itself at a new size (a longer message, the timer
    /// appearing); the panel grows or shrinks around the same centre.
    private func pillResized(to size: CGSize) {
        let size = size.roundedUp
        guard let panel, panel.isVisible, size.width > 0, size.height > 0, panel.frame.size != size else { return }
        position(panel, size: size)
    }

    private func perform(_ action: HUDFlashAction) {
        switch action {
        case .openSystemSettings:
            onOpenSystemMicrophoneSettings?()
        case .copyLastDictation:
            guard let text = lastDictationText?() else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            flash(.copiedToClipboard)
        }
    }

    private func makePanel() -> DraggableHUDPanel {
        let panel = DraggableHUDPanel(
            contentRect: NSRect(origin: .zero, size: CGSize(width: RecordingHUDMetrics.minimumWidth, height: RecordingHUDMetrics.height)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the pill draws its own material edge
        // Draggable (post-1.0 roadmap item) — needs real mouse events, so
        // this can no longer ignore them the way it did pre-1.0. A
        // nonactivating panel doesn't become key from a click, so the
        // dictation target app's focus is unaffected either way.
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.delegate = self
        panel.onDoubleClick = { [weak self] in self?.resetPosition() }
        panel.onRightClick = { [weak self] event in self?.showContextMenu(for: event) }
        let hosting = NSHostingView(
            rootView: RecordingHUDView(
                appState: appState, audio: audio, design: design,
                onOpenMicrophoneSettings: { [weak self] in self?.onOpenMicrophoneSettings?() },
                onFlashAction: { [weak self] in self?.perform($0) },
                onSizeChange: { [weak self] in self?.pillResized(to: $0) }
            )
        )
        // The panel is sized by `position(_:size:)` alone. A hosting view that is the
        // window's own content view makes SwiftUI resize the window to the fractional
        // content size, anchored at its left edge, which un-centres the pill and shaves
        // the end off the glass; inside a plain container it leaves the window alone.
        hosting.sizingOptions = []
        let container = NSView()
        hosting.frame = container.bounds
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        panel.contentView = container
        self.panel = panel
        return panel
    }

    /// Bottom-center of the screen the user is working on, above the Dock —
    /// offset by however far the user has previously dragged the pill
    /// (`SettingsStore.hudOffsetX/Y`), clamped back onto the *current*
    /// screen's visible frame so a position saved on a since-disconnected
    /// external display can never push the pill off-screen. `size` is
    /// the pill's current size.
    private func position(_ panel: NSPanel, size: CGSize) {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let offsetOrigin = defaultOrigin(in: visible, size: size).applying(
            CGAffineTransform(translationX: settings.hudOffsetX, y: settings.hudOffsetY)
        )
        let clampedOrigin = NSPoint(
            x: min(max(offsetOrigin.x, visible.minX), visible.maxX - size.width),
            y: min(max(offsetOrigin.y, visible.minY), visible.maxY - size.height)
        )
        // Redrawn at once: the Liquid Glass shape otherwise keeps the old width until the next repaint.
        panel.setFrame(NSRect(origin: clampedOrigin, size: size), display: panel.isVisible)
    }

    private func defaultOrigin(in visibleFrame: NSRect, size: CGSize) -> NSPoint {
        NSPoint(x: visibleFrame.midX - size.width / 2, y: visibleFrame.minY + 24)
    }

    /// Double-clicking the pill puts it back at the default bottom-center
    /// position — the only way to recover it without editing UserDefaults
    /// directly if it's ever dragged somewhere awkward. Keeps whatever size
    /// the pill currently is (e.g. mid streaming dictation) — a position
    /// reset shouldn't also silently resize it.
    private func resetPosition() {
        settings.hudOffsetX = 0
        settings.hudOffsetY = 0
        if let panel {
            position(panel, size: panel.frame.size)
        }
    }

    private func showContextMenu(for event: NSEvent) {
        guard let view = panel?.contentView else { return }
        let menu = NSMenu()
        if audio.inputIsSilent {
            menu.addItem(menuItem(String(localized: "Microphone Settings…"), action: #selector(openMicrophoneSettings)))
            menu.addItem(.separator())
        }
        menu.addItem(menuItem(String(localized: "Settings…"), action: #selector(openSettings)))
        menu.addItem(menuItem(String(localized: "Open History"), action: #selector(openHistory)))
        menu.addItem(.separator())
        menu.addItem(menuItem(String(localized: "Reset Position"), action: #selector(resetPositionFromMenu)))
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    private func menuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func openSettings() {
        onOpenSettings?()
    }

    @objc private func openMicrophoneSettings() {
        onOpenMicrophoneSettings?()
    }

    @objc private func openHistory() {
        onOpenHistory?()
    }

    @objc private func resetPositionFromMenu() {
        resetPosition()
    }

    /// Persists a user drag as an offset from the default position (see
    /// `position(_:)`) whenever the panel's frame changes.
    func windowDidMove(_ notification: Notification) {
        guard let panel, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let defaultOrigin = defaultOrigin(in: screen.visibleFrame, size: panel.frame.size)
        settings.hudOffsetX = panel.frame.origin.x - defaultOrigin.x
        settings.hudOffsetY = panel.frame.origin.y - defaultOrigin.y
    }
}

private extension CGSize {
    /// The panel for a pill of this size: whole points plus a few points of clear margin
    /// either side, so rounding in the glass can never shave the end off the capsule.
    var roundedUp: CGSize {
        CGSize(width: width.rounded(.up) + 4, height: height.rounded(.up))
    }
}

/// A plain `NSPanel` that also reports a double-click anywhere in its
/// background — `isMovableByWindowBackground` already handles the drag
/// itself, but AppKit has no built-in "double-click the background" signal
/// to hook into otherwise — and a right-click, for the context menu.
private final class DraggableHUDPanel: NSPanel {
    var onDoubleClick: (() -> Void)?
    var onRightClick: ((NSEvent) -> Void)?

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(event)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        if event.clickCount == 2 {
            onDoubleClick?()
        }
    }
}
