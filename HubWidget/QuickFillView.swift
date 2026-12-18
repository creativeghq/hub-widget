import SwiftUI
import AppKit

@MainActor
final class QuickFillModel: ObservableObject {
    enum Page { case search, document(String), blanks(MessageTemplate), editor(MessageTemplate) }

    @Published var page = Page.search
    @Published var query = ""
    @Published var templates: [MessageTemplate] = []
    @Published var hits: [KnowledgeHit] = []
    @Published var document: KnowledgeDocument?
    @Published var searching = false
    @Published var error: String?
    @Published var message: String?
    @Published private(set) var target: NSRunningApplication?

    private var client: PulseClient? { HubStore.rememberedKey.map { PulseClient(apiKey: $0) } }
    var connected: Bool { client != nil }

    func noteTarget(_ app: NSRunningApplication?) {
        target = app?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : app
        message = nil
    }

    var shownTemplates: [MessageTemplate] {
        let words = QuickFillText.words(query)
        guard !words.isEmpty else { return templates }
        return Array(templates.filter { QuickFillText.matches("\($0.name) \($0.body)", words) }.prefix(5))
    }

    func loadTemplates() async {
        guard let client else { return }
        do { templates = try await client.messageTemplates() } catch { self.error = error.localizedDescription }
    }

    /// Runs per keystroke; the view cancels the previous run.
    func search() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        error = nil
        guard q.count > 1, let client else { hits = []; searching = false; return }
        searching = true
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        do {
            let found = try await client.searchKnowledge(q)
            guard !Task.isCancelled else { return }
            hits = found
        } catch {
            guard !Task.isCancelled else { return }
            hits = []
            self.error = error.localizedDescription
        }
        searching = false
    }

    func open(_ id: String) async {
        document = nil
        error = nil
        page = .document(id)
        do {
            let doc = try await client?.knowledgeDocument(id)
            if case .document(id) = page { document = doc }
        } catch { self.error = error.localizedDescription }
    }

    func pick(_ t: MessageTemplate, delegate: AppDelegate) {
        if t.blanks.isEmpty { use(t.body, template: t, delegate: delegate) } else { page = .blanks(t) }
    }

    func use(_ text: String, template: MessageTemplate? = nil, delegate: AppDelegate) {
        if let id = template?.id, let client { Task { await client.countTemplateUse(id) } }
        let app = target
        let willPaste = Paster.allowed && app != nil
        if willPaste { delegate.closePanel() }
        Task {
            let outcome = await Paster.put(text, into: app)
            if template != nil { page = .search }
            if outcome == .copied {
                message = "Copied. Press ⌘V where you need it."
                if willPaste { await delegate.confirm(title: "Text copied", body: "Press ⌘V to paste it.", path: "/") }
            }
        }
    }

    func save(_ t: MessageTemplate) async {
        error = nil
        do {
            try await client?.saveTemplate(t)
            await loadTemplates()
            page = .search
        } catch { self.error = error.localizedDescription }
    }

    func delete(_ t: MessageTemplate) async {
        guard let id = t.id else { return }
        do {
            try await client?.deleteTemplate(id)
            await loadTemplates()
            page = .search
        } catch { self.error = error.localizedDescription }
    }
}

/// Search the knowledge base and templates; a click puts the text where the cursor was.
struct QuickFillView: View {
    @ObservedObject var model: QuickFillModel
    @ObservedObject var delegate: AppDelegate
    @FocusState private var searchFocused: Bool
    @State private var canPaste = Paster.allowed

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !model.connected {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Connect this Mac to search your knowledge base.").foregroundStyle(.secondary)
                    Button("Settings…") { delegate.closePanel(); delegate.showSetup() }
                }
                .padding(12)
                Spacer()
            } else {
                switch model.page {
                case .search: search
                case .document: DocumentLines(model: model) { model.use($0, delegate: delegate) }
                case .blanks(let t): BlanksForm(template: t, back: back) { model.use($0, template: t, delegate: delegate) }
                case .editor(let t): TemplateEditor(model: model, draft: t, back: back)
                }
                footer
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await model.loadTemplates() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in canPaste = Paster.allowed }
    }

    private func back() { model.error = nil; model.page = .search }

    private var search: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                TextField("Search knowledge base and templates", text: $model.query)
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                Button { model.page = .editor(MessageTemplate(id: nil, name: "", body: "", shared: false, mine: true)) } label: { Image(systemName: "plus") }
                    .help("New template")
            }
            .padding(10)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let error = model.error { Text(error).font(.callout).foregroundStyle(.red).padding(12) }
                    if !model.shownTemplates.isEmpty { SectionTitle("Templates") }
                    ForEach(model.shownTemplates) { t in templateRow(t) }
                    if model.query.count > 1 {
                        SectionTitle("Knowledge Base")
                        ForEach(model.hits) { hit in hitRow(hit) }
                        if model.hits.isEmpty, model.error == nil {
                            Text(model.searching ? "Searching…" : "Nothing found. Try fewer or different words.")
                                .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 12)
                        }
                    } else if model.templates.isEmpty {
                        Text("Type to search your knowledge base, then click a line to fill it in. Texts you write often can be saved with +.")
                            .font(.callout).foregroundStyle(.secondary).padding(12)
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .onAppear { searchFocused = true }
        .task(id: model.query) { await model.search() }
    }

    private func templateRow(_ t: MessageTemplate) -> some View {
        HStack(alignment: .top) {
            Button { model.pick(t, delegate: delegate) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(t.name).font(.callout.weight(.medium)).lineLimit(1)
                        if t.shared { Text("Team").font(.caption2).foregroundStyle(.secondary) }
                    }
                    Text(t.body).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if t.mine == true {
                Button { model.page = .editor(t) } label: { Image(systemName: "pencil") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Edit template")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
    }

    private func hitRow(_ hit: KnowledgeHit) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { Task { await model.open(hit.docId) } } label: {
                HStack(spacing: 6) {
                    Text(hit.title).font(.callout.weight(.semibold)).lineLimit(1)
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open the document")
            ForEach(Array(hit.lines.enumerated()), id: \.offset) { _, line in
                FillLineRow(line: line) { model.use($0, delegate: delegate) }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
            HStack(spacing: 8) {
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                Spacer()
                if !canPaste { Button("Allow") { Paster.askPermission() }.controlSize(.small) }
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
        }
    }

    private var status: String {
        if let message = model.message { return message }
        if !canPaste, Paster.resetByUpdate {
            return "The update reset the permission. Click Allow, remove Hub Widget from the list with −, then click Allow again."
        }
        if !canPaste { return "Clicking copies the text. Allow Hub Widget in Accessibility to fill it in for you." }
        if let name = model.target?.localizedName { return "Fills where your cursor is in \(name)." }
        return "Clicking copies the text."
    }
}

private struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 2)
    }
}

private struct BackHeader: View {
    let title: String
    let back: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Button(action: back) { Image(systemName: "chevron.left").contentShape(Rectangle()) }.buttonStyle(.plain).help("Back")
            Text(title).font(.callout.weight(.semibold)).lineLimit(1)
        }
        .padding(10)
    }
}

