import AppKit
import FaderCore
import SwiftUI

@MainActor
final class VolumeHUD {
    static let shared = VolumeHUD()

    private var panel: NSPanel?
    private var hideWork: DispatchWorkItem?

    func show(title: String, value: Float, style: HUDStyle) {
        let host = NSHostingController(rootView: HUDView(title: title, value: value, style: style))
        let panel = panel ?? makePanel()
        panel.contentViewController = host
        let size = style == .compact ? NSSize(width: 220, height: 64) : NSSize(width: 280, height: 92)
        if let screen = NSScreen.main?.visibleFrame {
            panel.setFrame(NSRect(
                x: screen.midX - size.width / 2,
                y: screen.midY - 40,
                width: size.width,
                height: size.height
            ), display: true)
        }
        panel.orderFrontRegardless()
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.panel?.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        self.panel = panel
        return panel
    }
}

private struct HUDView: View {
    var title: String
    var value: Float
    var style: HUDStyle

    var body: some View {
        VStack(alignment: .leading, spacing: style == .compact ? 6 : 10) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
            ProgressView(value: Double(min(max(value, 0), 1)))
                .tint(.white)
            if style == .bar {
                Text("\(Int((value * 100).rounded())) %")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
