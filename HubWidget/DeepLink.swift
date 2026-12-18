import AppKit

/// Widget taps arrive as `hubwidget://open?path=/finance?tab=ar` and go on to the web app.
enum DeepLink {
    static func open(_ url: URL) {
        guard url.scheme == "hubwidget" else { return }
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "path" }?.value
        if let target = webURL(path) { NSWorkspace.shared.open(target) }
    }

    /// A platform path (`/quotes/manage/…`) or an absolute https URL.
    static func webURL(_ path: String?) -> URL? {
        guard let path, !path.isEmpty else { return URL(string: HubStore.appBase) }
        if path.hasPrefix("https://") { return URL(string: path) }
        return HubStore.appURL(path)
    }
}
