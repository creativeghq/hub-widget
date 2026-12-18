import SwiftUI
import WidgetKit

@MainActor
final class QuickLeadModel: ObservableObject {
    @Published var draft = LeadDraft()
    @Published var hasFollowUp = false
    @Published var followUp = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
    @Published var busy = false
    @Published var error: String?

    /// Saves through the platform, then confirms with a Mac notification that opens the Leads tab.
    func save(delegate: AppDelegate, close: () -> Void) async {
        guard let key = HubStore.rememberedKey else {
            error = "Connect this Mac first: Settings… → paste your kai_ key."
            return
        }
        var lead = draft
        lead.followUp = hasFollowUp ? followUp : nil
        busy = true
        defer { busy = false }
        do {
            let path = try await PulseClient(apiKey: key).createLead(lead)
            await delegate.confirm(title: "Lead added", body: lead.name, path: path)
            WidgetCenter.shared.reloadAllTimelines()
            draft = LeadDraft()
            hasFollowUp = false
            error = nil
            close()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct QuickLeadView: View {
    @ObservedObject var delegate: AppDelegate
    @StateObject private var model = QuickLeadModel()
    let close: () -> Void
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            PageBar(title: "New Lead", back: { delegate.panelMode = .home }) {
                Button("Open Leads") { NSWorkspace.shared.open(HubStore.appURL("/crm?tab=leads")!); close() }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    person.card()
                    request.card()
                    followUp.card()
                    if let error = model.error { ErrorNote(text: error) }
                }
                .padding(14)
            }
            .scrollIndicators(.never)
            HStack(spacing: 8) {
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                Button("Cancel", role: .cancel) { close() }.buttonStyle(GlassButtonStyle())
                Button("Add lead") { Task { await model.save(delegate: delegate, close: close) } }
                    .buttonStyle(SolidButtonStyle()).keyboardShortcut(.defaultAction)
                    .disabled(model.busy || !model.draft.isValid)
            }
            .padding(14)
        }
        .onAppear { nameFocused = true }
    }

    private var person: some View {
        VStack(spacing: 0) {
            FieldRow(label: "Name") { TextField("", text: $model.draft.name, prompt: Text("Required")).focused($nameFocused) }
            RowDivider()
            FieldRow(label: "Phone") { TextField("", text: $model.draft.phone) }
            RowDivider()
            FieldRow(label: "Email") { TextField("", text: $model.draft.email) }
            RowDivider()
            FieldRow(label: "Company") { TextField("", text: $model.draft.company) }
        }
    }

    private var request: some View {
        VStack(spacing: 0) {
            TextField("", text: $model.draft.request, prompt: Text("What do they want?"), axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(3...5).padding(12)
            RowDivider()
            FieldRow(label: "Est. Value") { TextField("", text: $model.draft.value, prompt: Text("€")) }
        }
    }

    private var followUp: some View {
        VStack(spacing: 0) {
            FieldRow(label: "Came In By") {
                HStack(spacing: 4) {
                    Spacer()
                    Picker("Came In By", selection: $model.draft.source) {
                        ForEach(LeadDraft.sources, id: \.key) { Text($0.label).tag($0.key) }
                    }
                    .labelsHidden().buttonStyle(.plain).fixedSize()
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary).allowsHitTesting(false)
                }
            }
            RowDivider()
            FieldRow(label: "Follow Up") {
                HStack {
                    Spacer()
                    if model.hasFollowUp {
                        DatePicker("Follow Up", selection: $model.followUp, displayedComponents: .date).labelsHidden().datePickerStyle(.field)
                    }
                    Toggle("Follow Up", isOn: $model.hasFollowUp).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }
        }
    }
}
