import AppKit
import SwiftUI

/// Independent neutral tokens shared by every owned surface. No accent-color dependency.
enum Mono {
    static let ink = Color(nsColor: MultiDesign.ink)
    static let secondary = Color(nsColor: MultiDesign.secondary)
    static let windowColor = MultiDesign.canvas
    static let canvas = Color(nsColor: MultiDesign.canvas)
    static let card = Color(nsColor: MultiDesign.card)
    static let inset = Color(nsColor: MultiDesign.inset)
    static let line = Color(nsColor: MultiDesign.line)
    static let selection = Color(nsColor: MultiDesign.selected)
    static let sidebarExpanded = MultiInterfaceMetrics.sidebarExpanded
    static let sidebarCollapsed = MultiInterfaceMetrics.sidebarCollapsed
    static let sidebarMotion = Animation.timingCurve(1.0 / 3, 1, 2.0 / 3, 1, duration: MultiInterfaceMetrics.sidebarDuration)
    static let spring = Animation.timingCurve(0.23, 1, 0.32, 1, duration: MultiInterfaceMetrics.navigationDuration)

    private static func color(light: CGFloat, dark: CGFloat,
                              lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(white: isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }

    static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.1) : spring
    }
}

struct MonoSurface: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    var radius: CGFloat = MultiInterfaceMetrics.Radius.lg
    var floating = false

    func body(content: Content) -> some View {
        content
            .background {
                if floating && !opaque {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.regularMaterial)
                } else {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Mono.card)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(contrast == .increased ? Mono.ink.opacity(0.45) : Mono.line, lineWidth: 1))
    }
}

extension View {
    func monoSurface(radius: CGFloat = MultiInterfaceMetrics.Radius.lg, floating: Bool = false) -> some View {
        modifier(MonoSurface(radius: radius, floating: floating))
    }
}

typealias MonoButtonStyle = MultiActionButtonStyle

struct Keycap: View {
    let text: String
    var active = false
    var body: some View {
        Text(text).font(.system(size: 12, weight: .medium, design: .rounded))
            .frame(minWidth: 23, minHeight: 23)
            .padding(.horizontal, 3)
            .foregroundStyle(Mono.ink)
            .background(active ? Mono.selection : Mono.inset, in: RoundedRectangle(cornerRadius: MultiInterfaceMetrics.Radius.xs))
            .overlay(RoundedRectangle(cornerRadius: MultiInterfaceMetrics.Radius.xs).strokeBorder(Mono.line, lineWidth: 1))
            .overlay(alignment: .bottom) { RoundedRectangle(cornerRadius: 1).fill(Mono.line).frame(height: 2).padding(.horizontal, 3) }
    }
}

/// Motion stays local to the changing surface. Input never waits for a transition.
enum ShiftMotion {
    static let page = Animation.smooth(duration: 0.18, extraBounce: 0)
    static let selection = Animation.smooth(duration: 0.22, extraBounce: 0)
    static let feedback = Animation.easeOut(duration: MultiInterfaceMetrics.hoverDuration)

    static func pageTransition(direction: CGFloat, reduced: Bool) -> AnyTransition {
        guard !reduced else { return .identity }
        return .asymmetric(insertion: .opacity.combined(with: .offset(x: 10 * direction)),
                           removal: .opacity)
    }
}

struct ActionRowStyle: ButtonStyle {
    let selected: Bool
    let highlight: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: MultiInterfaceMetrics.Radius.sm, style: .continuous)
        configuration.label
            .foregroundStyle(Mono.ink)
            .background {
                if selected {
                    shape.fill(Mono.selection)
                        .overlay(shape.strokeBorder(contrast == .increased ? Mono.ink : Mono.line))
                        .matchedGeometryEffect(id: "action", in: highlight)
                        .transition(.identity)
                } else {
                    shape.fill(Mono.ink.opacity(hovered ? 0.055 : 0))
                        .animation(reduced ? nil : ShiftMotion.feedback, value: hovered)
                }
            }
            .opacity(configuration.isPressed ? 0.68 : 1)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}

struct ShiftSearchField: View {
    let title: String
    let clearTitle: String
    @Binding var query: String
    var focused: FocusState<Bool>.Binding
    var submit: () -> Void = {}
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MultiInterfaceMetrics.Radius.sm, style: .continuous)
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Mono.secondary).accessibilityHidden(true)
            TextField(title, text: $query, prompt: Text(title).foregroundColor(Mono.secondary))
                .textFieldStyle(.plain)
                .accessibilityLabel(title)
                .focused(focused)
                .onSubmit(submit)
            if !query.isEmpty {
                Button {
                    query = ""
                    focused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Mono.secondary)
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(clearTitle).help(clearTitle)
            }
        }
        .font(.system(size: 13))
        .padding(.leading, 12).padding(.trailing, 7).frame(height: 40)
        .background(Mono.card, in: shape)
        .overlay(shape.strokeBorder(focused.wrappedValue ? Mono.ink : Mono.secondary.opacity(contrast == .increased ? 1 : 0.55),
                                    lineWidth: focused.wrappedValue ? 1.5 : 1).allowsHitTesting(false))
    }
}

