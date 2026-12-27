import Foundation
import ZIPFoundation

struct PendingImport: Identifiable {
    let id = UUID()
    let tempZipURL: URL
    let manifest: MiniAppManifest
    let existingApp: MiniAppItem
}

final class MiniAppStore: ObservableObject {
    @Published var apps: [MiniAppItem] = []
    @Published var hiddenBuiltInIds: Set<String> = []
    @Published var errorMessage: String?

    private let fm = FileManager.default
    private let hiddenKey = "DamengBox.hiddenBuiltInIds"

    var userAppsDir: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("MiniApps", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        if let saved = UserDefaults.standard.array(forKey: hiddenKey) as? [String] {
            hiddenBuiltInIds = Set(saved)
        }
        reload()
    }

    func reload() {
        var result: [MiniAppItem] = []

        // 1. Load built-in mini-apps (unless user hid them)
        if let builtInRoot = Self.builtInAppsRoot() {
            let builtIns = scanDirectory(builtInRoot, isBuiltIn: true)
            result.append(contentsOf: builtIns.filter { !hiddenBuiltInIds.contains($0.id) })
        }

        // 2. Load ALL user-imported mini-apps from Documents/MiniApps (never drop existing items)
        let userItems = scanDirectory(userAppsDir, isBuiltIn: false)
        for item in userItems {
            if let idx = result.firstIndex(where: { $0.id == item.id && $0.isBuiltIn }) {
                result[idx] = item
            } else {
                result.append(item)
            }
        }

        apps = result
    }

