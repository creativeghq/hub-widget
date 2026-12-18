import Foundation

/// A line of knowledge base text. The platform splits it, so each part can be filled on its own.
struct FillLine: Decodable, Equatable {
    struct Part: Decodable, Equatable { let text: String; let label: String? }
    let kind: String
    let parts: [Part]
    let text: String
}

struct KnowledgeHit: Decodable, Identifiable {
    let docId: String
    let title: String
    let categoryName: String?
    let lines: [FillLine]
    var id: String { docId }

    enum CodingKeys: String, CodingKey { case title, lines, docId = "doc_id", categoryName = "category_name" }
}

struct KnowledgeDocument: Decodable { let id: String; let title: String; let lines: [FillLine] }

struct MessageTemplate: Codable, Identifiable, Equatable {
    var id: String?
    var name: String
    var body: String
    var shared: Bool
    var mine: Bool?

    /// `{first_name}`-style blanks, in order, each once.
    var blanks: [String] {
        var seen: [String] = []
        for m in body.matches(of: Self.blank) where !seen.contains(String(m.1)) { seen.append(String(m.1)) }
        return seen
    }

    func filled(_ values: [String: String]) -> String {
        body.replacing(Self.blank) { m in HubStore.nonEmpty(values[String(m.1)]) ?? String(m.0) }
    }

    private static var blank: Regex<(Substring, Substring)> { #/\{([A-Za-z][A-Za-z0-9_]{0,30})\}/# }
}

enum QuickFillText {
    /// Lowercase without accents, so "πλακακια" finds "Πλακάκια".
    static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().replacingOccurrences(of: "ς", with: "σ")
    }

    static func words(_ s: String) -> [String] {
        fold(s).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 1 }
    }

    static func matches(_ text: String, _ words: [String]) -> Bool {
        let t = fold(text)
        return words.allSatisfy { t.contains($0) }
    }
}

extension PulseClient {
    private struct Reply<T: Decodable>: Decodable { let results: T?; let document: T?; let templates: T? }

    func searchKnowledge(_ query: String) async throws -> [KnowledgeHit] {
        try await quickFill(["action": "search", "query": query], \Reply<[KnowledgeHit]>.results)
    }

    func knowledgeDocument(_ id: String) async throws -> KnowledgeDocument {
        try await quickFill(["action": "document", "id": id], \Reply<KnowledgeDocument>.document)
    }

    func messageTemplates() async throws -> [MessageTemplate] {
        try await quickFill(["action": "templates"], \Reply<[MessageTemplate]>.templates)
    }

    func saveTemplate(_ t: MessageTemplate) async throws {
        var body: [String: Any] = ["action": "save_template", "name": t.name, "body": t.body, "shared": t.shared]
        if let id = t.id { body["id"] = id }
        _ = try await sendQuickFill(body)
    }

    func deleteTemplate(_ id: String) async throws { _ = try await sendQuickFill(["action": "delete_template", "id": id]) }

    func countTemplateUse(_ id: String) async { _ = try? await sendQuickFill(["action": "template_used", "id": id]) }

    private func quickFill<T: Decodable>(_ body: [String: Any], _ path: KeyPath<Reply<T>, T?>) async throws -> T {
        let data = try await sendQuickFill(body)
        do {
            guard let value = try JSONDecoder().decode(Reply<T>.self, from: data)[keyPath: path] else {
                throw PulseError.decoding("the answer is empty")
            }
            return value
        } catch let error as DecodingError {
            throw PulseError.decoding(error.localizedDescription)
        }
    }

    private func sendQuickFill(_ fields: [String: Any]) async throws -> Data {
        var body = fields
        if let ws = workspaceId { body["workspace_id"] = ws }
        return try await send(to: "quick-fill", query: [], body: body)
    }
}
