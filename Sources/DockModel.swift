import AppKit
import ApplicationServices
import SwiftUI

struct DockItem: Identifiable, Equatable {
    enum Kind: Equatable { case app, folder, separator, trash }
    var id: String
    var kind: Kind
    var url: URL?
    var name: String
    var pinned: Bool
    var running = false
    var active = false
    var badge: String?
    var launching = false
}

/// Geometry of the bar. Everything scales with the icon size, which is solved so the bar fills the screen width.
struct DockLayout: Equatable {
    var icon: CGFloat = 64
    var gap: CGFloat = 8
    var pad: CGFloat = 8
    var separatorWidth: CGFloat = 12
    var dotSpacing: CGFloat = 2
    var dotArea: CGFloat = 6
    var barWidth: CGFloat = 400
    var barHeight: CGFloat = 80
    var centers: [String: CGFloat] = [:]

    var topPad: CGFloat { pad * 0.75 }
    var bottomPad: CGFloat { pad * 0.3 }
    var cornerRadius: CGFloat { icon * 0.24 + pad * 0.75 }
    var itemHeight: CGFloat { icon + dotSpacing + dotArea }
}

func normalizedPath(_ url: URL) -> String {
    url.standardizedFileURL.resolvingSymlinksInPath().path
}

@MainActor
final class DockModel: ObservableObject {
    @Published private(set) var items: [DockItem] = []
    @Published var layout = DockLayout()
    @Published var hoveredID: String?
    @Published var dropTargetID: String?
    @Published private(set) var trashFull = false

    nonisolated static let finderPath = "/System/Library/CoreServices/Finder.app"
    nonisolated static let trashID = "::trash"
    nonisolated static let separatorID = "::separator"
    nonisolated static let dragPrefix = "widedock:"

    private let settings = Settings.shared
    private var pinnedApps: [String] { didSet { UserDefaults.standard.set(pinnedApps, forKey: "pinnedApps") } }
    private var pinnedOthers: [String] { didSet { UserDefaults.standard.set(pinnedOthers, forKey: "pinnedOthers") } }
    private var badges: [String: String] = [:]
    private var launching: Set<String> = []
    private var icons: [String: CGImage] = [:]
    private var timers: [Timer] = []
    private let axQueue = DispatchQueue(label: "widedock.badges")

