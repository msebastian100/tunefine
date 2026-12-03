import AppKit
import Foundation
import UserNotifications

struct ReleaseInfo: Sendable {
    var version: String
    var notes: String
    var downloadURL: URL
}

enum UpdateCheck: Sendable {
    case upToDate(String)
    case available(ReleaseInfo)
}

enum UpdateError: LocalizedError {
    case noRelease
    case missingAsset
    case unsigned
    case installFailed

    var errorDescription: String? {
        switch self {
        case .noRelease: return "Für dieses Repository gibt es noch kein Release."
        case .missingAsset: return "Im Release liegt kein Zip."
        case .unsigned: return "Die App im Release ist nicht signiert."
        case .installFailed: return "Die Installation ist fehlgeschlagen."
        }
    }
}

final class UpdateController: @unchecked Sendable {
    static let shared = UpdateController()

    func check(owner: String, repo: String) async throws -> UpdateCheck {
        let ownerPart = owner.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? owner
        let repoPart = repo.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? repo
        guard let url = URL(string: "https://api.github.com/repos/\(ownerPart)/\(repoPart)/releases/latest") else {
            throw UpdateError.noRelease
        }
        var request = URLRequest(url: url)
        request.setValue("Fader", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw UpdateError.noRelease }
        if http.statusCode == 404 { throw UpdateError.noRelease }
        guard http.statusCode == 200 else { throw UpdateError.noRelease }
        let decoded = try JSONDecoder().decode(GitHubRelease.self, from: data)
        let remote = decoded.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        let local = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        guard Self.isNewer(remote, than: local) else { return .upToDate(local) }
        let zips = decoded.assets.filter { $0.name.lowercased().hasSuffix(".zip") }
        guard let asset = zips.first(where: { $0.name == "Fader-macos-universal.zip" }) ?? zips.first else {
            throw UpdateError.missingAsset
        }
        let notes = decoded.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return .available(ReleaseInfo(version: remote, notes: notes, downloadURL: asset.browser_download_url))
    }

    func install(_ release: ReleaseInfo) async throws {
        let (zip, _) = try await URLSession.shared.download(from: release.downloadURL)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FaderUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", zip.path, folder.path]
        try unzip.run()
        unzip.waitUntilExit()
        guard unzip.terminationStatus == 0,
              let app = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" })
        else { throw UpdateError.installFailed }
        guard Self.isSigned(app) else { throw UpdateError.unsigned }
        let destination = Bundle.main.bundleURL
        let script = """
        while /usr/bin/pgrep -f "\(destination.path)" >/dev/null; do /bin/sleep 0.2; done
        /bin/rm -rf "\(destination.path)"
        /bin/mv "\(app.path)" "\(destination.path)"
        /usr/bin/open "\(destination.path)"
        """
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/bash")
        helper.arguments = ["-c", script]
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    static func isNewer(_ remote: String, than local: String) -> Bool {
        let left = components(remote)
        let right = components(local)
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    private static func components(_ version: String) -> [Int] {
        version.split(separator: ".").map { Int($0) ?? 0 }
    }

    private static func isSigned(_ app: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = ["-dv", "--verbose=4", app.path]
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(data: data, encoding: .utf8) ?? ""
        if process.terminationStatus != 0 { return false }
        if text.contains("Signature=adhoc") { return false }
        return text.contains("Authority=")
    }
}

private struct GitHubRelease: Decodable {
    var tag_name: String
    var body: String?
    var assets: [Asset]

    struct Asset: Decodable {
        var name: String
        var browser_download_url: URL
    }
}
