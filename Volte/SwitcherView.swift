import SwiftUI

/// The grid of window tiles (Rev 1, option A on the design canvas). The panel puts it on clear Liquid Glass.
struct SwitcherView: View {
    @ObservedObject var controller: SwitcherController
    let columns: Int
    let scrolls: Bool

    private var grid: some View {
        LazyVGrid(columns: gridColumns, spacing: SwitcherController.spacing) {
            ForEach(Array(controller.windows.enumerated()), id: \.element.id) { index, window in
                WindowTile(window: window,
                           preview: controller.previews[window.id],
                           isSelected: index == controller.selected)
                    .id(window.id)
                    .onTapGesture { controller.pick(index) }
                    .onHover { inside in if inside { controller.select(index) } }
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
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06))
                if let preview {
                    Image(nsImage: preview).resizable().aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(4)
                } else if let icon = window.icon {
                    Image(nsImage: icon).resizable().frame(width: 56, height: 56).opacity(window.isMinimized ? 0.7 : 1)
                }
                if window.isMinimized {
                    VStack { Spacer(); Text("Minimised").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.bottom, 8) }
                }
            }
            .frame(width: 220, height: 138)

            HStack(spacing: 8) {
                if let icon = window.icon {
                    Image(nsImage: icon).resizable().frame(width: 20, height: 20)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(window.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                    Text(window.appName).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(width: 220, alignment: .leading)
        }
        .padding(8)
        .frame(width: SwitcherController.tileWidth, height: SwitcherController.tileHeight)
        .background(isSelected ? Color.white.opacity(0.16) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
    }
}

