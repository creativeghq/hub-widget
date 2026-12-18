import AppKit
import CoreGraphics

/// Puts text where the cursor is in another app: copy, bring that app forward, press ⌘V, restore the clipboard.
@MainActor
enum Paster {
    enum Outcome { case pasted, copied }

    /// macOS lists this under Privacy & Security → Accessibility. It allows sending keys, not reading other apps.
    static var allowed: Bool {
        let now = CGPreflightPostEventAccess()
        if now { UserDefaults.standard.set(true, forKey: "pasteWasAllowed") }
        return now
    }

    /// The permission belongs to one exact build, so an update can leave it switched on but not working.
    static var resetByUpdate: Bool { !allowed && UserDefaults.standard.bool(forKey: "pasteWasAllowed") }

    static func askPermission() {
        guard !CGRequestPostEventAccess() else { return }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    static func put(_ text: String, into app: NSRunningApplication?) async -> Outcome {
        let board = NSPasteboard.general
        let paste = allowed && app?.isTerminated == false
        let saved = paste ? snapshot(board) : []
        board.clearContents()
        board.setString(text, forType: .string)
        let ours = board.changeCount
        guard paste, let app else { return .copied }

        NSApp.yieldActivation(to: app)
        app.activate()
        for _ in 0..<40 where NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier {
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return .copied }
        // The window needs a moment after activation to give the cursor back to its field.
        try? await Task.sleep(for: .milliseconds(120))
        pressCommandV()

        // The other app reads the clipboard after the key arrives; restoring at once would paste the old text.
        try? await Task.sleep(for: .milliseconds(700))
        if board.changeCount == ours, !saved.isEmpty {
            board.clearContents()
            board.writeObjects(saved)
        }
        return .pasted
    }

    private static func snapshot(_ board: NSPasteboard) -> [NSPasteboardItem] {
        (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
    }

    private static func pressCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let key = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down) // 9 = V
            key?.flags = .maskCommand
            key?.post(tap: .cghidEventTap)
        }
    }
}
