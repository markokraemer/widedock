import AppKit
import ApplicationServices
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AppDelegate?

    private var model: DockModel!
    private var controller: DockController!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        model = DockModel()
        controller = DockController(model: model)

        if Settings.shared.hideSystemDock { SystemDock.setHidden(true) }

        // Badges (WhatsApp's "26" etc.) are read from the hidden system Dock, which needs Accessibility.
        if !AXIsProcessTrusted() && !UserDefaults.standard.bool(forKey: "askedForAccessibility") {
            UserDefaults.standard.set(true, forKey: "askedForAccessibility")
            AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "WideDock")
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Re-import macOS Dock Items", action: #selector(reimport), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit WideDock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Never leave the user without a Dock.
        SystemDock.setHidden(false)
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 520),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "WideDock"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(model: model))
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func reimport() { model.reimportSystemDock() }
}

struct SettingsView: View {
    @ObservedObject var settings = Settings.shared
    @ObservedObject var model: DockModel
    @State private var axTrusted = AXIsProcessTrusted()

    var body: some View {
        Form {
            Section("Size") {
                LabeledContent("Current icon size", value: "\(Int(model.layout.icon)) pt")
                slider("Max icon size", $settings.maxIconSize, 48...320, "%.0f pt")
                slider("Spacing", $settings.spacing, 0...0.4, "%.2f")
                slider("Side margin", $settings.sideMargin, 0...300, "%.0f pt")
                slider("Bottom gap", $settings.bottomGap, 0...40, "%.0f pt")
                slider("Hover zoom", $settings.hoverScale, 1...1.25, "%.2f×")
            }
            Section("Behavior") {
                Toggle("Automatically hide and show", isOn: $settings.autohide)
                Toggle("Show app names on hover", isOn: $settings.showLabels)
                Toggle("Show running apps that aren't pinned", isOn: $settings.showRunningApps)
                Toggle("Hide the macOS Dock while WideDock runs", isOn: $settings.hideSystemDock)
                Toggle("Open at login", isOn: Binding(get: { settings.launchAtLogin }, set: { settings.launchAtLogin = $0 }))
            }
            Section("Badges") {
                if axTrusted {
                    Label("Accessibility granted — badges are live", systemImage: "checkmark.circle.fill")
                } else {
                    Button("Grant Accessibility to show badges…") {
                        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in axTrusted = AXIsProcessTrusted() }
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ format: String) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range)
                Text(String(format: format, value.wrappedValue)).monospacedDigit().frame(width: 56, alignment: .trailing)
            }
        }
    }
}

@main
enum WideDockMain {
    static func main() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            app.run()
        }
    }
}
