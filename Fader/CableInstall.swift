import Foundation

enum CableInstaller {
    static let maximum = 8
    private static let signIdentity = "Apple Development: basti-unterwegs@mallach.de (3866H775P5)"

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Library/Audio/Plug-Ins/HAL/FaderCable.driver")
    }

    static func apply(enabled: Bool, count: Int, names: [String]) -> String {
        let wanted = min(maximum, max(1, count))
        if !enabled {
            return runAdmin("rm -rf /Library/Audio/Plug-Ins/HAL/FaderCable.driver && killall coreaudiod")
                ? "Die virtuellen Kabel sind aus."
                : "Die Kabel konnten nicht entfernt werden."
        }
        guard let binary = Bundle.main.url(forResource: "FaderCable", withExtension: nil),
              let plist = Bundle.main.url(forResource: "FaderCable-Info", withExtension: "plist") else {
            return "Das Kabel liegt nicht in der App."
        }
        let staged = URL(fileURLWithPath: "/tmp/FaderCable.driver")
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: staged)
        do {
            try fileManager.createDirectory(at: staged.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
            try fileManager.copyItem(at: binary, to: staged.appendingPathComponent("Contents/MacOS/FaderCable"))
            try fileManager.copyItem(at: plist, to: staged.appendingPathComponent("Contents/Info.plist"))
        } catch {
            return "Das Kabel ließ sich nicht vorbereiten."
        }
        guard writeInstallInfo(count: wanted, names: names) else { return "Die Namen ließen sich nicht schreiben." }
        guard shell("/usr/bin/codesign --force --sign \"\(signIdentity)\" /tmp/FaderCable.driver") == 0 else {
            return "Das Kabel ließ sich nicht signieren."
        }
        let install = "rm -rf /Library/Audio/Plug-Ins/HAL/FaderCable.driver && mkdir -p /Library/Audio/Plug-Ins/HAL && cp -R /tmp/FaderCable.driver /Library/Audio/Plug-Ins/HAL/FaderCable.driver && killall coreaudiod"
        return runAdmin(install) ? "\(wanted) Kabel werden installiert. Der Ton setzt kurz aus." : "Die Installation wurde abgebrochen."
    }

    private static func writeInstallInfo(count: Int, names: [String]) -> Bool {
        let url = URL(fileURLWithPath: "/tmp/FaderCable.driver/Contents/Info.plist")
        guard var plist = NSDictionary(contentsOf: url) as? [String: Any] else { return false }
        plist["FaderCableCount"] = count
        plist["FaderCableNames"] = (0..<count).map { index in
            let fallback = index == 0 ? "Stream" : index == 1 ? "Zweiton" : "Kabel \(index + 1)"
            let raw = names.indices.contains(index) ? names[index].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            return raw.isEmpty ? fallback : String(raw.prefix(40))
        }
        return (plist as NSDictionary).write(to: url, atomically: true)
    }

    private static func runAdmin(_ command: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "do shell script \"\(command)\" with administrator privileges"]
        try? process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    @discardableResult
    private static func shell(_ command: String) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        try? process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }
}
