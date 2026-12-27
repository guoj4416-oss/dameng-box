import Foundation

/// Per-mini-app native data, kept OUTSIDE the app folder so store updates never wipe it.
/// Path: Documents/MiniAppData/<appID>/storage.json
enum MiniAppDataStore {
    static var rootDir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("MiniAppData", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func safeName(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let s = String(cleaned)
        return s.isEmpty ? "app" : s
    }

    static func directory(for appID: String) -> URL {
        let dir = rootDir.appendingPathComponent(safeName(appID), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func storageFile(for appID: String) -> URL {
        directory(for: appID).appendingPathComponent("storage.json")
    }

    static func remove(appID: String) {
        let dir = rootDir.appendingPathComponent(safeName(appID), isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }
}
