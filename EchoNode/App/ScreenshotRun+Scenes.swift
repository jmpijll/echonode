#if DEBUG
    import AppKit
    import SwiftUI

    /// The wider capture set for UX reviews (`scripts/retake-screenshots.sh` with
    /// `SCREENSHOT_SCENES`). Each scene is a separate launch, so a hung menu or a
    /// crash in one cannot lose the others. Without `-EchoNodeScreenshotScene` the run
    /// takes the README set as before.
    extension ScreenshotRun {
        static let sceneArgument = "-EchoNodeScreenshotScene"
        static let appearanceArgument = "-EchoNodeScreenshotAppearance"

        enum Scene: String, CaseIterable {
            case settings
            case hud
            case hudVariants = "hud-variants"
            case onboarding
            case pointerFallback = "pointer-fallback"
            case scratchpad
            case menuTypical = "menu-typical"
            case menuCopy = "menu-copy"
            case menuErrors = "menu-errors"
            case menuRecording = "menu-recording"
            case menuPermissions = "menu-permissions"
            case menuIcons = "menu-icons"

            /// Onboarding and the permission-missing menu need an app that has not been granted anything.
            var startsWithoutPermissions: Bool {
                switch self {
                case .onboarding, .menuPermissions: true
                default: false
                }
            }
        }

        enum Appearance: String {
            case light
            case dark
            /// The system's Increase Contrast appearance.
            case contrast

            var nsAppearance: NSAppearance? {
                switch self {
                case .light: NSAppearance(named: .aqua)
                case .dark: NSAppearance(named: .darkAqua)
                case .contrast: NSAppearance(named: .accessibilityHighContrastAqua)
                }
            }
        }

        /// What the fake permission reader reports; a scene changes it to show a state.
        final class PermissionStates {
            var microphone: PermissionStatus
            var accessibility: PermissionStatus

            init(microphone: PermissionStatus, accessibility: PermissionStatus) {
                self.microphone = microphone
                self.accessibility = accessibility
            }
        }

        static func scene(in arguments: [String]) -> Scene? {
            value(after: sceneArgument, in: arguments).flatMap(Scene.init(rawValue:))
        }

        static func appearance(in arguments: [String]) -> Appearance {
            value(after: appearanceArgument, in: arguments).flatMap(Appearance.init(rawValue:)) ?? .light
        }

        private static func value(after flag: String, in arguments: [String]) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else { return nil }
            return arguments[index + 1]
        }

        func run(_ scene: Scene) async throws {
            switch scene {
            case .settings: try await captureSettings()
            case .hud: try await captureHUD()
            case .onboarding, .pointerFallback: try await captureOnboardingScene(scene)
            case .hudVariants: try await captureHUDVariants()
            case .scratchpad: try await captureScratchpad()
            case .menuIcons: try captureMenuBarIcons()
            case .menuTypical, .menuCopy, .menuErrors, .menuRecording, .menuPermissions: try await runMenu(scene)
            }
        }

        /// The scenes that photograph the menu bar menu, each after putting the app in the state it shows.
        private func runMenu(_ scene: Scene) async throws {
            switch scene {
            case .menuTypical:
                dependencies.dictation.setOutcome(.transcribed(Self.sampleDictation))
                dependencies.commandMode.showOutcomeForScreenshot(.transformCompleted(presetName: "Make it concise", text: ""))
                dependencies.fileTranscription.showOutcomeForScreenshot(
                    .completed(sourceFileName: "interview.m4a", export: .skipped, text: "")
                )
                try await captureMenu(as: "menu-typical.png")
            case .menuCopy:
                dependencies.dictation.setOutcome(.transcribed(Self.sampleDictation))
                try await captureMenu(as: "menu-copy.png")
            case .menuErrors:
                dependencies.modelManager.setStatusForScreenshot(
                    .downloading(progress: 0.42),
                    for: dependencies.settings.transcriptionEngine
                )
                dependencies.dictation.setOutcome(.failed(Self.longError))
                dependencies.commandMode.showOutcomeForScreenshot(.unavailable)
                dependencies.fileTranscription.showOutcomeForScreenshot(.failed(Self.longError))
                try await captureMenu(as: "menu-errors.png")
            case .menuRecording:
                dependencies.dictation.isDictating = true
                dependencies.appState.transition(to: .recording)
                try await captureMenu(as: "menu-recording.png")
            case .menuPermissions:
                dependencies.dictation.setOutcome(.disabled)
                try await captureMenu(as: "menu-permissions.png")
            default: break
            }
        }

        private static let longError =
            "The operation couldn\u{2019}t be completed. (com.apple.coreaudio.avfaudio error -10868.) "
                + "The audio engine configuration changed while recording and could not be restarted."

        private static let sampleDictation = CapturedDictation(
            transcript: "Hi Priya, thanks for sending the report over. I'll read it this afternoon and send my comments.",
            rawTranscript: "", duration: 8.2, shouldPressEnter: false, engine: .parakeetUltra, tokenTimings: nil
        )

        // MARK: Settings

        /// Every pane from top to bottom in window-sized pages, then the Library's
        /// disclosures and the sidebar search.
        private func captureSettings() async throws {
            NotificationCenter.default.post(name: .echoNodeReopenRequested, object: nil)
            let window = try await settingsWindow()
            try await activate(window)
            for tab in SettingsTab.allCases {
                dependencies.selectedSettingsTab = tab
                try await pause(tab == .library ? 2.5 : 1.0)
                guard let scroll = detailScrollView(of: window) else { throw CaptureError.noScrollView }
                let visible = scroll.contentView.bounds.height
                let maxOffset = max(0, (scroll.documentView?.frame.height ?? 0) - visible)
                var offset: CGFloat = 0
                var page = 1
                while true {
                    scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
                    scroll.reflectScrolledClipView(scroll.contentView)
                    try await pause(0.4)
                    try write(window, as: "settings-\(tab.rawValue)-\(page).png")
                    if offset >= maxOffset {
                        break
                    }
                    offset = min(offset + visible - 120, maxOffset)
                    page += 1
                }
            }

            dependencies.selectedSettingsTab = .library
            var notes: [String] = []
            for query in ["kube", "mic"] {
                if setSearchText(query, in: window) {
                    try await pause(0.8)
                    try write(window, as: "settings-search-\(query).png")
                } else {
                    notes.append("could not type \(query) into the search field")
                }
            }
            _ = setSearchText("", in: window)
            dependencies.selectedSettingsTab = .cleanup
            try await pause(0.8)
            dependencies.microphoneSectionRequest.request(SettingsAnchor(tab: .cleanup, label: "Saved Transforms"))
            try await pause(1)
            try write(window, as: "settings-jump-cleanup.png")
            dependencies.selectedSettingsTab = .dictation
            try await pause(0.8)
            dependencies.microphoneSectionRequest.request(SettingsAnchor(tab: .dictation, label: "Check my voice before inserting"))
            try await pause(1)
            try write(window, as: "settings-jump-dictation.png")
            dependencies.selectedSettingsTab = .library
            try await pause(0.8)
            dependencies.microphoneSectionRequest.request(SettingsAnchor(tab: .library, label: "Words you correct most"))
            try await pause(1.5)
            try write(window, as: "settings-jump-library.png")
            dependencies.selectedSettingsTab = .apps
            try await pause(0.8)
            dependencies.microphoneSectionRequest.request(
                SettingsAnchor(tab: .apps, label: "App detail"), appBundleID: "com.apple.Safari"
            )
            try await pause(1)
            try write(window, as: "settings-jump-app.png")
            try await captureToneOptions(window)
            if !notes.isEmpty {
                try Data(notes.joined(separator: "\n").utf8).write(to: outputDirectory.appending(path: "settings-notes.txt"))
            }
        }

        private func captureToneOptions(_ window: NSWindow) async throws {
            dependencies.microphoneSectionRequest.request(SettingsAnchor(tab: .apps, label: "Keep my words"))
            try await pause(1)
            try write(window, as: "settings-tone-options.png")
        }

        /// Brings `window` forward and waits until it is key; an inactive window draws grey
        /// controls, so a capture that could not get there is reported instead of kept.
        func activate(_ window: NSWindow) async throws {
            for _ in 0 ..< 100 where !window.isKeyWindow {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                try await pause(0.1)
            }
            guard window.isKeyWindow else {
                fail("Window never became key (app active: \(NSApp.isActive), visible: \(window.isVisible), "
                    + "can become key: \(window.canBecomeKey)).")
            }
        }

        private func detailScrollView(of window: NSWindow) -> NSScrollView? {
            Self.descendants(of: window.contentView?.superview).compactMap { $0 as? NSScrollView }
                .filter { $0.documentView?.isFlipped == true && $0.frame.width > 200 }
                .max { $0.frame.width < $1.frame.width }
        }

        private func setSearchText(_ text: String, in window: NSWindow) -> Bool {
            guard let field = Self.descendants(of: window.contentView?.superview).compactMap({ $0 as? NSSearchField }).first else {
                return false
            }
            window.makeFirstResponder(field)
            field.stringValue = text
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
            field.sendAction(field.action, to: field.target)
            return true
        }

        // MARK: Onboarding

        private func captureOnboardingScene(_ scene: Scene) async throws {
            if scene == .pointerFallback {
                try await captureOnboardingFallback()
            } else {
                try await captureOnboarding()
            }
        }

        /// Each step in the window the app opens, with the permissions ungranted and a
        /// download under way, plus the states that differ (denied microphone, failed download).
        private func captureOnboarding() async throws {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 540, height: 600),
                styleMask: [.titled, .closable], backing: .buffered, defer: false
            )
            window.title = String(localized: "Welcome to EchoNode")
            window.isReleasedWhenClosed = false
            window.center()
            window.makeKeyAndOrderFront(nil)
            try await activate(window)

            let settings = dependencies.settings
            let engine = settings.transcriptionEngine
            func show(_ step: OnboardingStep, as name: String) async throws {
                window.contentViewController = NSHostingController(
                    rootView: OnboardingView(initialStep: step).environment(dependencies)
                )
                window.setContentSize(NSSize(width: 540, height: 600))
                try await pause(1.2)
                try write(window, as: name)
            }
            func setPermissions(_ microphone: PermissionStatus, _ accessibility: PermissionStatus) {
                permissionStates.microphone = microphone
                permissionStates.accessibility = accessibility
                dependencies.permissions.refresh()
            }

            try await show(.welcome, as: "onboarding-1-welcome.png")
            try await show(.microphone, as: "onboarding-2-microphone.png")
            setPermissions(.denied, .denied)
            try await show(.microphone, as: "onboarding-2-microphone-denied.png")
            setPermissions(.granted, .denied)
            try await show(.accessibility, as: "onboarding-3-accessibility.png")
            dependencies.modelManager.setStatusForScreenshot(.downloading(progress: 0.42), for: engine)
            try await show(.engine, as: "onboarding-4-engine-downloading.png")
            dependencies.modelManager.setStatusForScreenshot(.failed("The Internet connection appears to be offline."), for: engine)
            try await show(.engine, as: "onboarding-4-engine-failed.png")
            try await show(.languages, as: "onboarding-languages-chips.png")
            window.contentViewController = NSHostingController(
                rootView: LanguagesStepView(settings: settings, initiallyExpanded: true)
                    .frame(width: 492, height: 500)
            )
            window.setContentSize(NSSize(width: 540, height: 600))
            try await pause(1.2)
            try write(window, as: "onboarding-languages-expanded.png")
            settings.fnKeyEnabled = true
            try await show(.hotkey, as: "onboarding-5-shortcut-fn.png")
            settings.fnKeyEnabled = false
            try await show(.hotkey, as: "onboarding-5-shortcut-custom.png")
            dependencies.modelManager.setStatusForScreenshot(.ready, for: engine)
            try await show(.tryIt, as: "onboarding-6-try-it.png")
            setPermissions(.granted, .granted)
            try await show(.tryIt, as: "onboarding-6-try-it-ready.png")
            window.orderOut(nil)
            OnboardingPointer.show(shortcut: "Fn")
            try await pause(1)
            guard let popoverWindow = OnboardingPointer.windowForScreenshot else { throw CaptureError.noMenuBarItem }
            try write(popoverWindow, as: "onboarding-pointer-popover.png")
            try await captureOnboardingFallback()
        }

        private func captureOnboardingFallback() async throws {
            guard OnboardingPointer.showFallbackForScreenshot(shortcut: "Fn"),
                  let fallbackWindow = OnboardingPointer.fallbackWindowForScreenshot else { throw CaptureError.noPanel }
            try await pause(1)
            guard let view = fallbackWindow.contentView,
                  let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CaptureError.noWindowCapture }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CaptureError.noWindowCapture }
            try png.write(to: outputDirectory.appending(path: "onboarding-pointer-fallback.png"))
        }

        // MARK: Scratchpad

        private func captureScratchpad() async throws {
            dependencies.settings.scratchpadText = ""
            dependencies.scratchpad.toggle()
            try await pause(1.0)
            guard let panel = NSApp.windows.first(where: { $0 is ScratchpadPanel && $0.isVisible }) else { throw CaptureError.noPanel }
            try write(panel, as: "scratchpad-empty.png")
            dependencies.settings.scratchpadText = """
            Notes for Thursday's planning meeting

            - Rotate the database credentials before the release
            - Ask Priya for the Grafana dashboard link
            - Offsite: a morning hike, a long lunch, a short workshop
            """
            try await pause(0.6)
            try write(panel, as: "scratchpad-text.png")
        }

        // MARK: Menu bar icon

        /// The four states' glyphs side by side on a strip like the menu bar's. Drawn
        /// from `MenuBarIconState` rather than photographed from the status item.
        private func captureMenuBarIcons() throws {
            let states: [MenuBarIconState] = [.idle, .recording, .processing, .needsAttention]
            let strip = HStack(spacing: 28) {
                ForEach(states, id: \.symbolName) { state in
                    VStack(spacing: 6) {
                        Image(systemName: state.symbolName).font(.system(size: 17))
                        Text(state.accessibilityLabel).font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, appearance == .dark ? .dark : .light)
            let renderer = ImageRenderer(content: strip)
            renderer.scale = 3
            guard let image = renderer.cgImage else { throw CaptureError.noWindowCapture }
            try save(image, as: "icon-states.png")
        }
    }

#endif
