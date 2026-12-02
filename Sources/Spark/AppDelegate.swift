import AppKit
import Combine
import SwiftUI

/// Signals the panel's text field to grab focus each time it opens.
@MainActor
final class PopoverFocus: ObservableObject {
    @Published var token = 0
    /// A message to flash in the panel (e.g. after tapping an old notification).
    @Published var notice: String?
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private let panel = GlassPanel()
    private let panelState = PanelState()
    private var host: NSHostingView<GlassPanelRoot>!
    private var hotKey: HotKey?
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private var pendingShrink: DispatchWorkItem?
    private var dashboardWindow: NSWindow?
    private var welcomeWindow: NSWindow?
    private let dashboardState = DashboardState()
    private var settingsObserver: AnyCancellable?
    private var countObserver: AnyCancellable?
    private let settings = AppSettings.shared

    let store = TaskStore()
    let focus = PopoverFocus()
    private let notifications = NotificationManager.shared

    private var isShown: Bool { panel.isVisible && panelState.isOpen }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpStatusItem()
        setUpPanel()
        settings.enableLaunchAtLoginOnFirstInstall()
        MainMenu.install(settingsTarget: self, settingsAction: #selector(openSettingsFromMenu(_:)))
        wireStore()
        RewardSounds.preload()


        // First launch ever: a short welcome tour.
        if !UserDefaults.standard.bool(forKey: "hasLaunchedBefore") {
            UserDefaults.standard.set(true, forKey: "hasLaunchedBefore")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.showWelcome() }
        }
        NotificationCenter.default.addObserver(forName: .sparkShowWelcome, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showWelcome() }
        }

        hotKey = HotKey { [weak self] in
            Task { @MainActor in self?.togglePanel(nil) }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePanel() }
        }
    }

    /// Opening Spark from Finder, Launchpad or Spotlight while it's running shows the board.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openDashboard()
        return false
    }

    // MARK: Setup

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.image = StatusIcon.image
        button.imagePosition = .imageLeading
        button.toolTip = "Spark (⌥Space)"
        button.target = self
        button.action = #selector(togglePanel(_:))
    }

    private func setUpPanel() {
        let root = GlassPanelRoot(
            state: panelState, store: store, focus: focus,
            onClose: { [weak self] in self?.closePanel() },
            onExpand: { [weak self] toSettings in self?.openDashboard(settings: toSettings) },
            onSize: { [weak self] _ in
                Task { @MainActor in self?.fitPanel() }
            })
        host = NSHostingView(rootView: root)
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
    }

    /// Number of unfinished tasks beside the icon (hidden when there are none).
    private func updateStatusCount() {
        guard let button = statusItem.button else { return }
        let count = store.openTasks.count
        if count == 0 {
            button.title = ""
            button.imagePosition = .imageOnly
        } else {
            button.imagePosition = .imageLeading
            button.attributedTitle = NSAttributedString(string: " \(count)", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium),
                .baselineOffset: 0.5,
            ])
        }
        button.toolTip = count == 0 ? "Spark (⌥Space)" : "Spark: \(count) unfinished (⌥Space)"
    }

    private func wireStore() {
        countObserver = store.$tasks
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateStatusCount() }
        notifications.configure()
        store.onTasksChanged = { [weak self] tasks in self?.notifications.reschedule(tasks) }
        store.onRemindersCleared = { [weak self] id in self?.notifications.clearDelivered(for: id) }
        // Sounds play the instant the store records the event. Haptics come from the press itself
        // (see PressActions), so they can adapt to physical trackpad clicks.
        store.onStarted = { _, reward in RewardSounds.playStart(reward) }
        store.onFinished = { _ in RewardSounds.play(.done) }
        store.onIgnited = { _ in
            RewardSounds.play(.ignited)
            Haptics.play(Haptics.ignited)
        }
        notifications.recapProvider = { [weak self] in self?.store.recap() }
        notifications.onResponse = { [weak self] action, id in
            guard let self else { return }
            let route = NotificationManager.route(action: action, taskID: id, tasks: self.store.tasks, now: Date(),
                                                  shortMinutes: self.settings.snoozeMinutes,
                                                  morningHour: self.settings.defaultHour)
            switch route {
            case .start(let id): _ = self.store.start(id)
            case .done(let id): self.store.complete(id)
            case .extend(let id): self.store.extend(id, by: NotificationManager.extendBy)
            case .snooze(let id, let date): self.store.snooze(id, until: date)
            case .open: self.showPanel()
            case .alreadyDone, .gone:
                // An old notification: clear it and say what happened instead of silently doing nothing.
                if let id { self.notifications.clearDelivered(for: id) }
                self.showPanel()
                self.focus.notice = route == .alreadyDone ? "Already done ✓ That was an old reminder"
                                                          : "That task was deleted"
            }
        }
        store.refreshReminders()

        // Reminder settings changed → re-label actions and rebuild the queue.
        settingsObserver = settings.objectWillChange
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.notifications.registerCategories()
                self.store.refreshReminders()
            }
    }

    // MARK: Full-screen board

    func openDashboard(settings toSettings: Bool = false) {
        closePanel()
        let window = dashboardWindow ?? makeDashboardWindow()
        dashboardWindow = window
        // Show in the Dock and app switcher while the board is open.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        dashboardState.focusToken &+= 1
        if toSettings { dashboardState.showSettings = true }
    }

    @objc func openSettingsFromMenu(_ sender: Any?) { openDashboard(settings: true) }

    private func makeDashboardWindow() -> NSWindow {
        // A large, centered window (about 85% of the screen); full screen is one click away.
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = NSSize(width: (visible.width * 0.85).rounded(), height: (visible.height * 0.85).rounded())
        let frame = NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                           width: size.width, height: size.height)
        let window = NSWindow(contentRect: frame,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Spark"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.02, green: 0.024, blue: 0.035, alpha: 1)
        window.collectionBehavior = [.fullScreenPrimary]
        window.minSize = NSSize(width: 720, height: 520)
        let host = NSHostingView(rootView: DashboardView(store: store, state: dashboardState))
        // Let the window, not SwiftUI's ideal size, decide the frame (otherwise full screen is blocked).
        host.sizingOptions = []
        window.contentView = host
        window.setFrame(frame, display: false)
        window.delegate = self
        return window
    }

    // MARK: Welcome tour

    func showWelcome() {
        closePanel()
        let window = welcomeWindow ?? makeWelcomeWindow()
        welcomeWindow = window
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWelcomeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Welcome to Spark"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.02, green: 0.024, blue: 0.035, alpha: 1)
        let host = NSHostingView(rootView: WelcomeView { [weak self] in self?.finishWelcome() })
        host.sizingOptions = []      // keep the window at 640×560 (the title bar is see-through)
        window.contentView = host
        window.delegate = self
        return window
    }

    /// "Get Started": close the tour and drop the panel down from the menu bar, so it's clear where Spark lives.
    private func finishWelcome() {
        welcomeWindow?.close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self.showPanel() }
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === welcomeWindow {
            welcomeWindow = nil      // a fresh tour (from page 1) next time
            if dashboardWindow?.isVisible != true { NSApp.setActivationPolicy(.accessory) }
            return
        }
        guard (notification.object as? NSWindow) === dashboardWindow else { return }
        dashboardState.showSettings = false
        // Back to a menu-bar-only app.
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: Panel

    @objc func togglePanel(_ sender: Any?) {
        isShown ? closePanel() : showPanel()
    }

    func showPanel() {
        NSApp.activate()
        fitPanel(immediately: true)
        if !panel.isVisible {
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) { panelState.isOpen = false }
        }
        panel.makeKeyAndOrderFront(nil)
        statusItem.button?.highlight(true)
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.62)) { self.panelState.isOpen = true }
        }
        focus.token &+= 1
        installMonitors()
    }

    func closePanel() {
        guard panel.isVisible else { return }
        removeMonitors()
        statusItem.button?.highlight(false)
        withAnimation(.easeIn(duration: 0.16)) { panelState.isOpen = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self, !self.panelState.isOpen else { return }
            self.panel.orderOut(nil)
        }
    }

    /// Sizes the window to the card (plus shadow margins) and pins it under the menu bar icon.
    /// Growing happens right away; shrinking waits so the closing animation isn't clipped.
    private func fitPanel(immediately: Bool = false) {
        guard let button = statusItem.button, let buttonWindow = button.window else { return }
        let fitting = host.fittingSize
        let current = panel.frame.size
        let apply = { [weak self] in
            guard let self else { return }
            let size = self.host.fittingSize
            let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
            let visible = (buttonWindow.screen ?? NSScreen.main)?.visibleFrame ?? .zero
            let m = GlassPanelRoot.margins
            var x = anchor.midX - size.width / 2
            x = min(max(x, visible.minX - m.leading + 6), visible.maxX - size.width + m.trailing - 6)
            let top = anchor.minY - 2
            self.panel.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height),
                                display: true)
        }
        pendingShrink?.cancel()
        if immediately || !panel.isVisible || fitting.height >= current.height {
            apply()
        } else {
            let work = DispatchWorkItem(block: apply)
            pendingShrink = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
        }
    }

    private func installMonitors() {
        if keyMonitor == nil {
            // Escape closes the panel even while the text field has focus.
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return event }
                MainActor.assumeIsolated { self?.closePanel() }
                return nil
            }
        }
        if clickMonitor == nil {
            // Clicking anywhere outside Spark closes it, like a menu.
            clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated { self?.closePanel() }
            }
        }
    }

    private func removeMonitors() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        keyMonitor = nil
        clickMonitor = nil
    }
}

extension Notification.Name {
    /// Posted by Settings to replay the welcome tour.
    static let sparkShowWelcome = Notification.Name("SparkShowWelcome")
}
