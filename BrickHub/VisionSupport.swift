import SwiftUI

extension View {
    /// `safeAreaBar`, with a material behind it on visionOS, where the system draws none and rows show through.
    func adaptiveBar(edge: VerticalEdge, @ViewBuilder content: () -> some View) -> some View {
        #if os(visionOS)
        safeAreaInset(edge: edge, spacing: 0) {
            content().frame(maxWidth: .infinity)
                .background(.regularMaterial, ignoresSafeAreaEdges: edge == .bottom ? .bottom : [])
        }
        #else
        safeAreaBar(edge: edge, content: content)
        #endif
    }
}

extension ShapeStyle where Self == AnyShapeStyle {
    /// What a grouped `Form` sits on, for views around or beside one. iPhone and iPad's light gray; elsewhere
    /// the window's own background shows through.
    static var groupedBackground: AnyShapeStyle {
        #if os(iOS)
        AnyShapeStyle(Color(.systemGroupedBackground))
        #else
        AnyShapeStyle(.clear)
        #endif
    }
}

#if os(visionOS)
// Stand-ins for the SwiftUI API visionOS doesn't have, under the same names so that call sites are shared
// by every platform. The module's own declarations win over the unavailable ones; delete a stand-in when
// visionOS gains the real thing.

extension View {
    /// An ornament beside the window: a column inside it would squeeze the lot table, where bulk edits preview.
    func inspector(isPresented: Binding<Bool>, @ViewBuilder content: () -> some View) -> some View {
        let content = content()
        return ornament(visibility: isPresented.wrappedValue ? .visible : .hidden, attachmentAnchor: .scene(.trailing),
                        contentAlignment: .leading) {
            content
                .frame(width: 360, height: 720)
                .glassBackgroundEffect()
                .padding(.leading, 20)
        }
    }

    /// The ornament's width is fixed.
    func inspectorColumnWidth(min: CGFloat? = nil, ideal: CGFloat, max: CGFloat? = nil) -> some View { self }

    /// Not shown: the window's title bar has one line.
    func navigationSubtitle(_ subtitle: Text) -> some View { self }
    func navigationSubtitle(_ subtitle: LocalizedStringKey) -> some View { self }
    @_disfavoredOverload func navigationSubtitle(_ subtitle: some StringProtocol) -> some View { self }

    /// Lots are dragged out, or exported.
    func copyable(_ payload: @autoclosure @escaping () -> [some Transferable]) -> some View { self }

    /// Lots are dropped in, or imported.
    func pasteDestination<T: Transferable>(for payloadType: T.Type, action: @escaping ([T]) -> Void) -> some View { self }
}

extension ToolbarItemVisibilityPriority {
    static var high: Self { .automatic }
}

extension PrimitiveButtonStyle where Self == BorderedButtonStyle {
    /// visionOS's standard buttons are glass already.
    static var glass: Self { .bordered }
}

/// Nothing: visionOS spaces its toolbar items itself.
struct ToolbarSpacer: ToolbarContent {
    enum Sizing { case fixed, flexible }

    init(_ sizing: Sizing = .flexible, placement: ToolbarItemPlacement = .automatic) {}

    var body: some ToolbarContent {
        if false { ToolbarItem { EmptyView() } }
    }
}
#endif
