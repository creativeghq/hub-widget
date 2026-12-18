import Foundation

/// The `workspace-pulse` response. Every figure is derived on the server; the widget only formats.
struct Pulse: Codable, Equatable {
    let ok: Bool
    let workspace: WorkspaceRef?
    let asOf: Date?
    let sections: [PulseSection]
    let unavailable: [UnavailableSection]
    let workspaces: [WorkspaceRef]
    let layout: WidgetLayout

    enum CodingKeys: String, CodingKey {
        case ok, workspace, sections, unavailable, workspaces, layout
        case asOf = "as_of"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? false
        workspace = try c.decodeIfPresent(WorkspaceRef.self, forKey: .workspace)
        asOf = try c.decodeIfPresent(Date.self, forKey: .asOf)
        sections = try c.decodeIfPresent([PulseSection].self, forKey: .sections) ?? []
        unavailable = try c.decodeIfPresent([UnavailableSection].self, forKey: .unavailable) ?? []
        workspaces = try c.decodeIfPresent([WorkspaceRef].self, forKey: .workspaces) ?? []
        layout = (try? c.decodeIfPresent(WidgetLayout.self, forKey: .layout)) ?? WidgetLayout()
    }

    func section(_ key: String) -> PulseSection? { sections.first { $0.key == key } }

    /// Sections in the order the server's layout asks for; unknown keys keep their server order at the end.
    var orderedSections: [PulseSection] {
        let rank = Dictionary(layout.order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return sections.enumerated()
            .sorted { (rank[$0.element.key] ?? 1000 + $0.offset) < (rank[$1.element.key] ?? 1000 + $1.offset) }
            .map(\.element)
    }
}

struct WorkspaceRef: Codable, Equatable, Hashable, Identifiable {
    let id: String
    let name: String
}

struct PulseSection: Codable, Equatable, Identifiable {
    let key: String
    let title: String
    /// `ok` or `failed`. A failed section has no metrics and says why in `note` — it is unknown, not zero.
    let status: String
    let url: String
    let note: String?
    let metrics: [PulseMetric]
    let items: [PulseItem]
    /// My tasks only: the day buckets with their counts, derived on the server.
    let filters: [PulseFilter]
    /// Analytics only: sales per day for the last 14 days, oldest first.
    let series: [PulsePoint]

    var id: String { key }
    var failed: Bool { status != "ok" }
    var attentionCount: Int { metrics.filter(\.needsAttention).count }

    /// The app icon's badge: the first figure needing attention, `!` when the section could not be read.
    var badge: String? {
        if failed { return "!" }
        guard let m = metrics.first(where: \.needsAttention), m.value > 0 else { return nil }
        return m.value >= 100 ? "99+" : m.value.formatted(.number.precision(.fractionLength(0)))
    }

    /// The name under the app icon.
    var shortTitle: String {
        switch key {
        case "tasks": return "Tasks"
        case "crm": return "Leads"
        default: return title
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? key
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "failed"
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? "/"
        note = try c.decodeIfPresent(String.self, forKey: .note)
        metrics = try c.decodeIfPresent([PulseMetric].self, forKey: .metrics) ?? []
        items = try c.decodeIfPresent([PulseItem].self, forKey: .items) ?? []
        filters = (try? c.decodeIfPresent([PulseFilter].self, forKey: .filters)) ?? []
        series = (try? c.decodeIfPresent([PulsePoint].self, forKey: .series)) ?? []
    }
}

/// One section's flagged figures, with the flagged records behind them.
struct AttentionGroup: Equatable, Identifiable {
    let section: PulseSection
    let metrics: [PulseMetric]
    let items: [PulseItem]

    var id: String { section.key }

    /// Where a figure opens. A figure carrying only the section's own page opens the tab its records are on.
    func url(for metric: PulseMetric) -> String {
        if let url = metric.url, url != section.url { return url }
        let pages = Set(items.compactMap(\.url))
        if pages.count == 1, let page = pages.first, page.hasPrefix(section.url + "?") { return page }
        return section.url
    }
}

/// The overview's zoom key for the attention list: `attention`, or `attention.8` to start at the ninth figure.
enum AttentionPage {
    static func key(from offset: Int = 0) -> String { offset > 0 ? "attention.\(offset)" : "attention" }

