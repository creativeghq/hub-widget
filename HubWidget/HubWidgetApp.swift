import SwiftUI
import AppKit
import WidgetKit
import UserNotifications
import ServiceManagement
import Sparkle

@main
struct HubWidgetApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    // The menu-bar icon and its panel are AppKit (AppDelegate): a MenuBarExtra cannot be opened from code,
    // and the widget's "+ Lead" has to open the panel at the lead form.
    var body: some Scene {
        Settings { EmptyView() }
    }
}

/// Lives in the menu bar: shows platform notifications as native macOS banners, opens links the
/// widget hands it, keeps itself up to date, and hosts the setup window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var unread = 0 { didSet { updateIcon() } }
    @Published var panelMode = PanelMode.home
    @Published var panelTab = PanelTab(rawValue: UserDefaults.standard.string(forKey: "panelTab") ?? "") ?? .notifications {
        didSet { UserDefaults.standard.set(panelTab.rawValue, forKey: "panelTab") }
    }
    let quickFill = QuickFillModel()
    @Published var recent: [PlatformNotification] = []
    @Published var lastError: String?

    let updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    private var window: NSWindow?
    private var statusItem: NSStatusItem?
    private lazy var panel = GlassPanel(content: PanelView(delegate: self))
    private var outsideClicks: Any?
    private var timer: Timer?
    static let pollInterval: TimeInterval = 60

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        setUpStatusItem()
        if let key = HubStore.rememberedKey, HubStore.appKey != key {
            HubStore.publishAppKey(key)
            WidgetCenter.shared.reloadAllTimelines()
        }
        if HubStore.rememberedKey == nil { showSetup() }
        startPolling()
        reloadWidgetsAfterUpdate()
    }

    /// Asks only. Restarting chronod or re-registering the app from here removed placed widgets in 1.4.10.
    private func reloadWidgetsAfterUpdate() {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        guard let build, HubStore.defaults.string(forKey: "reloadedBuild") != build else { return }
        HubStore.defaults.set(build, forKey: "reloadedBuild")
        WidgetCenter.shared.reloadAllTimelines()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSetup()
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme == "hubwidget", url.host == "new-lead" { showQuickLead() } else { DeepLink.open(url) }
        }
    }

    // MARK: Menu-bar panel

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        statusItem = item
        updateIcon()
        panel.onClose = { [weak self] in self?.closePanel() }
        // Going to another app closes it, the way a menu does.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            MainActor.assumeIsolated { self?.closePanel() }
        }
    }

    /// The MH mark (a template image, so macOS tints it for light and dark menu bars) plus the unread count.
    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let mark = NSImage(named: "MenuBarIcon")
        mark?.isTemplate = true
        mark?.accessibilityDescription = "Hub"
        button.image = mark
        button.imagePosition = .imageLeading
        button.title = unread > 0 ? " \(unread)" : ""
    }

    @objc private func togglePanel() {
        if panel.isVisible { closePanel() } else { openPanel(.home) }
    }

    func openPanel(_ mode: PanelMode) {
        panelMode = mode
        guard !panel.isVisible, let button = statusItem?.button else { return }
        quickFill.opened(over: NSWorkspace.shared.frontmostApplication)
        panel.show(under: button)
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePanel() }
        }
    }

    func closePanel() {
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        panel.orderOut(nil)
        panelMode = .home
    }

    func checkForUpdates() { updater.checkForUpdates(nil) }

    /// The widget's "+ Lead": the panel drops down from the menu bar at the lead form.
    func showQuickLead() { openPanel(.newLead) }

    /// A local confirmation banner; clicking it opens `path` on the platform.
    func confirm(title: String, body: String, path: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["path": path]
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func showSetup() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(delegate: self)))
            w.title = "Hub Widget"
            w.setContentSize(NSSize(width: 580, height: 640))
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: Notifications

    func startPolling() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.poll() }
        }
        Task { await poll() }
    }

    func requestNotificationPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func poll() async {
        guard HubStore.notificationsEnabled, let key = HubStore.rememberedKey else { return }
        do {
            let feed = try await PulseClient(apiKey: key).notifications(since: HubStore.notificationCursor)
            HubStore.notificationCursor = feed.cursor ?? HubStore.notificationCursor
            lastError = nil
            guard !feed.notifications.isEmpty else { return }
            for n in feed.notifications { await post(n) }
            recent = Array((feed.notifications.reversed() + recent).prefix(8))
            unread += feed.notifications.count
            // Something happened on the platform: refresh the widgets now instead of in 15 minutes.
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func post(_ n: PlatformNotification) async {
        let content = UNMutableNotificationContent()
        content.title = n.title ?? "Hub"
        if let area = SectionStyle.label(n.category) { content.subtitle = area }
        if let body = n.body { content.body = body }
        content.sound = .default
        content.threadIdentifier = n.category ?? n.type ?? "hub"
        if let url = n.actionUrl { content.userInfo = ["path": url] }
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: n.id, content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let path = response.notification.request.content.userInfo["path"] as? String
        await MainActor.run {
            unread = max(0, unread - 1)
            if let url = DeepLink.webURL(path) { NSWorkspace.shared.open(url) }
        }
    }

    // MARK: Login item

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                lastError = "Could not change Open at login: \(error.localizedDescription)"
            }
            objectWillChange.send()
        }
    }
}
