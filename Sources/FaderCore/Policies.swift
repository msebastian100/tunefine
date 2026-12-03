import Foundation

public enum DeviceChoiceMode: String, Codable, Equatable, Sendable {
    case priorityOnly
    case rememberLast
}

public enum OutputPolicy {
    /// Höchste Priorität ist der erste Eintrag. Neue Geräte werden unten angehängt.
    public static func resolve(
        mode: DeviceChoiceMode,
        priority: [String],
        connected: Set<String>,
        lastSwitched: String?
    ) -> String? {
        let ranked = priority.filter { connected.contains($0) }
        switch mode {
        case .priorityOnly:
            return ranked.first
        case .rememberLast:
            if let lastSwitched, connected.contains(lastSwitched) {
                return lastSwitched
            }
            return ranked.first
        }
    }

    public static func appendingNewDevices(priority: [String], seen: [String]) -> [String] {
        var order = priority
        for uid in seen where !order.contains(uid) {
            order.append(uid)
        }
        return order
    }

    public static func movingToFront(_ uid: String, priority: [String]) -> [String] {
        var order = priority.filter { $0 != uid }
        order.insert(uid, at: 0)
        return order
    }

    public static func moving(priority: [String], from offsets: IndexSet, to destination: Int) -> [String] {
        var items = priority
        let moving = offsets.sorted().map { items[$0] }
        for index in offsets.sorted(by: >) {
            items.remove(at: index)
        }
        let insertAt = destination - offsets.filter { $0 < destination }.count
        items.insert(contentsOf: moving, at: max(0, min(insertAt, items.count)))
        return items
    }
}

public struct InputDecision: Equatable, Sendable {
    public var uid: String?
    public var automatic: Bool

    public init(uid: String?, automatic: Bool) {
        self.uid = uid
        self.automatic = automatic
    }
}

public struct NamedEndpoint: Equatable, Sendable {
    public var uid: String
    public var name: String

    public init(uid: String, name: String) {
        self.uid = uid
        self.name = name
    }
}

public enum InputPolicy {
    public static func pairedInput(outputName: String, inputs: [NamedEndpoint]) -> String? {
        let wanted = normalized(outputName)
        guard !wanted.isEmpty else { return nil }
        return inputs.first { normalized($0.name) == wanted }?.uid
    }

    public static func resolve(
        mode: DeviceChoiceMode,
        priority: [String],
        connected: Set<String>,
        lastSwitched: String?,
        lastUser: String?,
        pairedInputUID: String?,
        followEnabled: Bool
    ) -> InputDecision {
        if followEnabled, let pairedInputUID, connected.contains(pairedInputUID) {
            return InputDecision(uid: pairedInputUID, automatic: true)
        }
        switch mode {
        case .rememberLast:
            let preferred = lastUser ?? lastSwitched
            if let preferred, connected.contains(preferred) {
                return InputDecision(uid: preferred, automatic: false)
            }
        case .priorityOnly:
            break
        }
        let ranked = priority.first { connected.contains($0) }
        return InputDecision(uid: ranked, automatic: false)
    }

    /// Follow bleibt nur für das Ausgabegerät aktiv, das ihn ausgelöst hat. Sonst gilt die letzte Handwahl.
    public static func selection(
        followNow: Bool,
        followActive: Bool,
        mode: DeviceChoiceMode,
        priority: [String],
        connected: Set<String>,
        lastSwitched: String?,
        lastUser: String?,
        pairedInputUID: String?,
        followEnabled: Bool
    ) -> InputDecision {
        if followEnabled, (followNow || followActive), let pairedInputUID, connected.contains(pairedInputUID) {
            return InputDecision(uid: pairedInputUID, automatic: true)
        }
        return resolve(
            mode: mode,
            priority: priority,
            connected: connected,
            lastSwitched: lastSwitched,
            lastUser: lastUser,
            pairedInputUID: pairedInputUID,
            followEnabled: false
        )
    }

    /// Ein automatischer Headset-Wechsel darf die letzte Handwahl nicht überschreiben.
    public static func rememberedUserInput(previous: String?, decision: InputDecision) -> String? {
        if decision.automatic {
            return previous
        }
        return decision.uid ?? previous
    }

    private static func normalized(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_DE"))
    }
}

public enum AppRoute: Codable, Equatable, Sendable {
    case single
    case multi(uids: [String])
}

public enum RouteResolver {
    public static func outputs(route: AppRoute, currentOutput: String?) -> [String] {
        switch route {
        case .single:
            guard let currentOutput, !currentOutput.isEmpty else { return [] }
            return [currentOutput]
        case .multi(let uids):
            var unique: [String] = []
            for uid in uids where !uid.isEmpty && !unique.contains(uid) {
                unique.append(uid)
            }
            return unique
        }
    }
}

public enum TapNeed {
    public static func required(
        volume: Float,
        muted: Bool,
        route: AppRoute,
        appEQEnabled: Bool,
        appEQFlat: Bool,
        deviceProcessing: Bool
    ) -> Bool {
        if muted || deviceProcessing { return true }
        if abs(volume - 1) > 0.004 { return true }
        if case .multi = route { return true }
        if appEQEnabled && !appEQFlat { return true }
        return false
    }
}

public struct ListedApp: Equatable, Sendable, Identifiable {
    public var bundleID: String
    public var name: String
    public var isRunning: Bool
    public var pinned: Bool
    public var isCapturing: Bool
    public var isPlayingOutput: Bool

    public var id: String { bundleID }

    public init(bundleID: String, name: String, isRunning: Bool, pinned: Bool, isCapturing: Bool = false, isPlayingOutput: Bool = false) {
        self.bundleID = bundleID
        self.name = name
        self.isRunning = isRunning
        self.pinned = pinned
        self.isCapturing = isCapturing
        self.isPlayingOutput = isPlayingOutput
    }
}

public struct RunningAppSnapshot: Equatable, Sendable {
    public var bundleID: String
    public var name: String

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

public enum AppList {
    /// Hintergrundprozesse kommen hier gar nicht erst an. Ignorierte Apps verschwinden.
    /// Mit `onlyAudible` bleiben nur Programme übrig, die gerade Ton ausgeben.
    public static func visible(
        running: [RunningAppSnapshot],
        pinned: [String],
        ignored: Set<String>,
        pinnedNames: [String: String],
        audible: Set<String> = [],
        capturing: Set<String> = [],
        playing: Set<String> = [],
        onlyAudible: Bool = false
    ) -> [ListedApp] {
        var result: [ListedApp] = []
        var seen = Set<String>()
        for app in running where !app.bundleID.isEmpty && !ignored.contains(app.bundleID) {
            if onlyAudible && !audible.contains(app.bundleID) { continue }
            if seen.contains(app.bundleID) { continue }
            seen.insert(app.bundleID)
            result.append(ListedApp(
                bundleID: app.bundleID,
                name: app.name,
                isRunning: true,
                pinned: pinned.contains(app.bundleID),
                isCapturing: capturing.contains(app.bundleID),
                isPlayingOutput: playing.contains(app.bundleID)
            ))
        }
        if onlyAudible { return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }
        for bundleID in pinned where !seen.contains(bundleID) && !ignored.contains(bundleID) {
            result.append(ListedApp(
                bundleID: bundleID,
                name: pinnedNames[bundleID] ?? bundleID,
                isRunning: false,
                pinned: true,
                isCapturing: capturing.contains(bundleID),
                isPlayingOutput: playing.contains(bundleID)
            ))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