    init() {
        let ud = UserDefaults.standard
        if let apps = ud.stringArray(forKey: "pinnedApps") {
            pinnedApps = apps
            pinnedOthers = ud.stringArray(forKey: "pinnedOthers") ?? []
        } else {
            let imported = DockModel.importSystemDock()
            pinnedApps = imported.apps
            pinnedOthers = imported.others
            ud.set(pinnedApps, forKey: "pinnedApps")
            ud.set(pinnedOthers, forKey: "pinnedOthers")
        }

        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didActivateApplicationNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    if name == NSWorkspace.didLaunchApplicationNotification,
                       let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                       let url = app.bundleURL {
                        self?.launching.remove(normalizedPath(url))
                    }
                    self?.rebuild()
                }
            }
        }
        timers.append(Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshBadges() }
        })
        timers.append(Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshTrash() }
        })
        refreshTrash()
        rebuild()
        refreshBadges()
    }

    // MARK: Items

    func rebuild() {
        let fm = FileManager.default
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleURL != nil }
        var runningPaths = Set<String>()
        for app in running { runningPaths.insert(normalizedPath(app.bundleURL!)) }
        let front = NSWorkspace.shared.frontmostApplication?.bundleURL.map(normalizedPath)

        func app(_ path: String, pinned: Bool) -> DockItem {
            DockItem(id: path, kind: .app, url: URL(fileURLWithPath: path),
                     name: fm.displayName(atPath: path).replacingOccurrences(of: ".app", with: ""),
                     pinned: pinned, running: runningPaths.contains(path), active: front == path,
                     badge: badges[path], launching: launching.contains(path))
        }

        var result: [DockItem] = []
        let pinned = [DockModel.finderPath] + pinnedApps.filter { $0 != DockModel.finderPath }
        for path in pinned where fm.fileExists(atPath: path) {
            result.append(app(path, pinned: true))
        }
        if settings.showRunningApps {
            let pinnedSet = Set(pinned)
            let extras = running
                .sorted { ($0.launchDate ?? .distantPast) < ($1.launchDate ?? .distantPast) }
                .map { normalizedPath($0.bundleURL!) }
                .filter { !pinnedSet.contains($0) }
            var seen = Set<String>()
            for path in extras where seen.insert(path).inserted {
                result.append(app(path, pinned: false))
            }
        }
        result.append(DockItem(id: DockModel.separatorID, kind: .separator, name: "", pinned: true))
        for path in pinnedOthers where fm.fileExists(atPath: path) {
            result.append(DockItem(id: path, kind: .folder, url: URL(fileURLWithPath: path),
                                   name: fm.displayName(atPath: path), pinned: true))
        }
        result.append(DockItem(id: DockModel.trashID, kind: .trash, url: DockModel.trashURL, name: "Trash", pinned: true))

        if result != items { items = result }
    }

    /// Solves for the largest icon size that lets the bar span `width`, capped by the user's max size.
    func computeLayout(width: CGFloat) -> DockLayout {
        let iconCount = CGFloat(items.filter { $0.kind != .separator }.count)
        let sepCount = CGFloat(items.filter { $0.kind == .separator }.count)
        let gapRatio = CGFloat(settings.spacing), padRatio: CGFloat = 0.16, sepRatio: CGFloat = 0.12
        let units = iconCount + sepCount * sepRatio + CGFloat(max(items.count - 1, 0)) * gapRatio + 2 * padRatio
        let icon = max(24, min(CGFloat(settings.maxIconSize), floor(width / max(units, 1))))

        var l = DockLayout()
        l.icon = icon
        l.gap = icon * gapRatio
        l.pad = icon * padRatio
        l.separatorWidth = icon * sepRatio
        l.dotSpacing = icon * 0.03
        l.dotArea = max(5, icon * 0.07)
        var x = l.pad
        for item in items {
            let w = item.kind == .separator ? l.separatorWidth : icon
            l.centers[item.id] = x + w / 2
            x += w + l.gap
        }
        l.barWidth = ceil(x - l.gap + l.pad)
        l.barHeight = ceil(l.topPad + l.itemHeight + l.bottomPad)
        return l
    }

    func item(atBarX x: CGFloat) -> DockItem? {
        let reach = (layout.icon + layout.gap) / 2
        return items.first { $0.kind != .separator && abs((layout.centers[$0.id] ?? -1e9) - x) <= reach }
    }

    // MARK: Icons

    func icon(for item: DockItem) -> CGImage? {
        let key = item.kind == .trash ? (trashFull ? "::trash-full" : "::trash-empty") : item.id
        if let cached = icons[key] { return cached }
        let image: NSImage?
        switch item.kind {
        case .trash: image = NSImage(named: trashFull ? NSImage.trashFullName : NSImage.trashEmptyName)
        case .app, .folder: image = NSWorkspace.shared.icon(forFile: item.id)
        case .separator: image = nil
        }
        var rect = NSRect(x: 0, y: 0, width: 512, height: 512)
        let cg = image?.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        icons[key] = cg
        return cg
    }

    // MARK: Actions

    func click(_ item: DockItem) {
        guard let url = item.url else { return }
        switch item.kind {
        case .app:
            if NSEvent.modifierFlags.contains(.command) { return revealInFinder(item) }
            if !item.running {
                launching.insert(item.id)
                rebuild()
                Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.launching.remove(item.id)
                        self?.rebuild()
                    }
                }
            }
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: cfg) { [weak self] _, error in
                guard error != nil else { return }
                DispatchQueue.main.async {
                    self?.launching.remove(item.id)
                    self?.rebuild()
                }
            }
        case .folder, .trash:
            NSWorkspace.shared.open(url)
        case .separator:
            break
        }
    }

    func runningApp(_ item: DockItem) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { $0.bundleURL.map(normalizedPath) == item.id }
    }

    func quit(_ item: DockItem, force: Bool = false) {
        guard let app = runningApp(item) else { return }
        _ = force ? app.forceTerminate() : app.terminate()
    }

    func hide(_ item: DockItem) { runningApp(item)?.hide() }

    func revealInFinder(_ item: DockItem) {
        if let url = item.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    func setPinned(_ item: DockItem, _ pinned: Bool) {
        guard item.id != DockModel.finderPath else { return }
        switch item.kind {
        case .app:
            pinnedApps.removeAll { $0 == item.id }
            if pinned { pinnedApps.append(item.id) }
        case .folder:
            pinnedOthers.removeAll { $0 == item.id }
            if pinned { pinnedOthers.append(item.id) }
        default: return
        }
        rebuild()
    }

    func emptyTrash() {
        var err: NSDictionary?
        NSAppleScript(source: "tell application \"Finder\" to empty trash")?.executeAndReturnError(&err)
        refreshTrash()
    }

    func reimportSystemDock() {
        let imported = DockModel.importSystemDock()
        pinnedApps = imported.apps
        pinnedOthers = imported.others
        rebuild()
    }

    // MARK: Drag and drop

    /// An icon dragged within WideDock: dropped on the trash it is removed, otherwise it moves in front of the target.
    func handleInternalDrop(id: String, onto target: DockItem) {
        guard id != target.id, let dragged = items.first(where: { $0.id == id }) else { return }
        if target.kind == .trash { return setPinned(dragged, false) }
        switch dragged.kind {
        case .app:
            guard id != DockModel.finderPath else { return }
            pinnedApps.removeAll { $0 == id }
            let index = pinnedApps.firstIndex(of: target.id) ?? (target.id == DockModel.finderPath ? 0 : pinnedApps.count)
            pinnedApps.insert(id, at: index)
        case .folder:
            pinnedOthers.removeAll { $0 == id }
            pinnedOthers.insert(id, at: pinnedOthers.firstIndex(of: target.id) ?? pinnedOthers.count)
        default: return
        }
        rebuild()
    }

    /// Files from Finder: apps get pinned in front of the target, folders join the right side,
    /// anything else opens with the target app or goes to the trash.
    func handleFileDrop(_ urls: [URL], onto target: DockItem?) {
        let apps = urls.filter { $0.pathExtension == "app" }.map(normalizedPath)
        if !apps.isEmpty && target?.kind != .trash {
            for path in apps where path != DockModel.finderPath {
                pinnedApps.removeAll { $0 == path }
                let index = target.flatMap { pinnedApps.firstIndex(of: $0.id) } ?? pinnedApps.count
                pinnedApps.insert(path, at: index)
            }
            return rebuild()
        }
        guard let target else { return }
        switch target.kind {
        case .trash:
            for url in urls { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
            refreshTrash()
        case .app:
            if let app = target.url {
                NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            }
        case .folder, .separator:
            let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.map(normalizedPath)
            for path in folders where !pinnedOthers.contains(path) { pinnedOthers.append(path) }
            rebuild()
        }
    }

    // MARK: Badges (read from the hidden system Dock via Accessibility)

    private func refreshBadges() {
        guard AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        let pid = dock.processIdentifier
        axQueue.async { [weak self] in
            let found = DockModel.readDockBadges(pid: pid)
            DispatchQueue.main.async {
                guard let self, found != self.badges else { return }
                self.badges = found
                self.rebuild()
            }
        }
    }

    nonisolated private static func readDockBadges(pid: pid_t) -> [String: String] {
        func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success ? value : nil
        }
        var result: [String: String] = [:]
        let root = AXUIElementCreateApplication(pid)
        for list in attr(root, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            for tile in attr(list, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                guard let label = attr(tile, "AXStatusLabel") as? String, !label.isEmpty,
                      let url = attr(tile, kAXURLAttribute) as? URL else { continue }
                result[normalizedPath(url)] = label
            }
        }
        return result
    }

    // MARK: Trash

    static var trashURL: URL {
        FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".Trash")
    }

    private func refreshTrash() {
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: DockModel.trashURL.path)) ?? []
        let full = contents.contains { $0 != ".DS_Store" }
        if full != trashFull { trashFull = full }
    }

    // MARK: Import

    static func importSystemDock() -> (apps: [String], others: [String]) {
        func paths(_ key: String) -> [String] {
            guard let tiles = CFPreferencesCopyAppValue(key as CFString, "com.apple.dock" as CFString) as? [[String: Any]] else { return [] }
            return tiles.compactMap { tile in
                guard let data = tile["tile-data"] as? [String: Any],
                      let file = data["file-data"] as? [String: Any],
                      let string = file["_CFURLString"] as? String,
                      let url = URL(string: string), url.isFileURL else { return nil }
                return normalizedPath(url)
            }
        }
        return (paths("persistent-apps"), paths("persistent-others"))
    }
}
