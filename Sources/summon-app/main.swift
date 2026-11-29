import AppKit
import Carbon
import Foundation
import SummonCore
import SummonUI
import SummonAI

/// Menu-bar host: ⌥Space launcher, ⌥⇧C clipboard history, ⌥⌘V smart paste,
/// resident pasteboard capture, login item.
///
/// This file is named `main.swift`, so its top-level statements are the process
/// entry point (a second file in this target rules out `@main`).
let summonApp = NSApplication.shared
summonApp.setActivationPolicy(.accessory)
let summonDelegate = AppDelegate()
summonApp.delegate = summonDelegate
summonApp.run()

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var core: SummonCore!
    var panel: LauncherPanelController!
    var clipboardHistory: ClipboardHistoryController!
    var preferences: PreferencesWindowController?
    var pasteboard: PasteboardService!
    var hotkey: GlobalHotkey?
    var clipboardHotkey: GlobalHotkey?
    var smartPasteController: SmartPasteController!
    var screenshotNaming: ScreenshotNamingController?
    var smartPasteHotkey: GlobalHotkey?
    var voiceHotkey: GlobalHotkey?
    /// The running `VoiceTranscriber` (macOS 26), typed loosely so this file builds on macOS 14.
    var voiceSession: AnyObject?
    var holdToTalkWork: DispatchWorkItem?
    var voiceLimitWork: DispatchWorkItem?
    /// Counts voice sessions; a finishing session updates the launcher only while it is the latest.
    var voiceGeneration = 0
    /// A launcher press while it was open: hide it on release unless the press becomes hold-to-talk.
    var launcherTapHides = false
    /// The messages from the last shortcut registration, shown when Settings opens.
    var shortcutErrors: [SummonShortcut: String] = [:]
    var windowHotkeys: [GlobalHotkey] = []
    var windowShortcutRegistrationErrors: [String] = []
    var windowShortcutLastError: String?
    var agentSocketLifecycle: AgentSocketLifecycleController?
    var agentSocketMonitor: Timer?
    var agentSocketError: String?
    var statusItem: NSStatusItem?
    var accessibilityStatusItem: NSMenuItem?
    var primaryHotkeyLabel = "⌥Space"
    var primaryHotkeyError: String?
    var webSearchSetup: WebSearchSetupController?
    var webLifecycle: WebSearchLifecycleController?
    var onboarding: OnboardingWindowController?
    let loginChoicePromptedKey = "onboarding.loginChoicePrompted"
    var aiService: SummonAIService?

    func applicationDidFinishLaunching(_ notification: Notification) {
        UsageLog.record("app.launch", ["version": SummonVersion.string, "pid": String(getpid())])
        do {
            core = try SummonCore()
            for warning in core.startupWarnings {
                UsageLog.record("app.startupWarning", ["warning": warning])
                fputs("Summon startup warning: \(warning)\n", stderr)
            }
            // Opt-in Swift file index (`summon files enable`); Spotlight answers until it is built.
            core.enableFileIndexIfConfigured(watch: true)
            webSearchSetup = WebSearchSetupController(core: core, scriptPath: bundledSearxngUpPath())
            webLifecycle = WebSearchLifecycleController(core: core)
            let needsFirstRunLoginChoice = shouldOfferFirstRunLoginChoice()

            let service = SummonAIService.production(core: core)
            aiService = service
            panel = LauncherPanelController(
                core: core,
                aiIntegration: makeAIIntegration(service: service),
                onNavigate: { [weak self] destination in self?.open(destination: destination) }
            )
            clipboardHistory = ClipboardHistoryController(core: core)
            smartPasteController = SmartPasteController(core: core)
            let naming = ScreenshotNamingController(core: core, service: service)
            naming.start()
            screenshotNaming = naming
            core.setExecutor(
                ProcessModuleExecutor(
                    pasteboardWriter: { text in
                        try PasteboardService.writeGeneratedText(text)
                    },
                    clipboardWriter: { item, asPlainText in
                        try PasteboardService.writeGeneratedItem(item, asPlainText: asPlainText)
                    },
                    destinationOpener: { [weak self] destination in
                        DispatchQueue.main.async {
                            self?.open(destination: destination)
                        }
                    },
                    windowArranger: { layout, gap in
                        try WindowApplicator.apply(layout: layout, gap: gap)
                    }
                )
            )

            LoginItemService.reconcileIfConfigured(core: core)

            // CB-1: resident capture for process lifetime (panel need not be open).
            pasteboard = PasteboardService(core: core)
            pasteboard.startPolling()

            // App shortcuts come from Settings; the launcher keeps a ⌃⌥Space fallback.
            installAppShortcuts()
            registerWindowHotkeys()

            startAgentSocketMonitoring()
            installStatusItem()
            // Reconcile the persisted web-search preference with the observed
            // backend: restore a stopped app-owned SearXNG the user left enabled.
            // Off-main, bounded, cancellable; nothing runs when the preference is off.
            webLifecycle?.observe { [weak self] status in
                self?.panel.showWebSearchStatus(status.isTransient ? status.text : nil)
            }
            webLifecycle?.reconcileIfEnabled()
            if shouldShowIntro() {
                showOnboarding()
            } else if needsFirstRunLoginChoice {
                panel.show(markFirstRunSeen: false)
                DispatchQueue.main.async { [weak self] in
                    self?.offerFirstRunLoginChoice()
                }
            }
        } catch {
            fputs("Summon failed to start: \(error)\n", stderr)
            NSApp.terminate(nil)
        }
    }

    func installStatusItem() {
        if statusItem == nil {
            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        }
        if let button = statusItem?.button {
            if let img = NSImage(
                systemSymbolName: "magnifyingglass",
                accessibilityDescription: "Summon"
            ) {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "∑"
            }
            button.toolTip = "Summon \(SummonVersion.string)"
        }
        let menu = NSMenu()
        menu.delegate = self
        for warning in core.startupWarnings {
            let warningItem = NSMenuItem(
                title: "Store Warning: \(String(warning.prefix(160)))",
                action: nil,
                keyEquivalent: ""
            )
            warningItem.isEnabled = false
            menu.addItem(warningItem)
        }
        if !core.startupWarnings.isEmpty {
            menu.addItem(NSMenuItem.separator())
        }
        menu.addItem(NSMenuItem(
            title: "Show Launcher",
            action: #selector(showLauncher),
            keyEquivalent: ""
        ))
        let clipItem = NSMenuItem(
            title: "Clipboard History",
            action: #selector(showClipboard),
            keyEquivalent: "c"
        )
        clipItem.keyEquivalentModifierMask = [.option, .shift]
        menu.addItem(clipItem)
        let shortcutStatus = NSMenuItem(
            title: primaryHotkeyError == nil
                ? "Launcher Shortcut: \(primaryHotkeyLabel)"
                : "Launcher Shortcut Unavailable — use Show Launcher",
            action: nil,
            keyEquivalent: ""
        )
        shortcutStatus.isEnabled = false
        menu.addItem(shortcutStatus)
        menu.addItem(makeWindowShortcutMenuItem())
        if let windowShortcutLastError {
            let errorItem = NSMenuItem(
                title: "Window Action: \(String(windowShortcutLastError.prefix(160)))",
                action: nil,
                keyEquivalent: ""
            )
            errorItem.isEnabled = false
            menu.addItem(errorItem)
        }
        menu.addItem(NSMenuItem(
            title: "Clear Clipboard History…",
            action: #selector(clearClipboardHistory),
            keyEquivalent: ""
        ))
        menu.addItem(NSMenuItem(
            title: "Manage Ignored Applications…",
            action: #selector(showClipboardIgnoreList),
            keyEquivalent: ""
        ))
        menu.addItem(NSMenuItem(
            title: "Preferences…",
            action: #selector(showPreferencesMenu),
            keyEquivalent: ","
        ))
        menu.addItem(NSMenuItem(
            title: "AI Status…",
            action: #selector(showAIStatus),
            keyEquivalent: ""
        ))
        menu.addItem(NSMenuItem.separator())
        let login = NSMenuItem(
            title: LoginItemService.isEnabled ? "Launch at Login ✓" : "Launch at Login",
            action: #selector(toggleLoginItem),
            keyEquivalent: ""
        )
        menu.addItem(login)
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(
            title: "Quit Summon",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
        statusItem?.menu = menu
    }

    private func makeWindowShortcutMenuItem() -> NSMenuItem {
        let parent = NSMenuItem(
            title: StatusMenuPresentation.windowShortcutsTitle(
                registered: windowHotkeys.count,
                total: WindowShortcut.defaults.count
            ),
            action: nil,
            keyEquivalent: ""
        )
        let submenu = NSMenu(title: "Window Shortcuts")
        let accessibilityStatus = NSMenuItem(
            title: StatusMenuPresentation.accessibilityTitle(
                isTrusted: PermissionStatus.snapshot().accessibilityTrusted
            ),
            action: nil,
            keyEquivalent: ""
        )
        accessibilityStatusItem = accessibilityStatus
        accessibilityStatus.isEnabled = false
        submenu.addItem(accessibilityStatus)
        submenu.addItem(NSMenuItem.separator())
        for shortcut in WindowShortcut.defaults {
            let item = NSMenuItem(title: shortcut.menuTitle, action: nil, keyEquivalent: "")
            item.isEnabled = false
            submenu.addItem(item)
        }
        parent.submenu = submenu
        return parent
    }

    func menuWillOpen(_ menu: NSMenu) {
        accessibilityStatusItem?.title = StatusMenuPresentation.accessibilityTitle(
            isTrusted: PermissionStatus.snapshot().accessibilityTrusted
        )
    }

    func registerWindowHotkeys() {
        windowHotkeys.removeAll()
        windowShortcutRegistrationErrors.removeAll()
        for shortcut in WindowShortcut.defaults {
            let hotkey = GlobalHotkey(id: shortcut.id)
            hotkey.onPressed = { [weak self] in
                self?.performWindowShortcut(shortcut)
            }
            do {
                try hotkey.register(keyCode: shortcut.keyCode, modifiers: shortcut.modifiers)
                windowHotkeys.append(hotkey)
            } catch {
                let message = "\(shortcut.label) unavailable"
                windowShortcutRegistrationErrors.append(message)
                fputs("Summon: window shortcut \(message): \(error)\n", stderr)
            }
        }
        let state = windowShortcutRegistrationErrors.isEmpty
            ? "\(windowHotkeys.count)/\(WindowShortcut.defaults.count)"
            : "\(windowHotkeys.count)/\(WindowShortcut.defaults.count) unavailable:"
                + windowShortcutRegistrationErrors.joined(separator: ",")
        _ = try? core.dispatch(
            action: .settingsSet(key: "hotkey.window.active", value: .string(state)),
            actor: .system
        )
    }

    private func performWindowShortcut(_ shortcut: WindowShortcut) {
        do {
            let result = try core.dispatch(action: shortcut.action, actor: .user)
            switch result.outcome {
            case .applied:
                windowShortcutLastError = nil
            case .rejected(let reason):
                windowShortcutLastError = reason
                NSSound.beep()
            case .staged:
                windowShortcutLastError = "Window action awaited review instead of running"
                NSSound.beep()
            }
        } catch {
            windowShortcutLastError = error.localizedDescription
            NSSound.beep()
        }
        installStatusItem()
    }

    private func startAgentSocketMonitoring() {
        agentSocketLifecycle = AgentSocketLifecycleController(core: core)
        reconcileAgentSocket()
        agentSocketMonitor = Timer.scheduledTimer(
            withTimeInterval: 0.5,
            repeats: true
        ) { [weak self] _ in
            self?.reconcileAgentSocket()
        }
    }

    private func reconcileAgentSocket() {
        guard let lifecycle = agentSocketLifecycle else { return }
        switch lifecycle.reconcile() {
        case .disabled:
            agentSocketError = nil
        case .listening:
            agentSocketError = nil
        case .failed(let message):
            if agentSocketError != message {
                fputs("Summon: agent socket unavailable: \(message)\n", stderr)
                agentSocketError = message
            }
        }
    }

    @objc func showLauncher() {
        clipboardHistory.hide()
        panel.show()
    }

    private func bundledSearxngUpPath() -> String {
        Bundle.main.resourceURL?.appendingPathComponent("searxng/searxng-up.sh").path ?? ""
    }

    private func shouldShowIntro() -> Bool {
        if ProcessInfo.processInfo.environment["SUMMON_FORCE_ONBOARDING"] == "1" { return true }
        return ((try? core.settings.get(OnboardingScript.seenKey)) ?? nil)?.boolValue != true
    }

    private func onboardingStartIndex() -> Int {
        Int(ProcessInfo.processInfo.environment["SUMMON_ONBOARDING_SLIDE"] ?? "") ?? 0
    }

    /// Central web-search install runner: tees progress to the non-blocking
    /// launcher footer chip and to the caller (onboarding / Preferences).
    @MainActor
    private func beginWebSearchInstall(onPhase: @escaping @MainActor (WebSearchInstaller.Phase) -> Void) {
        webSearchSetup?.enableWebSearch { [weak self] phase in
            self?.panel.showWebSearchStatus(phase.isRunning ? phase.statusText : nil)
            if phase.isTerminal { self?.webLifecycle?.refreshStatus() }
            onPhase(phase)
        }
    }

    @MainActor
    private func showOnboarding() {
        let actions = OnboardingWindowController.Actions(
            setLoginItem: { [weak self] enabled in self?.applyLoginItemChoice(enabled) },
            requestAccessibility: { [weak self] in self?.requestAccessibilityPermission() },
            enableWebSearch: { [weak self] onPhase in self?.beginWebSearchInstall(onPhase: onPhase) },
            onFinish: { [weak self] in self?.completeOnboarding() }
        )
        let controller = OnboardingWindowController(actions: actions, startIndex: onboardingStartIndex())
        onboarding = controller
        controller.show()
    }

    private func completeOnboarding() {
        _ = try? core.dispatch(
            action: .settingsSet(key: OnboardingScript.seenKey, value: .bool(true)), actor: .system
        )
        _ = try? core.dispatch(
            action: .settingsSet(key: loginChoicePromptedKey, value: .bool(true)), actor: .user
        )
        markFirstRunLauncherSeen()
    }

    private func requestAccessibilityPermission() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue()
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    private func shouldOfferFirstRunLoginChoice() -> Bool {
        guard (try? core.settings.get(LoginItemService.settingsKey)) == nil else { return false }
        return (try? core.settings.get(loginChoicePromptedKey))?.boolValue != true
    }

    private func offerFirstRunLoginChoice() {
        let alert = NSAlert()
        alert.messageText = "Keep Summon ready at login?"
        alert.informativeText = "Summon can keep ⌥Space and local clipboard history ready after sign-in. "
            + "Clipboard history stays on this Mac. You can change this later in Preferences."
        alert.addButton(withTitle: "Keep Ready at Login")
        alert.addButton(withTitle: "Not Now")
        alert.addButton(withTitle: "Decide Later")
        alert.beginSheetModal(for: panel.panel) { [weak self] response in
            guard let self else { return }
            let choice: FirstRunLoginChoice
            switch response {
            case .alertFirstButtonReturn:
                choice = .keepReady
            case .alertSecondButtonReturn:
                choice = .notNow
            default:
                choice = .decideLater
            }
            if choice.marksPrompted {
                _ = try? self.core.dispatch(
                    action: .settingsSet(key: self.loginChoicePromptedKey, value: .bool(true)),
                    actor: .user
                )
            }
            if let enabled = choice.requestedEnabled {
                self.applyLoginItemChoice(enabled)
            }
            self.markFirstRunLauncherSeen()
        }
    }

    private func applyLoginItemChoice(_ enabled: Bool) {
        switch LoginItemService.applyChoice(enabled) {
        case .failed:
            showLoginItemChoiceError("Summon could not change the login item.")
        case .applied(let observedEnabled):
            do {
                _ = try core.dispatch(
                    action: .settingsSet(
                        key: LoginItemService.settingsKey,
                        value: .bool(observedEnabled)
                    ),
                    actor: .user
                )
                installStatusItem()
            } catch {
                showLoginItemChoiceError(error.localizedDescription)
            }
        }
    }

    private func markFirstRunLauncherSeen() {
        _ = try? core.dispatch(
            action: .settingsSet(
                key: LauncherStarterCatalog.firstRunSeenKey,
                value: .bool(true)
            ),
            actor: .system
        )
    }

    private func showLoginItemChoiceError(_ detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Login setting not changed"
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: panel.panel)
    }

    private func makeAIIntegration(service: SummonAIService) -> LauncherAIIntegration {
        LauncherAIIntegration(
            handler: { [weak service] prompt in
                guard let service else {
                    throw ModelRungError.unavailable(.mlx, "AI service was released")
                }
                let response = try await service.respond(prompt: prompt, actor: .user)
                let rung = response.rung.rawValue
                switch response.kind {
                case let .answer(text):
                    return .answer(text: text, rung: rung, egressSummary: response.egressSummary)
                case let .staged(proposalID):
                    return .staged(proposalID: proposalID, rung: rung, egressSummary: response.egressSummary)
                case let .performed(text):
                    return .performed(text: text)
                }
            },
            searchHandler: { [weak service, weak self] prompt, approvedHost in
                guard let service, let core = service.core else { return .unavailable }
                // SearXNG when configured, or recorded AND verifiably running on that
                // port right now; else the keyless Wikipedia floor (with a note).
                let verified: (provider: any AuthorizedWebSearchProvider, note: String?)
                let providerSpan = UsageLog.span("web.provider")
                let remote = try service.chosenRemoteProvider()
                if let remote {
                    // Exa, chosen in Settings: never the local backend, never a SearXNG restart.
                    verified = (remote, nil)
                } else if let backend = await MainActor.run(body: { self?.webLifecycle?.backend }) {
                    verified = await backend.verifiedProvider(webConfig: core.webConfig)
                } else {
                    verified = (WebSearchProviderResolver.resolve(webConfig: core.webConfig), nil)
                }
                providerSpan.end(["host": verified.provider.host, "note": verified.note ?? ""])
                let provider = verified.provider
                let shownHost = provider.host.isEmpty ? "en.wikipedia.org" : provider.host
                // A one-time yes counts only for the host the prompt showed; if the provider changed
                // while the prompt was open, ask again for the new one (Codex review of 4d56a29).
                let allowOnce = approvedHost?.lowercased() == shownHost.lowercased()
                guard allowOnce || service.webSearchConsentGranted(host: provider.host) else {
                    return .needsConsent(host: shownHost)
                }
                if !core.webConfig.enabled {
                    core.webConfig.enabled = true
                    _ = try? core.persistWebConfig(actor: .user)
                }
                // Summon's own SearXNG was found stopped, or failed this query: bring it back for the
                // next one, whatever this query's outcome (answer, no results, or an error).
                let recover: @Sendable (Bool) async -> Void = { providerFailed in
                    if remote == nil, WebSearchBackend.shouldRecover(
                        configuredBaseURL: core.webConfig.baseURL,
                        recordedURL: SearXNGDiscovery.discoveredBaseURL(),
                        providerFailed: providerFailed,
                        recordedStale: verified.note != nil
                    ) {
                        await MainActor.run { self?.webLifecycle?.recoverAfterFailedQuery() }
                    }
                }
                let outcome: WebSearchOutcome
                do {
                    outcome = try await service.searchAndAnswer(
                        query: prompt, provider: provider, allowOnce: allowOnce, actor: .user
                    )
                } catch {
                    await recover(true)
                    throw error
                }
                switch outcome {
                case let .answer(text, rung, sources, note):
                    await recover(note != nil)
                    // A fallback answer carries the failed provider in `note`, and a
                    // stale recorded backend in `verified.note`; show them with the
                    // answer rather than presenting the floor as the provider.
                    let notes = [verified.note, note].compactMap { $0 }
                    return .answer(
                        text: notes.isEmpty ? text : text + "\n\nNote: " + notes.joined(separator: " "),
                        sources: sources.map { "\($0.title) — \($0.url)" },
                        rung: rung.rawValue
                    )
                case let .needsConsent(host):
                    return .needsConsent(host: host)
                case .noResults:
                    await recover(true) // a running backend makes this a cheap no-op check
                    return .noResults
                case .disabled:
                    return .unavailable
                }
            },
            // Consent belongs to the chosen provider: a yes for the local one never covers Exa.
            consentGranter: { [weak service] always, host in
                if always { try? service?.grantWebSearchConsentAlways(host: host) }
            },
            consentIsSticky: { [weak service] in
                service?.webSearchConsentGranted(host: service?.chosenProviderConsentHost()) ?? false
            },
            searchDefaultIsPrimary: { [weak service] in
                service?.searchDefaultIsPrimary() ?? nil
            },
            // An action-shaped query must stage, never web-search. Reuse the same
            // mutating-intent classifier the FM toolbox uses to attach action tools.
            isActionQuery: { !SystemReaders.mutatingIntents(for: $0).isEmpty },
            // Preload the model on first keystroke so the first Enter is faster.
            prewarm: { [weak service] in Task { await service?.prewarm() } }
        )
    }

    private func open(destination: AppDestination) {
        panel.hide()
        clipboardHistory.hide()
        preferences?.window?.orderOut(nil)
        switch destination {
        case .search:
            panel.show()
        case .clipboard:
            clipboardHistory.show()
        case .help:
            panel.show(query: "?")
        case .preferencesGeneral:
            showPreferences(section: .general)
        case .preferencesSearch:
            showPreferences(section: .search)
        case .preferencesClipboard:
            showPreferences(section: .clipboard)
        case .preferencesAutomation:
            showPreferences(section: .automation)
        case .preferencesAppearance:
            showPreferences(section: .appearance)
        }
    }

    private func showPreferences(section: PreferencesSection) {
        if preferences == nil {
            preferences = PreferencesWindowController(
                core: core,
                onOpenClipboard: { [weak self] in self?.showClipboard() },
                onOpenIgnoreList: { [weak self] in self?.showClipboardIgnoreList() },
                onLoginItemChanged: { [weak self] in self?.installStatusItem() },
                onSetUpWebSearch: { [weak self] onPhase in
                    MainActor.assumeIsolated { self?.beginWebSearchInstall(onPhase: onPhase) }
                },
                webLifecycle: webLifecycle,
                shortcutHost: shortcutHost
            )
        }
        preferences?.show(section: section)
    }

    @objc func showClipboard() {
        panel.hide()
        clipboardHistory.show()
    }

    @objc func clearClipboardHistory() {
        clipboardHistory.requestClearHistory()
    }

    @objc func showClipboardIgnoreList() {
        panel.hide()
        clipboardHistory.showIgnoreList()
    }

    @objc func showPreferencesMenu() {
        panel.hide()
        clipboardHistory.hide()
        showPreferences(section: .general)
    }

    @objc func showAIStatus() {
        guard let aiService else { return }
        Task { @MainActor in
            let rows = await aiService.ladder.status()
            let details = rows.map { row in
                let state = row.available ? "Available" : "Unavailable"
                return "\(row.id.rawValue) · \(state) · \(row.detail)"
            }
            let alert = NSAlert()
            alert.messageText = "AI status"
            alert.informativeText = details.joined(separator: "\n")
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    @objc func toggleLoginItem() {
        let next = !LoginItemService.isEnabled
        _ = LoginItemService.setEnabled(next)
        _ = try? core.dispatch(
            action: .settingsSet(
                key: LoginItemService.settingsKey,
                value: .bool(LoginItemService.isEnabled)
            ),
            actor: .system
        )
        installStatusItem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // A recovery still in flight must not restart a backend after the app is gone.
        webLifecycle?.cancel()
        pasteboard?.stopPolling()
        hotkey?.unregister()
        clipboardHotkey?.unregister()
        agentSocketMonitor?.invalidate()
        agentSocketLifecycle?.stop()
        if let fileIndex = core?.fileIndexService {
            // Bounded, so nothing in the index can hold Quit (2026-10-30 deadlock);
            // whatever is not saved replays from FSEvents at the next launch.
            let saved = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async {
                fileIndex.stopWatching()
                try? fileIndex.saveIfDirty()
                saved.signal()
            }
            if saved.wait(timeout: .now() + 5) == .timedOut {
                fputs("Summon: file index save did not finish in 5 s; it replays at next launch\n", stderr)
            }
        }
    }
}
