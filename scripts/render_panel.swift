import SwiftUI
import AppKit

/// Stands in for the app's delegate, which needs Sparkle.
@MainActor
final class AppDelegate: ObservableObject {
    func closePanel() {}
    func showSetup() {}
    func confirm(title: String, body: String, path: String) async {}
}

/// Draws the Quick Fill tab with sample data, then pastes into TextEdit for real.
@main
struct RenderPanel {
    @MainActor
    static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        HubStore.rememberedKey = "kai_preview"
        let lines = [FillLine(kind: "line", parts: [.init(text: "GR16 0110 1250 0000", label: "IBAN")], text: "IBAN: GR16"),
                     FillLine(kind: "line", parts: [.init(text: "60x60", label: nil), .init(text: "Matt", label: nil), .init(text: "€24.00", label: nil)], text: "60x60 | Matt | €24.00")]
        let template = MessageTemplate(id: "1", name: "Delivery Times", body: "Hi {first_name}, we deliver in five days.", shared: true, mine: true)
        let hit = KnowledgeHit(docId: "d", title: "Company Details", categoryName: nil, lines: lines)
        let pages: [(String, QuickFillModel.Page)] = [("search", .search), ("document", .document("d")), ("blanks", .blanks(template)), ("editor", .editor(template))]
        for (name, page) in pages {
            let model = QuickFillModel()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 440), styleMask: [.titled], backing: .buffered, defer: false)
            let view = NSHostingView(rootView: QuickFillView(model: model, delegate: AppDelegate()).frame(width: 360, height: 440).background(Color(nsColor: .windowBackgroundColor)))
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.makeKeyAndOrderFront(nil)
            model.page = page
            try await Task.sleep(for: .seconds(2))
            model.error = nil
            model.templates = [template]
            model.hits = [hit]
            model.document = KnowledgeDocument(id: "d", title: "Company Details", lines: lines)
            try await Task.sleep(for: .milliseconds(500))
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "panel-\(name).png"))
            window.close()
        }
        try await pasteCheck()
        exit(0)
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
        NSApp.activate(ignoringOtherApps: true)
        print("permission:", Paster.allowed, "outcome:", await Paster.put("from Quick Fill", into: target))
        print("clipboard after:", board.string(forType: .string) ?? "nothing")
        let ask = Process()
        ask.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        ask.arguments = ["-e", "tell application \"TextEdit\" to get text of document 1"]
        try ask.run()
        ask.waitUntilExit()
    }
}
