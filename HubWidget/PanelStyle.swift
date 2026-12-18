import SwiftUI

/// A raised piece of glass on the panel: a faint fill, lit along its top edge.
struct Raised<S: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let shape: S
    var level: Double

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content
            .background(shape.fill(Color.white.opacity(min(0.95, (dark ? 0.09 : 0.5) * level))))
            .overlay(shape.strokeBorder(LinearGradient(
                colors: [.white.opacity(dark ? 0.22 : 0.9), .white.opacity(dark ? 0.05 : 0.25)],
                startPoint: .top, endPoint: .bottom), lineWidth: 0.75).allowsHitTesting(false))
            .overlay(shape.strokeBorder(Color.black.opacity(dark ? 0 : 0.07), lineWidth: 0.5).allowsHitTesting(false))
    }
}

extension View {
    func raised<S: InsettableShape>(_ shape: S, level: Double = 1) -> some View { modifier(Raised(shape: shape, level: level)) }
    func card(level: Double = 1) -> some View { raised(RoundedRectangle(cornerRadius: 14, style: .continuous), level: level) }
}

/// The panel's one solid button.
struct SolidButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(scheme == .dark ? Color.black : Color.white)
            .padding(.horizontal, 16).frame(height: 32)
            .background(Capsule().fill(scheme == .dark ? Color.white : Color.black.opacity(0.85)))
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.35)
            .contentShape(Capsule())
    }
}

struct GlassButtonStyle: ButtonStyle {
    @State private var over = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14).frame(height: 32)
            .raised(Capsule(), level: configuration.isPressed ? 2.2 : over ? 1.7 : 1)
            .contentShape(Capsule())
            .onHover { over = $0 }
    }
}

/// A round icon button; `solid` is the bright one.
struct RoundButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @State private var over = false
    var solid: Bool
    var size: CGFloat

    init(solid: Bool = false, size: CGFloat = 32) {
        self.solid = solid
        self.size = size
    }

    func makeBody(configuration: Configuration) -> some View {
        let icon = configuration.label.font(.system(size: size * 0.42, weight: .semibold)).frame(width: size, height: size)
        Group {
            if solid {
                icon.foregroundStyle(scheme == .dark ? Color.black : Color.white)
                    .background(Circle().fill(scheme == .dark ? Color.white : Color.black.opacity(0.85)))
            } else {
                icon.raised(Circle(), level: over ? 1.8 : 1)
            }
        }
        .opacity(configuration.isPressed ? 0.7 : 1)
        .contentShape(Circle())
        .onHover { over = $0 }
    }
}

/// A row or card that answers the pointer.
struct CardButtonStyle: ButtonStyle {
    @State private var over = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .card(level: configuration.isPressed ? 2 : over ? 1.6 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onHover { over = $0 }
            .animation(.easeOut(duration: 0.12), value: over)
    }
}

/// A capsule search field, the way the system's own search looks.
struct CapsuleField: View {
    let prompt: String
    @Binding var text: String
    var busy = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            TextField("", text: $text, prompt: Text(prompt)).textFieldStyle(.plain).font(.system(size: 14)).accessibilityLabel(prompt)
            if busy {
                ProgressView().controlSize(.small)
            } else if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).help("Clear")
            }
        }
        .padding(.horizontal, 13).frame(height: 38)
        .raised(Capsule(), level: 1.2)
    }
}

/// A labelled field inside a card.
struct FieldRow<Field: View>: View {
    let label: String
    @ViewBuilder let field: Field

    var body: some View {
        HStack(spacing: 10) {
            Text(label).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 92, alignment: .leading)
            field.textFieldStyle(.plain).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12).frame(minHeight: 36)
    }
}

struct RowDivider: View {
    var body: some View { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5).padding(.leading, 12) }
}

struct SectionTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 4).padding(.top, 6)
    }
}

/// The bar of a page reached from a tab: a way back, and where you are.
struct PageBar<Trailing: View>: View {
    let title: String
    let back: () -> Void
    let trailing: Trailing

    init(title: String, back: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.back = back
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: back) { Image(systemName: "chevron.left") }.buttonStyle(RoundButtonStyle()).help("Back")
            Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 8)
            trailing
        }
        .modifier(BarStyle())
    }
}

/// The top strip, a shade lighter than the panel and closed by a hairline.
struct BarStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14).frame(height: 60).frame(maxWidth: .infinity)
            .background(Color.white.opacity(0.06))
            .overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 0.5) }
    }
}

struct EmptyNote: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 22, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: 60, height: 60).raised(Circle())
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(text).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 36).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ErrorNote: View {
    let text: String
    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 12)).symbolRenderingMode(.multicolor)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12).card()
    }
}
