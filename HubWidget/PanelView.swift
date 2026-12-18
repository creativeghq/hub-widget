import SwiftUI
import AppKit

enum PanelMode { case home, newLead }
enum PanelTab: String, CaseIterable {
    case notifications, quickFill

    var title: String { self == .notifications ? "Notifications" : "Quick Fill" }
    var symbol: String { self == .notifications ? "bell.fill" : "character.cursor.ibeam" }
}

/// What floats under the Hub icon: notifications, Quick Fill, or the new-lead form.
struct PanelView: View {
    @ObservedObject var delegate: AppDelegate
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Group {
            switch delegate.panelMode {
            case .home: PanelHome(delegate: delegate, quickFill: delegate.quickFill)
            case .newLead: QuickLeadView(delegate: delegate) { delegate.closePanel() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Keeps text readable over a bright or busy desktop.
        .background(dark ? Color.black.opacity(0.28) : Color.white.opacity(0.35))
        .overlay(RoundedRectangle(cornerRadius: GlassPanel.radius, style: .continuous)
            .strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.30 : 0.95), .white.opacity(dark ? 0.08 : 0.35)],
                                         startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false))
        .focusEffectDisabled()
    }
}

private struct PanelHome: View {
    @ObservedObject var delegate: AppDelegate
    @ObservedObject var quickFill: QuickFillModel
    @Namespace private var tabs

    var body: some View {
        VStack(spacing: 0) {
            // A page opened from Quick Fill brings its own bar with a way back.
            if delegate.panelTab == .notifications || quickFill.page.isSearch { bar }
            switch delegate.panelTab {
            case .notifications: NotificationsView(delegate: delegate)
            case .quickFill: QuickFillView(model: quickFill, delegate: delegate)
            }
        }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) { ForEach(PanelTab.allCases, id: \.self) { tab($0) } }
                .padding(3).raised(Capsule(), level: 0.7)
            Spacer(minLength: 0)
            Menu {
                Button("Open platform") { NSWorkspace.shared.open(URL(string: HubStore.appBase)!); delegate.closePanel() }
                Button("Settings…") { delegate.closePanel(); delegate.showSetup() }
                Button("Check for updates…") { delegate.closePanel(); delegate.checkForUpdates() }
                Divider()
                Button("Quit Hub Widget") { NSApp.terminate(nil) }
            } label: { Image(systemName: "ellipsis") }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(RoundButtonStyle()).fixedSize().help("More")
            Button { delegate.openPanel(.newLead) } label: { Image(systemName: "plus") }
                .buttonStyle(RoundButtonStyle(solid: true)).keyboardShortcut("l").help("New lead")
        }
        .modifier(BarStyle())
    }

    private func tab(_ tab: PanelTab) -> some View {
        let on = delegate.panelTab == tab
        return Button { withAnimation(.snappy(duration: 0.22)) { delegate.panelTab = tab } } label: {
            HStack(spacing: 5) {
                Image(systemName: tab.symbol).font(.system(size: 11, weight: .semibold))
                Text(tab.title).font(.system(size: 12.5, weight: on ? .semibold : .medium)).lineLimit(1).fixedSize()
                if tab == .notifications, delegate.unread > 0 {
                    Text("\(delegate.unread)").font(.system(size: 10, weight: .bold)).monospacedDigit().foregroundStyle(.white)
                        .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 16).background(Capsule().fill(.red))
                }
            }
            .foregroundStyle(on ? .primary : .secondary)
            .padding(.horizontal, 10).frame(height: 28)
            .background {
                if on { Color.clear.raised(Capsule(), level: 1.8).matchedGeometryEffect(id: "tab", in: tabs) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct NotificationsView: View {
    @ObservedObject var delegate: AppDelegate

    var body: some View {
        if delegate.recent.isEmpty, delegate.lastError == nil {
            EmptyNote(symbol: "bell", title: "You're All Caught Up", text: "Accepted quotes, overdue tasks and new conversations appear here.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if let error = delegate.lastError { ErrorNote(text: error) }
                    if !delegate.recent.isEmpty {
                        HStack {
                            SectionTitle("Recent")
                            Spacer()
                            Button("Clear") { withAnimation { delegate.recent = []; delegate.unread = 0 } }
                                .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                                .padding(.trailing, 4).padding(.top, 6)
                        }
                    }
                    ForEach(delegate.recent) { n in row(n) }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
            }
            .scrollIndicators(.never)
        }
    }

    private func row(_ n: PlatformNotification) -> some View {
        Button {
            if let url = DeepLink.webURL(n.actionUrl) { NSWorkspace.shared.open(url) }
            delegate.closePanel()
        } label: {
            HStack(alignment: .top, spacing: 11) {
                CategoryBadge(category: n.category)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(SectionStyle.label(n.category) ?? "Hub").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                        Spacer()
                        if let at = n.date { Text(Fmt.ago(at)).font(.system(size: 11)).foregroundStyle(.tertiary) }
                    }
                    Text(n.title ?? "Notification").font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    if let body = n.body { Text(body).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2) }
                }
                .multilineTextAlignment(.leading)
            }
        }
        .buttonStyle(CardButtonStyle())
    }
}

/// The area a notification is about, as an app-style icon in its colour.
struct CategoryBadge: View {
    let category: String?

    var body: some View {
        Image(systemName: SectionStyle.symbol(category ?? "general"))
            .symbolVariant(.fill)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(SectionStyle.tint(category).gradient))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}
