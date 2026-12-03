import AppKit
import CoreAudio
import Darwin
import FaderCore

enum ProcessHost {
    private static let responsiblePID: (@convention(c) (Int32) -> Int32)? = {
        guard let symbol = dlsym(dlopen("/usr/lib/libSystem.B.dylib", RTLD_LAZY), "responsibility_get_pid_responsible_for_pid") else {
            return nil
        }
        return unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Int32).self)
    }()

    /// Safari gibt YouTube über einen WebKit-Helfer aus. Dessen zuständige App ist Safari.
    static func bundleID(for pid: pid_t) -> String? {
        let resolved = responsiblePID?(pid) ?? pid
        let target: pid_t = resolved > 0 ? resolved : pid
        guard let bundleID = NSRunningApplication(processIdentifier: target)?.bundleIdentifier, !bundleID.isEmpty else {
            return nil
        }
        return bundleID
    }

    struct Grouped {
        var ids: [String: [AudioObjectID]] = [:]
        var playing: Set<String> = []
        var capturing: Set<String> = []
    }

    static func grouped(_ processes: [AudioProcessInfo]) -> Grouped {
        var grouped = Grouped()
        for process in processes {
            let host = bundleID(for: process.pid) ?? process.bundleID
            guard !host.isEmpty else { continue }
            if process.isPlaying {
                grouped.playing.insert(host)
                grouped.ids[host, default: []].append(process.objectID)
            }
            if process.isCapturing {
                grouped.capturing.insert(host)
            }
        }
        return grouped
    }
}
