import Foundation
import ZIPFoundation

final class MiniAppStore: ObservableObject {
    @Published var apps: [MiniAppItem] = []
    @Published var errorMessage: String?

    private let fm = FileManager.default

    var userAppsDir: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("MiniApps", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    init() {
        reload()
    }

    func reload() {
        var result: [MiniAppItem] = []

        // 1. Load built-in mini-apps from app bundle
        if let builtInRoot = Bundle.main.url(forResource: "BuiltInApps", withExtension: nil) {
            result.append(contentsOf: scanDirectory(builtInRoot, isBuiltIn: true))
        }

        // 2. Load user-imported mini-apps from Documents/MiniApps
        let userItems = scanDirectory(userAppsDir, isBuiltIn: false)
        for item in userItems {
            if let idx = result.firstIndex(where: { $0.id == item.id }) {
                result[idx] = item
            } else {
                result.append(item)
            }
        }

        apps = result
    }

    func importZip(from externalURL: URL) throws -> MiniAppItem {
        let accessing = externalURL.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                externalURL.stopAccessingSecurityScopedResource()
            }
        }

        let tempZip = fm.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).zip")
        let tempExtract = fm.temporaryDirectory.appendingPathComponent("extract-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? fm.removeItem(at: tempZip)
            try? fm.removeItem(at: tempExtract)
        }

        try fm.copyItem(at: externalURL, to: tempZip)
        try fm.createDirectory(at: tempExtract, withIntermediateDirectories: true)
        try fm.unzipItem(at: tempZip, to: tempExtract)

        // Locate app root (either root itself has manifest.json / index.html, or single nested folder)
        let appRoot = findAppRoot(in: tempExtract)
        let manifestURL = appRoot.appendingPathComponent("manifest.json")
        let fallbackName = externalURL.deletingPathExtension().lastPathComponent

        let manifest: MiniAppManifest
        if fm.fileExists(atPath: manifestURL.path),
           let data = try? Data(contentsOf: manifestURL),
           let decoded = try? JSONDecoder().decode(MiniAppManifest.self, from: data) {
            manifest = decoded
        } else {
            let entryFile = findEntryFile(in: appRoot)
            guard entryFile != nil else {
                throw NSError(
                    domain: "DamengBox",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "未找到 index.html 或 manifest.json，请确认这是小程序 .zip 包"]
                )
            }
            manifest = MiniAppManifest(
                id: sanitizeId(fallbackName),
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

        let safeId = sanitizeId(manifest.id)
        let targetDir = userAppsDir.appendingPathComponent(safeId, isDirectory: true)
        if fm.fileExists(atPath: targetDir.path) {
            try fm.removeItem(at: targetDir)
        }
        try fm.copyItem(at: appRoot, to: targetDir)

        reload()
        guard let imported = apps.first(where: { $0.id == safeId }) else {
            throw NSError(
                domain: "DamengBox",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "导入成功但未找到入口 HTML 文件"]
            )
        }
        return imported
    }

    func deleteApp(_ item: MiniAppItem) {
        guard !item.isBuiltIn else { return }
        try? fm.removeItem(at: item.rootURL)
        reload()
    }

    private func scanDirectory(_ root: URL, isBuiltIn: Bool) -> [MiniAppItem] {
        guard let entries = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var list: [MiniAppItem] = []
        for dir in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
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

        return MiniAppItem(
            id: id,
            name: manifest?.name ?? dir.lastPathComponent,
            icon: manifest?.icon ?? (isLandscape ? "🎮" : "🧰"),
            version: manifest?.version ?? "1.0.0",
            orientation: orientation,
            entryURL: entryURL,
            rootURL: dir,
            description: manifest?.description ?? "",
            category: manifest?.category ?? (isLandscape ? "游戏" : "工具"),
            fullscreen: manifest?.fullscreen ?? isLandscape,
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
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let str = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return str.isEmpty ? "app-\(Int(Date().timeIntervalSince1970))" : str.lowercased()
    }
}
