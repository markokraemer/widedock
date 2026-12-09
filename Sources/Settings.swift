import AppKit
import ServiceManagement

@MainActor
final class Settings: ObservableObject {
    static let shared = Settings()
    private let d = UserDefaults.standard

    @Published var maxIconSize: Double { didSet { d.set(maxIconSize, forKey: "maxIconSize") } }
    @Published var spacing: Double { didSet { d.set(spacing, forKey: "spacing") } }
    @Published var sideMargin: Double { didSet { d.set(sideMargin, forKey: "sideMargin") } }
    @Published var bottomGap: Double { didSet { d.set(bottomGap, forKey: "bottomGap") } }
    @Published var hoverScale: Double { didSet { d.set(hoverScale, forKey: "hoverScale") } }
    @Published var autohide: Bool { didSet { d.set(autohide, forKey: "autohide") } }
    @Published var showLabels: Bool { didSet { d.set(showLabels, forKey: "showLabels") } }
    @Published var showRunningApps: Bool { didSet { d.set(showRunningApps, forKey: "showRunningApps") } }
    @Published var hideSystemDock: Bool {
        didSet {
            d.set(hideSystemDock, forKey: "hideSystemDock")
            SystemDock.setHidden(hideSystemDock)
        }
    }

    private init() {
        d.register(defaults: [
            "maxIconSize": 256.0,
            "spacing": 0.12,
            "sideMargin": 6.0,
            "bottomGap": 4.0,
            "hoverScale": 1.08,
            "autohide": true,
            "showLabels": true,
            "showRunningApps": true,
            "hideSystemDock": true,
        ])
        maxIconSize = d.double(forKey: "maxIconSize")
        spacing = d.double(forKey: "spacing")
        sideMargin = d.double(forKey: "sideMargin")
        bottomGap = d.double(forKey: "bottomGap")
        hoverScale = d.double(forKey: "hoverScale")
        autohide = d.bool(forKey: "autohide")
        showLabels = d.bool(forKey: "showLabels")
        showRunningApps = d.bool(forKey: "showRunningApps")
        hideSystemDock = d.bool(forKey: "hideSystemDock")
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("WideDock: launch at login failed: \(error)")
            }
        }
    }
}

/// Keeps the macOS Dock out of the way while WideDock runs, and puts it back afterwards.
/// The Dock keeps running (it owns Mission Control, minimized windows and badges); it just never shows.
enum SystemDock {
    private static let domain = "com.apple.dock" as CFString
    private static let savedKey = "savedSystemDock"
    private static let hiddenDelay = 1000.0

    static func setHidden(_ hidden: Bool) {
        let ud = UserDefaults.standard
        if hidden {
            if (CFPreferencesCopyAppValue("autohide-delay" as CFString, domain) as? Double) == hiddenDelay { return }
            if ud.dictionary(forKey: savedKey) == nil {
                var saved: [String: Any] = [:]
                for key in ["autohide", "autohide-delay", "minimize-to-application"] {
                    if let v = CFPreferencesCopyAppValue(key as CFString, domain) { saved[key] = v }
                }
                ud.set(saved, forKey: savedKey)
            }
            set("autohide", true as CFBoolean)
            set("autohide-delay", hiddenDelay as CFNumber)
            // Minimized windows would otherwise land in the invisible Dock; this keeps them reachable via the app icon.
            set("minimize-to-application", true as CFBoolean)
        } else {
            guard let saved = ud.dictionary(forKey: savedKey) else { return }
            for key in ["autohide", "autohide-delay", "minimize-to-application"] {
                set(key, saved[key] as CFPropertyList?)
            }
            ud.removeObject(forKey: savedKey)
        }
        CFPreferencesAppSynchronize(domain)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["Dock"]
        try? p.run()
    }

    private static func set(_ key: String, _ value: CFPropertyList?) {
        CFPreferencesSetAppValue(key as CFString, value, domain)
    }
}