    /// Where the list starts, or nil when the widget is not zoomed into it.
    static func offset(of drill: String?) -> Int? {
        guard let parts = drill?.split(separator: "."), parts.first == "attention" else { return nil }
        return parts.count > 1 ? max(0, Int(parts[1]) ?? 0) : 0
    }
}

/// One flagged figure as a row of its own.
struct AttentionFigure: Equatable, Identifiable {
    let section: PulseSection
    let metric: PulseMetric
    let url: String

    var id: String { section.key + "." + metric.key }
}

extension Array where Element == PulseSection {
    /// What needs attention, and the only source of its count. Today repeats other sections' records, so it
    /// counts only when it is the one section shown.
    var attentionGroups: [AttentionGroup] {
        filter { $0.key != "today" || count == 1 }.compactMap { section in
            let metrics = section.metrics.filter { $0.needsAttention && $0.value > 0 }
            guard !metrics.isEmpty else { return nil }
            return AttentionGroup(section: section, metrics: metrics, items: section.items.filter(\.needsAttention))
        }
    }

    var attentionFigures: [AttentionFigure] {
        attentionGroups.flatMap { g in
            g.metrics.map { AttentionFigure(section: g.section, metric: $0, url: g.url(for: $0)) }
        }
    }
}

extension Array where Element == AttentionGroup {
    /// The same groups holding at most `total` records between them, dealt one per section in turn.
    func sharing(records total: Int) -> [AttentionGroup] {
        var given = map { _ in 0 }
        var left = total
        while left > 0 {
            let before = left
            for i in indices where left > 0 && given[i] < self[i].items.count {
                given[i] += 1
                left -= 1
            }
            if left == before { break }
        }
        return zip(self, given).map { group, n in
            AttentionGroup(section: group.section, metrics: group.metrics, items: Array<PulseItem>(group.items.prefix(n)))
        }
    }
}

struct PulseMetric: Codable, Equatable, Identifiable {
    let key: String
    let label: String
    let value: Double
    /// `count`, `money` or `percent`.
    let kind: String
    let currency: String?
    /// `attention` or `neutral`. Set by the server, never inferred here.
    let tone: String
    let url: String?

    var id: String { key }
    var needsAttention: Bool { tone == "attention" }
    var isMoney: Bool { kind == "money" }
    var isPercent: Bool { kind == "percent" }
}

/// One day of a section's series.
struct PulsePoint: Codable, Equatable, Identifiable {
    let date: String
    let value: Double

    var id: String { date }
    var day: Date {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: date) ?? .distantPast
    }
}

/// One day bucket of My tasks: `overdue`, `today`, `tomorrow`, `week` or `later`.
struct PulseFilter: Codable, Equatable, Identifiable {
    let key: String
    let label: String
    let count: Int

    var id: String { key }
}

struct PulseItem: Codable, Equatable, Identifiable {
    let title: String
    let subtitle: String?
    let status: String?
    let date: String?
    let url: String?
    let tone: String?
    let value: Double?
    let currency: String?
    /// The record's id, sent only when the widget may act on it (see `action`).
    let recordId: String?
    /// `complete_task`, or nil when the row only opens.
    let action: String?
    /// Tasks only: the server's day bucket (see `PulseFilter`).
    let bucket: String?

    enum CodingKeys: String, CodingKey {
        case title, subtitle, status, date, url, tone, value, currency, action, bucket
        case recordId = "id"
    }

    var id: String { (recordId ?? url ?? "") + title + (date ?? "") }
    var needsAttention: Bool { tone == "attention" }
    var canComplete: Bool { action == "complete_task" && recordId != nil }
}

struct UnavailableSection: Codable, Equatable {
    let key: String
    let title: String
    /// `not_entitled` (workspace has not got the module) or `no_capability` (your role cannot see it).
    let reason: String
}

extension JSONDecoder {
    static let pulse: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let raw = try decoder.singleValueContainer().decode(String.self)
            if let date = PulseDate.parse(raw) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(raw)"))
        }
        return d
    }()
}

enum PulseDate {
    /// Postgres emits `2026-11-02T17:50:36.266712+00:00` — microseconds, which ISO8601DateFormatter rejects.
    static func parse(_ raw: String) -> Date? {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let d = plain.date(from: raw) { return d }
        let trimmed = raw.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return plain.date(from: trimmed)
    }
}