/// One line; each part is its own button, and All takes the whole line.
struct FillLineRow: View {
    let line: FillLine
    let use: (String) -> Void

    var body: some View {
        if line.kind == "line" {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                ForEach(Array(line.parts.enumerated()), id: \.offset) { _, part in
                    if let label = part.label { Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                    Button { use(part.text) } label: {
                        Text(part.text).font(.callout).multilineTextAlignment(.leading).lineLimit(4).contentShape(Rectangle())
                    }
                    .buttonStyle(FillButtonStyle())
                    .help("Fill this")
                }
                if line.parts.count > 1 || line.parts.first?.label != nil {
                    Spacer(minLength: 0)
                    Button("All") { use(line.text) }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).help("Fill the whole line")
                }
            }
        } else {
            Text(line.text).font(line.kind == "heading" ? .callout.weight(.semibold) : .caption)
                .foregroundStyle(line.kind == "heading" ? .primary : .secondary)
                .padding(.top, 4)
        }
    }
}

private struct FillButtonStyle: ButtonStyle {
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Color.accentColor.opacity(over ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 4))
            .onHover { over = $0 }
    }
}

private struct DocumentLines: View {
    @ObservedObject var model: QuickFillModel
    let use: (String) -> Void
    @State private var find = ""

    var body: some View {
        let words = QuickFillText.words(find)
        let lines = (model.document?.lines ?? []).filter { words.isEmpty || QuickFillText.matches($0.text, words) }
        VStack(alignment: .leading, spacing: 0) {
            BackHeader(title: model.document?.title ?? "Opening…") { model.error = nil; model.page = .search }
            TextField("Find in this document", text: $find).textFieldStyle(.roundedBorder).padding(.horizontal, 10).padding(.bottom, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if let error = model.error { Text(error).font(.callout).foregroundStyle(.red) }
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in FillLineRow(line: line, use: use) }
                    if model.document != nil, lines.isEmpty { Text("No line matches that.").font(.callout).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
    }
}

private struct BlanksForm: View {
    let template: MessageTemplate
    let back: () -> Void
    let use: (String) -> Void
    @State private var values: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BackHeader(title: template.name, back: back)
            Form {
                ForEach(template.blanks, id: \.self) { name in
                    TextField(name.replacingOccurrences(of: "_", with: " ").capitalized,
                              text: Binding(get: { values[name] ?? "" }, set: { values[name] = $0 }))
                }
            }
            .formStyle(.grouped)
            Button("Fill") { use(template.filled(values)) }.keyboardShortcut(.defaultAction).padding(12)
        }
    }
}

private struct TemplateEditor: View {
    @ObservedObject var model: QuickFillModel
    @State var draft: MessageTemplate
    let back: () -> Void
    @State private var busy = false
    @State private var confirming = false

    private var complete: Bool { HubStore.nonEmpty(draft.name) != nil && HubStore.nonEmpty(draft.body) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BackHeader(title: draft.id == nil ? "New Template" : "Edit Template", back: back)
            VStack(alignment: .leading, spacing: 8) {
                TextField("Name", text: $draft.name).textFieldStyle(.roundedBorder)
                TextEditor(text: $draft.body).font(.callout).frame(minHeight: 150)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.15)))
                Text("{first_name}, {name} and {email} are filled in for you in the Inbox, and asked for here.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Share with my team", isOn: $draft.shared)
                if let error = model.error { Text(error).font(.caption).foregroundStyle(.red) }
                HStack {
                    Button("Save") { run { await model.save(draft) } }.keyboardShortcut(.defaultAction).disabled(busy || !complete)
                    Spacer()
                    if draft.id != nil {
                        Button(confirming ? "Click again to delete" : "Delete", role: .destructive) {
                            if confirming { run { await model.delete(draft) } } else { confirming = true }
                        }
                        .disabled(busy)
                    }
                }
            }
            .padding(.horizontal, 12)
            Spacer(minLength: 0)
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task { await work(); busy = false }
    }
}
