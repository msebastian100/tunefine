import SwiftUI

struct UpdateAvailableView: View {
    @Bindable private var model = AppModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Neue Version")
                    .font(.title2.bold())
                if let release = model.offeredUpdate {
                    Text("Version \(release.version)")
                        .foregroundStyle(.secondary)
                }
            }
            ScrollView {
                Text(notes)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(minHeight: 140, maxHeight: 280)
            HStack {
                Button("Später") {
                    UpdatePromptWindow.shared.close()
                }
                Spacer()
                Button(model.updateBusy ? "Lädt…" : "Laden und installieren") {
                    Task { await model.downloadOfferedUpdate() }
                }
                .disabled(model.offeredUpdate == nil || model.updateBusy)
            }
            if let updateError = model.updateError, model.updateBusy == false {
                Text(updateError)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    private var notes: AttributedString {
        let raw = model.offeredUpdate?.notes ?? ""
        if raw.isEmpty {
            return AttributedString("Für dieses Release gibt es keine Änderungsnotizen.")
        }
        return (try? AttributedString(markdown: raw, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(raw)
    }
}

@MainActor
final class UpdatePromptWindow: NSObject, NSWindowDelegate {
    static let shared = UpdatePromptWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: UpdateAvailableView())
            let window = NSWindow(contentViewController: host)
            window.title = "Update"
            window.styleMask = [.titled, .closable]
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            self.window = window
        }
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard !AppModel.shared.updateBusy else { return }
        AppModel.shared.rememberDismissedUpdate()
    }
}