struct AppMark: View {
    var size: CGFloat = 36
    var body: some View {
        Image(nsImage: MultiBrandIcon.flatMark(appName: "multishift", size: size))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The shared representable configures selection without animation on every update.
/// Keep the kit identical across apps and pass through the input policy here so
/// SwiftUI feedback from a click doesn't immediately stop the rail's spring.
@MainActor
struct ShiftSettingsSidebar<Detail: View>: NSViewRepresentable {
    let items: [MultiNavigationItem]
    let selected: String
    let collapsed: Bool
    let animate: Bool
    let onSelect: (String) -> Void
    @ViewBuilder var detail: () -> Detail

    private func bindSelection(_ host: MultiSidebarHost) {
        host.onSelect = { [weak host, onSelect] id in
            // A mouse click followed by arrow keys must move from the visible row.
            host?.focusSelectedRow()
            onSelect(id)
        }
    }

    func makeNSView(context: Context) -> MultiSidebarHost {
        let view = NSHostingView(rootView: detail())
        view.sizingOptions = []
        let host = MultiSidebarHost(detail: view)
        bindSelection(host)
        host.configure(appName: "multishift", items: items, selected: selected)
        host.setCollapsed(collapsed, animated: false)
        return host
    }

    func updateNSView(_ host: MultiSidebarHost, context: Context) {
        (host.detail as? NSHostingView<Detail>)?.rootView = detail()
        bindSelection(host)
        host.configure(appName: "multishift", items: items, selected: selected, animated: animate)
        let environment = ProcessInfo.processInfo.environment
        if !host.collectSamples && (environment["MULTI_ECOSYSTEM_REVIEW"] == nil || environment["MULTI_ECOSYSTEM_INTERACTIVE"] == "1") {
            host.setCollapsed(collapsed)
        }
    }
}

struct PaneHeading: View {
    @ObservedObject var model: AppModel
    let title: String
    let subtitle: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let dark = scheme == .dark
        let label = model.language == "ru"
            ? (dark ? "включить светлую тему" : "включить тёмную тему")
            : (dark ? "switch to light mode" : "switch to dark mode")
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 24, weight: .semibold)).tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Mono.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                model.appearance = dark ? "light" : "dark"
            } label: {
                Image(systemName: dark ? "sun.max" : "moon")
                    .font(.system(size: 17, weight: .medium))
                    .contentTransition(reduced ? .identity : .symbolEffect(.replace))
                    .animation(reduced || MultiMotion.keyboard ? nil : ShiftMotion.page, value: dark)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ThemeButtonStyle())
            .accessibilityLabel(label).help(label)
            .contextMenu {
                Button(model.text("System")) { model.appearance = "system" }
            }
        }.foregroundStyle(Mono.ink)
            .background {
                if ProcessInfo.processInfo.environment["MULTI_ECOSYSTEM_REVIEW"] != nil {
                    MultiMeasurement(kind: "heading", radius: 0)
                }
            }
    }
}

private struct ThemeButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .background(pressed || hovered ? Mono.selection : Mono.inset,
                        in: RoundedRectangle(cornerRadius: MultiInterfaceMetrics.Radius.sm, style: .continuous))
            .scaleEffect(pressed && !reduced && !MultiMotion.keyboard ? 0.96 : 1)
            .animation(reduced || MultiMotion.keyboard ? nil : (pressed ? ShiftMotion.feedback : ShiftMotion.page), value: pressed)
            .onHover { hovered = $0 }
    }
}

extension OperationStatus {
    var symbol: String {
        switch self {
        case .completed: return "checkmark.circle.fill"
        case .partial: return "exclamationmark.circle"
        case .failed, .undoFailed: return "exclamationmark.triangle"
        case .cancelled: return "xmark.circle"
        case .undone: return "arrow.uturn.backward.circle"
        case .running: return "clock"
        }
    }
}


/// Native editing and keyboard traversal with an explicit neutral focus indicator.
struct MonoTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.roundedBorder)
    }
}

/// Keeps the enclosing SwiftUI ScrollView in overlay-scroller mode so legacy 17 pt
/// scrollbars never shift card widths or right-aligned toggles between short and tall tabs.
@MainActor
private final class OverlayScrollbarsView: NSView {
    private var observer: NSObjectProtocol?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyOverlayStyle()
        DispatchQueue.main.async { [weak self] in self?.applyOverlayStyle() }
        if window != nil && observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in self?.applyOverlayStyle() }
            }
        }
    }

    override func layout() {
        super.layout()
        applyOverlayStyle()
    }

    func applyOverlayStyle() {
        guard let scroll = enclosingScrollView else { return }
        if scroll.scrollerStyle != .overlay { scroll.scrollerStyle = .overlay }
        if !scroll.autohidesScrollers { scroll.autohidesScrollers = true }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}

struct OverlayScrollbarsAnchor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = OverlayScrollbarsView(frame: .zero)
        view.setAccessibilityElement(false)
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        (nsView as? OverlayScrollbarsView)?.applyOverlayStyle()
    }
}

extension View {
    func overlayScrollbars() -> some View {
        background(OverlayScrollbarsAnchor().allowsHitTesting(false).accessibilityHidden(true))
    }
}