    /// Inspect a .zip and return either an imported MiniAppItem or a PendingImport if the same manifest.id already exists.
    func importZip(from externalURL: URL, overwriteExistingId: String? = nil, forceKeepBoth: Bool = false) throws -> (item: MiniAppItem?, conflict: PendingImport?) {
        let accessing = externalURL.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                externalURL.stopAccessingSecurityScopedResource()
            }
        }

        let stagingDir = fm.temporaryDirectory.appendingPathComponent("dm-staging-\(UUID().uuidString)", isDirectory: true)
        let tempZip = stagingDir.appendingPathComponent(externalURL.lastPathComponent)
        let tempExtract = stagingDir.appendingPathComponent("extract", isDirectory: true)

        try fm.createDirectory(at: tempExtract, withIntermediateDirectories: true)
        try fm.copyItem(at: externalURL, to: tempZip)
        try fm.unzipItem(at: tempZip, to: tempExtract)

        let appRoot = findAppRoot(in: tempExtract)
        let manifestURL = appRoot.appendingPathComponent("manifest.json")
        let fallbackName = externalURL.deletingPathExtension().lastPathComponent

        var manifest: MiniAppManifest
        if fm.fileExists(atPath: manifestURL.path),
           let data = try? Data(contentsOf: manifestURL),
           let decoded = try? JSONDecoder().decode(MiniAppManifest.self, from: data) {
            manifest = decoded
        } else {
            let entryFile = findEntryFile(in: appRoot)
            guard entryFile != nil else {
                try? fm.removeItem(at: stagingDir)
                throw NSError(
                    domain: "DamengBox",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "未找到 index.html 或 manifest.json，请确认这是小程序 .zip 包"]
                )
            }
            manifest = MiniAppManifest(
                id: uniqueId(from: fallbackName),
                name: fallbackName,
                icon: "🧩",
                version: "1.0.0",
                orientation: "portrait",
                entry: entryFile,
                description: "已导入的离线小程序",
                category: "工具",
                fullscreen: false
            )
        }

        let normalizedId = sanitizeId(manifest.id)
        let existingUserApp = apps.first(where: { $0.id == normalizedId && !$0.isBuiltIn })

        // If the same manifest.id already exists and user hasn't decided yet, ask instead of silently deleting!
        if let existing = existingUserApp, overwriteExistingId == nil && !forceKeepBoth {
            let persistentTemp = fm.temporaryDirectory.appendingPathComponent("dm-conflict-\(UUID().uuidString).zip")
            try? fm.removeItem(at: persistentTemp)
            try fm.copyItem(at: tempZip, to: persistentTemp)
            try? fm.removeItem(at: stagingDir)
            return (nil, PendingImport(tempZipURL: persistentTemp, manifest: manifest, existingApp: existing))
        }

        let finalId: String
        let targetDir: URL

        if let overwriteId = overwriteExistingId, let existing = apps.first(where: { $0.id == overwriteId && !$0.isBuiltIn }) {
            // Safe atomic overwrite in place: keep old folder until copy succeeds!
            finalId = existing.id
            targetDir = existing.rootURL
        } else if forceKeepBoth || existingUserApp != nil {
            // Never overwrite: generate a brand-new unique folder & ID
            finalId = uniqueId(from: normalizedId)
            targetDir = userAppsDir.appendingPathComponent(finalId, isDirectory: true)
            manifest.id = finalId
        } else {
            // Fresh install into its own unique folder
            finalId = normalizedId
            let candidate = userAppsDir.appendingPathComponent(finalId, isDirectory: true)
            if fm.fileExists(atPath: candidate.path) {
                let fresh = uniqueId(from: finalId)
                manifest.id = fresh
                targetDir = userAppsDir.appendingPathComponent(fresh, isDirectory: true)
            } else {
                targetDir = candidate
            }
        }

        // Write updated manifest.json with the resolved unique id so future reloads match accurately
        manifest.id = finalId
        if manifest.entry == nil {
            manifest.entry = findEntryFile(in: appRoot) ?? "index.html"
        }
        if let encoded = try? JSONEncoder().encode(manifest) {
            try? encoded.write(to: appRoot.appendingPathComponent("manifest.json"))
        }

        // Atomic swap: copy to sibling temp, then replace target only after copy succeeds
        let siblingNew = userAppsDir.appendingPathComponent(".tmp-\(UUID().uuidString)", isDirectory: true)
        try fm.copyItem(at: appRoot, to: siblingNew)

        if fm.fileExists(atPath: targetDir.path) {
            let backup = userAppsDir.appendingPathComponent(".bak-\(UUID().uuidString)", isDirectory: true)
            try fm.moveItem(at: targetDir, to: backup)
            do {
                try fm.moveItem(at: siblingNew, to: targetDir)
                try? fm.removeItem(at: backup)
            } catch {
                // Rollback so old app data is never lost
                try? fm.moveItem(at: backup, to: targetDir)
                try? fm.removeItem(at: siblingNew)
                try? fm.removeItem(at: stagingDir)
                throw error
            }
        } else {
            try fm.moveItem(at: siblingNew, to: targetDir)
        }

        try? fm.removeItem(at: stagingDir)
        MiniAppWebViewPool.shared.evict(finalId)
        reload()

        guard let imported = apps.first(where: { $0.id == finalId }) else {
            throw NSError(
                domain: "DamengBox",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "导入成功但未找到入口 HTML 文件"]
            )
        }
        return (imported, nil)
    }

    func deleteApp(_ item: MiniAppItem) {
        if item.isBuiltIn {
            hiddenBuiltInIds.insert(item.id)
            UserDefaults.standard.set(Array(hiddenBuiltInIds), forKey: hiddenKey)
        } else {
            try? fm.removeItem(at: item.rootURL)
            MiniAppDataStore.remove(appID: item.id)
            MiniAppWebViewPool.shared.evict(item.id)
        }
        reload()
    }

    func restoreAllBuiltIns() {
        hiddenBuiltInIds.removeAll()
        UserDefaults.standard.removeObject(forKey: hiddenKey)
        reload()
    }

    /// Reload hidden built-in ids from UserDefaults (used after restoring a backup) and refresh apps.
    func refreshHiddenBuiltInsFromDefaults() {
        if let saved = UserDefaults.standard.array(forKey: hiddenKey) as? [String] {
            hiddenBuiltInIds = Set(saved)
        } else {
            hiddenBuiltInIds = []
        }
        reload()
    }

    /// Locate BuiltInApps in the app bundle root (XcodeGen) or the SwiftPM resource bundle (xtool build).
    private static func builtInAppsRoot() -> URL? {
        if let url = Bundle.main.url(forResource: "BuiltInApps", withExtension: nil) {
            return url
        }
        #if SWIFT_PACKAGE
        return Bundle.module.url(forResource: "BuiltInApps", withExtension: nil)
        #else
        return nil
        #endif
    }

    private func scanDirectory(_ root: URL, isBuiltIn: Bool) -> [MiniAppItem] {
        guard let entries = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var list: [MiniAppItem] = []
        for dir in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if dir.lastPathComponent.hasPrefix(".") { continue }
            let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            if let item = loadAppItem(from: dir, isBuiltIn: isBuiltIn) {
                list.append(item)
            }
        }
        return list
    }

    private func loadAppItem(from dir: URL, isBuiltIn: Bool) -> MiniAppItem? {
        let manifestURL = dir.appendingPathComponent("manifest.json")
        var manifest: MiniAppManifest?
        if fm.fileExists(atPath: manifestURL.path),
           let data = try? Data(contentsOf: manifestURL) {
            manifest = try? JSONDecoder().decode(MiniAppManifest.self, from: data)
        }

        let entryName = manifest?.entry ?? "index.html"
        let entryURL = dir.appendingPathComponent(entryName)
        guard fm.fileExists(atPath: entryURL.path) else { return nil }

        let id = sanitizeId(manifest?.id ?? dir.lastPathComponent)
        let orientation = (manifest?.orientation ?? "portrait").lowercased()
        let isLandscape = orientation == "landscape"

        // Optional custom image icon inside the mini-app bundle (e.g. "icon.png").
        var iconFilePath: String? = nil
        if let name = manifest?.iconFile,
           !name.isEmpty,
           !name.hasPrefix("/"),
           !name.contains("..") {
            let candidate = dir.appendingPathComponent(name)
            let ext = candidate.pathExtension.lowercased()
            if fm.fileExists(atPath: candidate.path),
               ["png", "jpg", "jpeg", "webp"].contains(ext) {
                iconFilePath = candidate.path
            }
        }

        return MiniAppItem(
            id: id,
            name: manifest?.name ?? dir.lastPathComponent,
            icon: manifest?.icon ?? (isLandscape ? "🎮" : "🧰"),
            iconFile: iconFilePath,
            version: manifest?.version ?? "1.0.0",
            versionCode: manifest?.versionCode,
            orientation: orientation,
            entryURL: entryURL,
            rootURL: dir,
            description: manifest?.description ?? "",
            category: manifest?.category ?? (isLandscape ? "游戏" : "工具"),
            fullscreen: manifest?.fullscreen ?? isLandscape,
            showCloseButton: manifest?.showCloseButton ?? true,
            defaultHeaders: manifest?.defaultHeaders ?? [:],
            isBuiltIn: isBuiltIn
        )
    }

    private func findAppRoot(in extractDir: URL) -> URL {
        if fm.fileExists(atPath: extractDir.appendingPathComponent("manifest.json").path) ||
            fm.fileExists(atPath: extractDir.appendingPathComponent("index.html").path) {
            return extractDir
        }
        let items = (try? fm.contentsOfDirectory(
            at: extractDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let subDirs = items.filter {
            $0.lastPathComponent != "__MACOSX" &&
            ((try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false)
        }
        if subDirs.count == 1 {
            return subDirs[0]
        }
        return extractDir
    }

    private func findEntryFile(in dir: URL) -> String? {
        if fm.fileExists(atPath: dir.appendingPathComponent("index.html").path) {
            return "index.html"
        }
        let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return items.first(where: { $0.pathExtension.lowercased() == "html" })?.lastPathComponent
    }

    private func sanitizeId(_ raw: String) -> String {
        let asciiAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let cleaned = raw.unicodeScalars.map { asciiAllowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(cleaned)
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if collapsed.isEmpty {
            return "app-\(abs(raw.hashValue))"
        }
        return collapsed.lowercased()
    }

    private func uniqueId(from base: String) -> String {
        let prefix = sanitizeId(base)
        let suffix = String(UUID().uuidString.prefix(6)).lowercased()
        return "\(prefix)-\(suffix)"
    }
}
