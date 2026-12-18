import SwiftUI
import AppKit

@MainActor
final class QuickFillModel: ObservableObject {
    enum Page {
        case search, document(String), blanks(MessageTemplate), editor(MessageTemplate)
        var isSearch: Bool { if case .search = self { return true } else { return false } }
    }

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

    @Published private(set) var canPaste = Paster.allowed

    /// The panel opened over `app`, which is where a click puts the text.
    func opened(over app: NSRunningApplication?) {
        canPaste = Paster.allowed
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

    var body: some View {
        VStack(spacing: 0) {
            if model.connected {
                switch model.page {
                case .search: search
                case .document: DocumentLines(model: model, back: back) { model.use($0, delegate: delegate) }
                case .blanks(let t): BlanksForm(template: t, back: back) { model.use($0, template: t, delegate: delegate) }
                case .editor(let t): TemplateEditor(model: model, draft: t, back: back)
                }
            } else {
                EmptyNote(symbol: "key", title: "Connect This Mac", text: "Add your key to search your knowledge base and templates.")
                Button("Settings…") { delegate.closePanel(); delegate.showSetup() }.buttonStyle(SolidButtonStyle()).padding(.bottom, 40)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await model.loadTemplates() }
    }

    private func back() { model.error = nil; model.page = .search }
    private var searching: Bool { model.query.trimmingCharacters(in: .whitespaces).count > 1 }

    private var search: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                CapsuleField(prompt: "Search knowledge and templates", text: $model.query, busy: model.searching).focused($searchFocused)
                Button { model.page = .editor(MessageTemplate(id: nil, name: "", body: "", shared: false, mine: true)) } label: {
                    Image(systemName: "square.and.pencil")
                }
                .buttonStyle(RoundButtonStyle(size: 38)).help("New template")
            }
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 6)
            if !searching, model.templates.isEmpty, model.error == nil {
                EmptyNote(symbol: "text.magnifyingglass", title: "Search, Then Click",
                          text: "Find anything in your knowledge base and click a line to fill it in. Save the texts you write often as templates.")
            } else {
                results
            }
            TargetBar(model: model)
        }
        .onAppear { searchFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in searchFocused = true }
        .task(id: model.query) { await model.search() }
    }

    private var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if let error = model.error { ErrorNote(text: error) }
                if !model.shownTemplates.isEmpty {
                    SectionTitle("Templates")
                    ForEach(model.shownTemplates) { t in templateRow(t) }
                }
                if searching {
                    SectionTitle("Knowledge Base")
                    ForEach(model.hits) { hit in hitCard(hit) }
                    if model.hits.isEmpty, model.error == nil {
                        Text(model.searching ? "Searching…" : "Nothing found. Try fewer or different words.")
                            .font(.system(size: 13)).foregroundStyle(.secondary).padding(.horizontal, 4)
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
        }
        .scrollIndicators(.never)
    }

    private func templateRow(_ t: MessageTemplate) -> some View {
        Button { model.pick(t, delegate: delegate) } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(t.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if t.shared {
                        Image(systemName: "person.2.fill").font(.system(size: 10)).foregroundStyle(.secondary).help("Shared with your team")
                    }
                }
                Text(t.body).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
            }
            .padding(.trailing, t.mine == true ? 30 : 0)
        }
        .buttonStyle(CardButtonStyle())
        .overlay(alignment: .topTrailing) {
            if t.mine == true {
                Button { model.page = .editor(t) } label: { Image(systemName: "pencil") }
                    .buttonStyle(RoundButtonStyle(size: 26)).padding(8).help("Edit template")
            }
        }
    }

    private func hitCard(_ hit: KnowledgeHit) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { Task { await model.open(hit.docId) } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(hit.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open the document")
            ForEach(Array(hit.lines.enumerated()), id: \.offset) { _, line in
                FillLineRow(line: line) { model.use($0, delegate: delegate) }
            }
        }
        .padding(12)
        .card()
    }
}

/// Where a click lands, with that app's own icon, or the one permission still missing.
private struct TargetBar: View {
    @ObservedObject var model: QuickFillModel

    var body: some View {
        HStack(spacing: 10) {
            if let icon = model.target?.icon, model.canPaste {
                Image(nsImage: icon).resizable().frame(width: 22, height: 22)
            } else {
                Image(systemName: model.canPaste ? "doc.on.clipboard" : "hand.raised.fill").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Text(status).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if !model.canPaste { Button("Allow") { Paster.askPermission() }.buttonStyle(SolidButtonStyle()) }
        }
        .padding(.leading, 14).padding(.trailing, model.canPaste ? 14 : 7).padding(.vertical, 7).frame(minHeight: 46)
        .raised(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 10).padding(.bottom, 10).padding(.top, 6)
    }

    private var status: String {
        if let message = model.message { return message }
        if !model.canPaste {
            return Paster.resetByUpdate
                ? "The update reset the permission. Remove Hub Widget from the list with −, then allow it again."
                : "Allow Hub Widget to type for you. Until then, a click copies the text."
        }
        if let name = model.target?.localizedName { return "Fills where your cursor is in \(name)" }
        return "Clicking copies the text"
    }
}

/// One line; each part is its own button, and the last one takes the whole line.
struct FillLineRow: View {
    let line: FillLine
    let use: (String) -> Void
    @State private var over = false

