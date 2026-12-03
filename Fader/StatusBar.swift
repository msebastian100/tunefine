import AppKit
import SwiftUI

@MainActor
final class StatusBarController: NSObject {
    static let shared = StatusBarController()

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var panel: NSPanel?
    private var outsideMonitor: Any?
    private var iconTimer: Timer?

    func start() {
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(toggle)
        }
        refreshIcon()
        iconTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshIcon() }
        }
    }

    func refreshIcon() {
        let image = NSImage(systemSymbolName: AppModel.shared.menuSymbol, accessibilityDescription: "Fader")
        image?.isTemplate = true
        item.button?.image = image
    }

    @objc func toggle() {
        if panel?.isVisible == true {
            close()
        } else {
            open()
        }
    }

    func open() {
        let panel = makePanel()
        let width = AppModel.shared.settings.popupDensity.width
        panel.setContentSize(NSSize(width: width, height: 680))
        guard let button = item.button, let window = button.window else { return }
        let buttonFrame = window.convertToScreen(button.convert(button.bounds, to: nil))
        let size = panel.frame.size
        let origin = NSPoint(x: buttonFrame.midX - size.width / 2, y: buttonFrame.minY - size.height - 6)
        panel.setFrameOrigin(origin)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async { self?.close() }
        }
    }

    func close() {
        panel?.orderOut(nil)
        if let outsideMonitor {
            NSEvent.removeMonitor(outsideMonitor)
            self.outsideMonitor = nil
        }
    }

    private func makePanel() -> NSPanel {
        if let panel { return panel }
        let width = AppModel.shared.settings.popupDensity.width
        let host = NSHostingController(rootView: MenuBarPopup())
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 680),
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.contentViewController = host
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        self.panel = panel
        return panel
    }
}

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView())
            let window = NSWindow(contentViewController: host)
            window.title = "Einstellungen"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 720, height: 560))
            window.titlebarAppearsTransparent = true
            self.window = window
        }
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
