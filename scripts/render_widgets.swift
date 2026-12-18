import SwiftUI
import AppKit
import WidgetKit

private struct PreviewFamilyKey: EnvironmentKey {
    static let defaultValue = WidgetFamily.systemLarge
}

extension EnvironmentValues {
    var previewFamily: WidgetFamily {
        get { self[PreviewFamilyKey.self] }
        set { self[PreviewFamilyKey.self] = newValue }
    }
}

struct PreviewLink<Label: View>: View {
    let destination: URL
    @ViewBuilder let label: () -> Label

    var body: some View { label() }
}

/// Every section flagged at once: the most the attention list ever has to hold.
private let crowded: Pulse? = {
    func metric(_ key: String, _ label: String) -> [String: Any] {
        ["key": key, "label": label, "value": 12, "kind": "count", "tone": "attention"]
    }
    func section(_ key: String, _ title: String, _ metrics: [[String: Any]]) -> [String: Any] {
        let items = (1...4).map { ["title": "\(title) record \($0)", "subtitle": "Detail line", "tone": "attention", "url": "/\($0)"] }
        return ["key": key, "title": title, "status": "ok", "url": "/", "metrics": metrics, "items": items]
    }
    let json: [String: Any] = ["ok": true, "workspace": ["id": "x", "name": "Your workspace"],
                               "as_of": "2026-11-02T09:00:00+00:00", "sections": [
        section("tasks", "My tasks", [metric("overdue", "Overdue")]),
        section("appointments", "Appointments", [metric("to_confirm", "To confirm")]),
        section("finance", "Finance", [metric("overdue_invoices", "Overdue invoices"), metric("mydata_failed", "myDATA not accepted")]),
        section("crm", "CRM", [metric("followups_due", "Lead follow-ups due")]),
        section("deals", "Deals", [metric("past_close", "Past close date")]),
        section("realestate", "Real estate", [metric("new_inquiries", "New enquiries"), metric("rent_overdue", "Rent overdue")]),
        section("warehouse", "Warehouse", [metric("low_stock", "Below reorder point")]),
        section("hr", "HR", [metric("timeoff_pending", "Time off to approve")]),
        section("inbox", "Inbox", [metric("open_threads", "Open conversations")]),
    ]]
    guard let data = try? JSONSerialization.data(withJSONObject: json) else { return nil }
    return try? JSONDecoder.pulse.decode(Pulse.self, from: data)
}()

private struct Sheet: View {
    let scheme: ColorScheme

    private func widget(_ pulse: Pulse?, _ family: WidgetFamily, drill: String?, only: [String] = []) -> some View {
        let size = family == .systemMedium ? CGSize(width: 329, height: 155)
            : family == .systemLarge ? CGSize(width: 329, height: 345) : CGSize(width: 690, height: 345)
        var entry = PulseEntry(date: .now, pulse: pulse, error: nil, section: nil)
        entry.drill = drill
        entry.only = only
        return OverviewView(entry: entry)
            .environment(\.previewFamily, family)
            .padding(16)
            .frame(width: size.width, height: size.height)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.fill.tertiary))
    }

    var body: some View {
        let sample = SamplePulse.value
        let open = AttentionPage.key()
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 16) {
                widget(sample, .systemMedium, drill: nil)
                widget(sample, .systemMedium, drill: open)
                widget(crowded, .systemMedium, drill: open)
                widget(crowded, .systemMedium, drill: AttentionPage.key(from: 6))
            }
            HStack(alignment: .top, spacing: 16) {
                widget(sample, .systemLarge, drill: nil)
                widget(sample, .systemLarge, drill: open)
                widget(crowded, .systemLarge, drill: open)
                widget(sample, .systemLarge, drill: open, only: ["tasks", "crm"])
            }
            HStack(alignment: .top, spacing: 16) {
                widget(sample, .systemExtraLarge, drill: open)
                widget(crowded, .systemExtraLarge, drill: open)
            }
            widget(sample, .systemMedium, drill: open, only: ["projects"])
        }
        .padding(24)
        .background(scheme == .dark ? Color(red: 0.10, green: 0.10, blue: 0.20) : Color(red: 0.75, green: 0.83, blue: 0.92))
        .environment(\.colorScheme, scheme)
    }
}

/// Draws the overview and its attention list at every widget size, sample and worst case, to PNGs.
@main
struct RenderWidgets {
    @MainActor
    static func main() throws {
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            let renderer = ImageRenderer(content: Sheet(scheme: scheme))
            renderer.scale = 1.5
            guard let image = renderer.cgImage,
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try png.write(to: URL(fileURLWithPath: "widgets-\(name).png"))
        }
    }
}
