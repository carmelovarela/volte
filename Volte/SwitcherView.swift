import SwiftUI

/// The grid of window tiles (Rev 1, option A on the design canvas). Like Control Centre, each tile is its own
/// piece of Liquid Glass floating over the desktop, with the selected one tinted in the accent colour.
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.black.opacity(0.18))
                if let preview {
                    Image(nsImage: preview).resizable().aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(6)
                } else if let icon = window.icon {
                    Image(nsImage: icon).resizable().frame(width: 56, height: 56).opacity(window.place == .minimised || window.place == .hidden ? 0.7 : 1)
                }
                if let badge = window.badge {
                    VStack { Spacer(); Text(badge).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.bottom, 8) }
                }
            }
            .frame(width: 212, height: 128)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            HStack(spacing: 8) {
                if let icon = window.icon {
                    Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(window.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                    if Settings.showAppNames {
                        Text(window.appName).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .frame(width: 204, alignment: .leading)
        }
        .padding(12)
        .frame(width: SwitcherController.tileWidth, height: SwitcherController.tileHeight)
        // Glass tints are dropped in a window that never takes focus, so the selection is a see-through
        // accent fill inside the glass instead.
        .background(Color(nsColor: .controlAccentColor).opacity(isSelected ? 0.42 : 0),
                    in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .modifier(TileGlass(shape: RoundedRectangle(cornerRadius: 30, style: .continuous)))
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
    }
}

/// The tile's Liquid Glass. Testing: VOLTE_GLASS=regular|clear|clear-rim|clear-dim picks a look in Debug builds.
private struct TileGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    private var look: String {
        #if DEBUG
        ProcessInfo.processInfo.environment["VOLTE_GLASS"] ?? "clear-dim"
        #else
        "clear-dim"
        #endif
    }

    func body(content: Content) -> some View {
        switch look {
        case "regular": content.glassEffect(.regular, in: shape)
        case "clear": content.glassEffect(.clear, in: shape)
        case "clear-rim":
            content
                .glassEffect(.clear, in: shape)
                .overlay { shape.strokeBorder(Color.white.opacity(0.32), lineWidth: 1) }
        default:
            // Clear glass bends more of what's behind it. A light dimming keeps white text readable over
            // bright windows, and a thin lit rim catches the edge like real glass.
            content
                .background(Color.black.opacity(0.22), in: shape)
                .glassEffect(.clear, in: shape)
                .overlay { shape.strokeBorder(Color.white.opacity(0.5), lineWidth: 1) }
                .overlay { shape.inset(by: 1).strokeBorder(Color.white.opacity(0.12), lineWidth: 1) }
        }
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
