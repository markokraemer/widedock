import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DockView: View {
    @ObservedObject var model: DockModel
    @ObservedObject var settings = Settings.shared

    var body: some View {
        let l = model.layout
        HStack(alignment: .top, spacing: l.gap) {
            ForEach(model.items) { item in
                if item.kind == .separator {
                    SeparatorView(layout: l)
                        .onDrop(of: [.fileURL, .plainText], delegate: ItemDropDelegate(target: item, model: model))
                } else {
                    DockIconView(item: item, model: model, layout: l,
                                 highlighted: model.hoveredID == item.id || model.dropTargetID == item.id,
                                 hoverScale: settings.hoverScale)
                }
            }
        }
        .padding(.horizontal, l.pad)
        .padding(.top, l.topPad)
        .padding(.bottom, l.bottomPad)
        .frame(width: l.barWidth, height: l.barHeight, alignment: .top)
        .background(DockBackground(cornerRadius: l.cornerRadius))
        .onDrop(of: [.fileURL], delegate: ItemDropDelegate(target: nil, model: model))
        .contextMenu { AppMenuItems() }
    }
}

struct DockBackground: View {
    let cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            VisualEffect().clipShape(shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
        }
    }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct SeparatorView: View {
    let layout: DockLayout

    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.22))
            .frame(width: 1, height: layout.icon * 0.78)
            .frame(width: layout.separatorWidth, height: layout.icon)
            .contentShape(Rectangle())
    }
}

struct DockIconView: View {
    let item: DockItem
    @ObservedObject var model: DockModel
    let layout: DockLayout
    let highlighted: Bool
    let hoverScale: Double
    @State private var bouncing = false

    var body: some View {
        VStack(spacing: layout.dotSpacing) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let cg = model.icon(for: item) {
                        Image(decorative: cg, scale: 1).resizable().interpolation(.high)
                    } else {
                        RoundedRectangle(cornerRadius: layout.icon * 0.22).fill(.quaternary)
                    }
                }
                .frame(width: layout.icon, height: layout.icon)

                if let badge = item.badge {
                    BadgeView(text: badge, iconSize: layout.icon)
                        .offset(x: layout.icon * 0.06, y: -layout.icon * 0.04)
                }
            }
            .scaleEffect(highlighted ? hoverScale : 1, anchor: .bottom)
            .offset(y: bouncing ? -layout.topPad * 0.9 : 0)

            Circle()
                .fill(Color.primary.opacity(item.active ? 0.95 : 0.6))
                .frame(width: layout.dotArea * 0.8, height: layout.dotArea * 0.8)
                .frame(height: layout.dotArea)
                .opacity(item.running ? 1 : 0)
        }
        .frame(width: layout.icon)
        .contentShape(Rectangle())
        .animation(.spring(response: 0.22, dampingFraction: 0.7), value: highlighted)
        .onTapGesture { model.click(item) }
        .contextMenu { ItemMenu(item: item, model: model) }
        .onDrag { NSItemProvider(object: (DockModel.dragPrefix + item.id) as NSString) }
        .onDrop(of: [.fileURL, .plainText], delegate: ItemDropDelegate(target: item, model: model))
        .onAppear { setBouncing(item.launching) }
        .onChange(of: item.launching) { _, launching in setBouncing(launching) }
    }

    private func setBouncing(_ on: Bool) {
        if on {
            withAnimation(.easeInOut(duration: 0.35).repeatForever(autoreverses: true)) { bouncing = true }
        } else {
            withAnimation(.easeOut(duration: 0.2)) { bouncing = false }
        }
    }
}

struct BadgeView: View {
    let text: String
    let iconSize: CGFloat

    var body: some View {
        let h = iconSize * 0.3
        Text(text)
            .font(.system(size: h * 0.62, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, h * 0.28)
            .frame(minWidth: h, minHeight: h)
            .background(Capsule().fill(Color(red: 0.93, green: 0.23, blue: 0.2)))
            .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
    }
}

struct ItemMenu: View {
    let item: DockItem
    let model: DockModel

    var body: some View {
        switch item.kind {
        case .app:
            if item.running {
                Button("Hide") { model.hide(item) }
                Button("Quit") { model.quit(item) }
                Button("Force Quit") { model.quit(item, force: true) }
                Divider()
            } else {
                Button("Open") { model.click(item) }
            }
            if item.id != DockModel.finderPath {
                Button(item.pinned ? "Remove from Dock" : "Keep in Dock") { model.setPinned(item, !item.pinned) }
            }
            Button("Show in Finder") { model.revealInFinder(item) }
        case .folder:
            Button("Open") { model.click(item) }
            Button("Show in Finder") { model.revealInFinder(item) }
            Button("Remove from Dock") { model.setPinned(item, false) }
        case .trash:
            Button("Open") { model.click(item) }
            Button("Empty Trash") { model.emptyTrash() }
        case .separator:
            EmptyView()
        }
        Divider()
        AppMenuItems()
    }
}

struct AppMenuItems: View {
    var body: some View {
        Button("WideDock Settings…") { AppDelegate.shared?.showSettings() }
        Button("Quit WideDock") { NSApp.terminate(nil) }
    }
}

struct ItemDropDelegate: DropDelegate {
    let target: DockItem?
    let model: DockModel

    func dropEntered(info: DropInfo) { model.dropTargetID = target?.id }

    func dropExited(info: DropInfo) {
        if model.dropTargetID == target?.id { model.dropTargetID = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: target?.kind == .trash ? .move : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        model.dropTargetID = nil
        let target = self.target, model = self.model

        let files = info.itemProviders(for: [.fileURL])
        if !files.isEmpty {
            var urls: [URL] = []
            let group = DispatchGroup()
            for provider in files {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    // Appends are queued on main before notify, so notify sees every URL.
                    if let url { DispatchQueue.main.async { urls.append(url) } }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                MainActor.assumeIsolated { model.handleFileDrop(urls, onto: target) }
            }
            return true
        }

        guard let target, let provider = info.itemProviders(for: [.plainText]).first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String, s.hasPrefix(DockModel.dragPrefix) else { return }
            let id = String(s.dropFirst(DockModel.dragPrefix.count))
            DispatchQueue.main.async {
                MainActor.assumeIsolated { model.handleInternalDrop(id: id, onto: target) }
            }
        }
        return true
    }
}

struct LabelView: View {
    let text: String
    let size: CGFloat

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, size * 0.75)
            .padding(.vertical, size * 0.35)
            .background(VisualEffect().clipShape(Capsule()))
            .fixedSize()
    }
}
