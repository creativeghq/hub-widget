import SwiftUI
import AppKit

/// Stands in for the app's delegate, which needs Sparkle.
@MainActor
final class AppDelegate: ObservableObject {
    @Published var unread = 3
    @Published var panelMode = PanelMode.home
    @Published var panelTab = PanelTab.notifications
    @Published var recent: [PlatformNotification] = []
    @Published var lastError: String?
    let quickFill = QuickFillModel()
    func openPanel(_ mode: PanelMode) {}
    func closePanel() {}
    func showSetup() {}
    func checkForUpdates() {}
    func confirm(title: String, body: String, path: String) async {}
}

private struct Desktop: View {
    var body: some View {
        LinearGradient(colors: [.orange, .pink, .indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(Circle().fill(.yellow).frame(width: 220).offset(x: -90, y: 60))
    }
}

/// Photographs the real panel over a colourful desktop with sample data, then pastes into TextEdit for real.
@main
struct RenderPanel {
    @MainActor
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        HubStore.rememberedKey = "kai_preview"
        let full = NSScreen.main!.frame
        let desktop = NSWindow(contentRect: full, styleMask: [.borderless], backing: .buffered, defer: false)
        desktop.isReleasedWhenClosed = false
        desktop.level = .floating
        desktop.contentView = NSHostingView(rootView: Desktop())
        desktop.orderFrontRegardless()

        for (look, name) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            app.appearance = NSAppearance(named: name)
            for page in ["empty", "notifications", "search", "document", "blanks", "editor", "lead"] {
                try await draw(page, look: look, screen: full)
            }
        }
        desktop.close()
        try await pasteCheck()
        exit(0)
    }

    @MainActor
    private static func draw(_ page: String, look: String, screen: NSRect) async throws {
        let lines = [FillLine(kind: "line", parts: [.init(text: "GR16 0110 1250 0000", label: "IBAN")], text: "IBAN: GR16"),
                     FillLine(kind: "line", parts: [.init(text: "60x60", label: nil), .init(text: "Matt", label: nil), .init(text: "€24.00", label: nil)], text: "60x60 | Matt | €24.00")]
        let template = MessageTemplate(id: "1", name: "Delivery Times", body: "Hi {first_name}, we deliver in five days.", shared: true, mine: true)
        let delegate = AppDelegate()
        let model = delegate.quickFill
        model.opened(over: NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" })
        if page == "lead" { delegate.panelMode = .newLead } else if !["empty", "notifications"].contains(page) { delegate.panelTab = .quickFill }
        switch page {
        case "document": model.page = .document("d")
        case "blanks": model.page = .blanks(template)
        case "editor": model.page = .editor(template)
        default: break
        }
        if page == "notifications" {
            let at = ISO8601DateFormatter().string(from: Date(timeIntervalSinceNow: -5400))
            delegate.recent = [("1", "quotes", "Quote accepted", "Sample Customer accepted quote 1042."),
                               ("2", "tasks", "Task overdue", "Call back about the bathroom tiles."),
                               ("3", "inbox", "New conversation", "A visitor asked about delivery times.")].map {
                PlatformNotification(id: $0.0, type: nil, title: $0.2, body: $0.3, actionUrl: nil, createdAt: at, category: $0.1)
            }
        }
        let panel = GlassPanel(content: PanelView(delegate: delegate))
        panel.setFrameOrigin(NSPoint(x: 120, y: 60))
        panel.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .seconds(2))
        if page == "search" { model.query = "delivery" }
        try await Task.sleep(for: .milliseconds(1200))
        // The sample key is refused, so the sample data goes in after the calls have failed.
        for _ in 0..<40 where page == "search" && model.searching { try await Task.sleep(for: .milliseconds(250)) }
        model.error = nil
        model.searching = false
        model.templates = [template]
        model.hits = [KnowledgeHit(docId: "d", title: "Company Details", categoryName: nil, lines: lines)]
        model.document = KnowledgeDocument(id: "d", title: "Company Details", lines: lines)
        try await Task.sleep(for: .milliseconds(500))
        let f = panel.frame.insetBy(dx: -40, dy: -40)
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-x", "-R", "\(Int(f.minX)),\(Int(screen.height - f.maxY)),\(Int(f.width)),\(Int(f.height))", "panel-\(page)-\(look).png"]
        try shot.run()
        shot.waitUntilExit()
        panel.orderOut(nil)
    }

    @MainActor
    private static func pasteCheck() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("paste.txt")
        try "".write(to: file, atomically: true, encoding: .utf8)
        let editor = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        let target = try await NSWorkspace.shared.open([file], withApplicationAt: editor, configuration: .init())
        try await Task.sleep(for: .seconds(5))
        let board = NSPasteboard.general
        board.clearContents()
        board.setString("mine", forType: .string)
        // As in the app: the panel holds the keyboard while TextEdit stays in front.
        let panel = GlassPanel(content: PanelView(delegate: AppDelegate()))
        panel.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .seconds(1))
        print("front app with the panel open:", NSWorkspace.shared.frontmostApplication?.localizedName ?? "none", "panel has keyboard:", panel.isKeyWindow)
        panel.orderOut(nil)
        print("permission:", Paster.allowed, "outcome:", await Paster.put("from Quick Fill", into: target))
        print("clipboard after:", board.string(forType: .string) ?? "nothing")
        let shot = Process()
        shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        shot.arguments = ["-x", "panel-paste.png"]
        try shot.run()
        shot.waitUntilExit()
    }
}