    var body: some View {
        if line.kind == "line" {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                ForEach(Array(line.parts.enumerated()), id: \.offset) { _, part in
                    if let label = part.label { Text(label).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 6) }
                    Button { use(part.text) } label: {
                        Text(part.text).font(.system(size: 13)).multilineTextAlignment(.leading).lineLimit(4)
                    }
                    .buttonStyle(FillButtonStyle())
                    .help("Fill this")
                }
                Spacer(minLength: 0)
                if line.parts.count > 1 || line.parts.first?.label != nil {
                    Button { use(line.text) } label: { Image(systemName: "text.insert").font(.system(size: 11)).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).opacity(over ? 1 : 0.45)
                        .help("Fill the whole line").accessibilityLabel("Fill the whole line")
                }
            }
            // The first part's hover shape overhangs, so its text lines up with the title above.
            .padding(.leading, -6)
            .contentShape(Rectangle())
            .onHover { over = $0 }
        } else {
            Text(line.text).font(.system(size: line.kind == "heading" ? 13 : 11, weight: .semibold))
                .foregroundStyle(line.kind == "heading" ? .primary : .secondary)
                .padding(.top, 6)
        }
    }
}

private struct FillButtonStyle: ButtonStyle {
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Color.primary.opacity(configuration.isPressed ? 0.22 : over ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
            .onHover { over = $0 }
    }
}

private struct DocumentLines: View {
    @ObservedObject var model: QuickFillModel
    let back: () -> Void
    let use: (String) -> Void
    @State private var find = ""

    var body: some View {
        let words = QuickFillText.words(find)
        let lines = (model.document?.lines ?? []).filter { words.isEmpty || QuickFillText.matches($0.text, words) }
        VStack(spacing: 0) {
            PageBar(title: model.document?.title ?? "Opening…", back: back) { EmptyView() }
            CapsuleField(prompt: "Find in this document", text: $find, busy: model.document == nil && model.error == nil)
                .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let error = model.error { ErrorNote(text: error) }
                    if model.document != nil {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in FillLineRow(line: line, use: use) }
                            if lines.isEmpty { Text("No line matches that.").font(.system(size: 13)).foregroundStyle(.secondary) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10).card()
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
            }
            .scrollIndicators(.never)
            TargetBar(model: model)
        }
    }
}

private struct BlanksForm: View {
    let template: MessageTemplate
    let back: () -> Void
    let use: (String) -> Void
    @State private var values: [String: String] = [:]
    @FocusState private var focused: String?

    var body: some View {
        VStack(spacing: 0) {
            PageBar(title: template.name, back: back) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(spacing: 0) {
                        ForEach(template.blanks, id: \.self) { name in
                            if name != template.blanks.first { RowDivider() }
                            FieldRow(label: name.replacingOccurrences(of: "_", with: " ").capitalized) {
                                TextField("", text: Binding(get: { values[name] ?? "" }, set: { values[name] = $0 }))
                                    .focused($focused, equals: name)
                            }
                        }
                    }
                    .card()
                    SectionTitle("Preview")
                    Text(template.filled(values)).font(.system(size: 13)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12).card(level: 0.6)
                }
                .padding(14)
            }
            .scrollIndicators(.never)
            HStack {
                Spacer()
                Button("Fill") { use(template.filled(values)) }.buttonStyle(SolidButtonStyle()).keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .onAppear { focused = template.blanks.first }
    }
}

private struct TemplateEditor: View {
    @ObservedObject var model: QuickFillModel
    @State var draft: MessageTemplate
    let back: () -> Void
    @State private var busy = false
    @State private var confirming = false
    @FocusState private var nameFocused: Bool

    private var complete: Bool { HubStore.nonEmpty(draft.name) != nil && HubStore.nonEmpty(draft.body) != nil }

    var body: some View {
        VStack(spacing: 0) {
            PageBar(title: draft.id == nil ? "New Template" : "Edit Template", back: back) {
                if draft.id != nil {
                    Button(confirming ? "Click again to delete" : "Delete", role: .destructive) {
                        if confirming { run { await model.delete(draft) } } else { confirming = true }
                    }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(.red).disabled(busy)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                FieldRow(label: "Name") { TextField("", text: $draft.name, prompt: Text("Delivery Times")).focused($nameFocused) }.card()
                TextEditor(text: $draft.body).font(.system(size: 13)).scrollContentBackground(.hidden).scrollIndicators(.never)
                    .padding(.horizontal, 7).padding(.vertical, 10).frame(maxHeight: .infinity).card()
                Text("{first_name}, {name} and {email} are filled in for you in the Inbox, and asked for here.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
                HStack {
                    Text("Share with my team").font(.system(size: 13))
                    Spacer()
                    Toggle("Share with my team", isOn: $draft.shared).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                .padding(.horizontal, 12).frame(height: 36).card()
                if let error = model.error { ErrorNote(text: error) }
            }
            .padding(14)
            HStack(spacing: 8) {
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel, action: back).buttonStyle(GlassButtonStyle())
                Button("Save") { run { await model.save(draft) } }
                    .buttonStyle(SolidButtonStyle()).keyboardShortcut(.defaultAction).disabled(busy || !complete)
            }
            .padding([.horizontal, .bottom], 14)
        }
        .onAppear { nameFocused = draft.id == nil }
    }

    private func run(_ work: @escaping () async -> Void) {
        busy = true
        Task { await work(); busy = false }
    }
}
