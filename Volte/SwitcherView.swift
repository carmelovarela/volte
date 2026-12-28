import SwiftUI

/// The grid of window tiles (Rev 1, option A on the design canvas). Like Control Centre, each tile is its own
/// piece of Liquid Glass floating over the desktop, with the selected one tinted in the colour picked in the menu.
struct SwitcherView: View {
    @ObservedObject var controller: SwitcherController
    let columns: Int
    let scrolls: Bool

    private var grid: some View {
        GlassEffectContainer(spacing: 0) {
        LazyVGrid(columns: gridColumns, spacing: SwitcherController.spacing) {
            ForEach(Array(controller.windows.enumerated()), id: \.element.id) { index, window in
                WindowTile(window: window,
                           preview: controller.previews[window.id],
                           isSelected: index == controller.selected)
                    .id(window.id)
                    .onTapGesture { controller.pick(index) }
                    .onHover { inside in if inside { controller.hoverSelect(index) } }
            }
        }
        }
        .padding(SwitcherController.padding)
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.fixed(SwitcherController.tileWidth), spacing: SwitcherController.spacing), count: columns)
    }

    var body: some View {
        Group {
            if scrolls {
                // Only when the grid is taller than the screen allows.
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) { grid }
                        .scrollContentBackground(.hidden)
                        .onChange(of: controller.selected) { _, newValue in
                            guard controller.windows.indices.contains(newValue) else { return }
                            proxy.scrollTo(controller.windows[newValue].id)
                        }
                }
            } else {
                grid
            }
        }
        .overlay {
            if controller.windows.isEmpty {
                Text("No windows to switch to").font(.system(size: 14)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct WindowTile: View {
    let window: SwitcherWindow
    let preview: NSImage?
    let isSelected: Bool

    /// A white selection is a neutral lift that follows the glass: faint on clear glass, stronger as Frost
    /// and Darkness go up, so it always stands out without washing out the white text.
    private var selectionOpacity: Double {
        guard isSelected else { return 0 }
        guard Settings.highlight == "white" else { return 0.42 }
        return 0.16 + 0.14 * Settings.glassFrost + 0.4 * Settings.glassDarkness
    }

    /// The Size slider's scale; every measurement in the tile follows it.
    private let s = SwitcherController.scale

    var body: some View {
        VStack(alignment: .leading, spacing: 10 * s) {
            ZStack {
                RoundedRectangle(cornerRadius: 18 * s, style: .continuous).fill(Color.black.opacity(0.18))
                if let preview {
                    Image(nsImage: preview).resizable().aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12 * s, style: .continuous))
                        .padding(6 * s)
                } else if let icon = window.icon {
                    Image(nsImage: icon).resizable().frame(width: 56 * s, height: 56 * s).opacity(window.place == .minimised || window.place == .hidden ? 0.7 : 1)
                }
                if let badge = window.badge {
                    VStack { Spacer(); Text(badge).font(.system(size: 11 * s, weight: .medium)).foregroundStyle(.secondary).padding(.bottom, 8 * s) }
                }
            }
            .frame(width: SwitcherController.tileWidth - 24 * s, height: (128 * s).rounded())
            .clipShape(RoundedRectangle(cornerRadius: 18 * s, style: .continuous))

            HStack(spacing: 8 * s) {
                if let icon = window.icon {
                    Image(nsImage: icon).resizable().frame(width: 20 * s, height: 20 * s)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(window.title).font(.system(size: 13 * s, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                    if Settings.showAppNames {
                        Text(window.appName).font(.system(size: 11 * s, weight: .medium)).lineLimit(1)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: SwitcherController.tileWidth - 32 * s, alignment: .leading)
        }
        .padding(12 * s)
        .frame(width: SwitcherController.tileWidth, height: SwitcherController.tileHeight)
        // Glass tints are dropped in a window that never takes focus, so the selection is a see-through
        // colour fill inside the glass instead, in the colour picked in the menu.
        .background(Color(nsColor: Settings.highlightColor).opacity(selectionOpacity),
                    in: RoundedRectangle(cornerRadius: 30 * s, style: .continuous))
        .modifier(TileGlass(shape: RoundedRectangle(cornerRadius: 30 * s, style: .continuous)))
        .contentShape(RoundedRectangle(cornerRadius: 30 * s, style: .continuous))
    }
}

/// The tile's Liquid Glass: clear glass that shows the desktop through it and bends it at the lit edges.
/// The menu's sliders add frost (towards Control Centre's frosted look) and darkening.
private struct TileGlass<S: InsettableShape>: ViewModifier {
    let shape: S

    func body(content: Content) -> some View {
        content
            .background(Color.black.opacity(Settings.glassDarkness), in: shape)
            .background { shape.fill(.ultraThinMaterial).opacity(Settings.glassFrost) }
            .glassEffect(.clear, in: shape)
    }
}

private extension SwitcherWindow {
    /// A word under the icon for windows that have no live preview.
    var badge: String? {
        switch place {
        case .minimised: "Minimised"
        case .hidden: "Hidden"
        case .here, .otherSpace: nil
        }
    }
}
