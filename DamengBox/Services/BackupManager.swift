import Foundation
import Combine
import UIKit
import WebKit
import ZIPFoundation

struct BackupAppInfo: Codable {
    var id: String
    var name: String
    var version: String
    var versionCode: Int?
    var hasFiles: Bool
    var hasNativeStorage: Bool
    var hasWebStorage: Bool
}

struct BackupMeta: Codable {
    var schema: Int
    var createdAt: Date
    var boxVersion: String
    var mode: String // "full" | "data"
    var apps: [BackupAppInfo]
}

struct BackupFileItem: Identifiable {
    let url: URL
    let fileName: String
    let createdAt: Date
    let size: Int64
    let mode: String
    var id: String { url.path }
}

/// Local backup / restore for installed mini-apps, native storage, per-app localStorage and settings.
final class BackupManager: ObservableObject {
    @Published var isBusy = false
    @Published var statusText: String?
    @Published var errorText: String?
    @Published var backups: [BackupFileItem] = []
    @Published var folderDisplayName: String = ""
    @Published var lastBackupDate: Date?
    /// True when a backup folder was chosen earlier but its bookmark can no longer be resolved
    /// (common after re-installing / re-signing the app). UI should ask the user to pick it again.
    @Published var bookmarkInvalid = false

    static let backupPrefix = "DamengBoxBackup-"
    static let maxBackupsToKeep = 5

    init() {
        folderDisplayName = AppSettings.backupFolderName ?? "默认（盒子内 Documents/Backups）"
        lastBackupDate = AppSettings.lastBackupAt
    }

    // MARK: - Backup directory

    var sandboxBackupDir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("Backups", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Resolve the previously chosen external folder. Returns nil if no bookmark or if the
    /// bookmark can no longer be resolved / the folder is not listable (e.g. after re-signing).
    private func resolveExternalFolder() -> (url: URL, scoped: Bool)? {
        guard let bookmark = AppSettings.backupFolderBookmark else { return nil }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { return nil }
        let started = url.startAccessingSecurityScopedResource()
        let listable = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil
        guard listable else {
            if started { url.stopAccessingSecurityScopedResource() }
            return nil
        }
        return (url, started)
    }

    /// Resolve the chosen external folder bookmark (if any), falling back to the sandbox Backups dir.
    func resolvedBackupDirectory() -> (url: URL, scoped: Bool) {
        if let ext = resolveExternalFolder() {
            return (ext.url, ext.scoped)
        }
        return (sandboxBackupDir, false)
    }

    func setBackupFolder(_ url: URL) {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try url.bookmarkData(
                options: .minimalBookmark,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            AppSettings.backupFolderBookmark = data
            AppSettings.backupFolderName = url.lastPathComponent
            folderDisplayName = url.lastPathComponent
            errorText = nil
            statusText = "备份文件夹已设为「\(url.lastPathComponent)」"
            refreshBackups()
        } catch {
            errorText = "保存文件夹授权失败：\(error.localizedDescription)"
        }
    }

    func clearBackupFolder() {
        AppSettings.backupFolderBookmark = nil
        AppSettings.backupFolderName = nil
        folderDisplayName = "默认（盒子内 Documents/Backups）"
        refreshBackups()
    }

    func refreshBackups() {
        let fm = FileManager.default
        var list: [BackupFileItem] = []
        var seen = Set<String>()
        var scopedURL: URL?
        if AppSettings.backupFolderBookmark != nil {
            if let ext = resolveExternalFolder() {
                bookmarkInvalid = false
                if ext.scoped { scopedURL = ext.url }
                collectBackups(in: ext.url, into: &list, seen: &seen)
            } else {
                bookmarkInvalid = true
            }
        } else {
            bookmarkInvalid = false
        }
        // Always include the sandbox Backups folder so a zip copied there via the Files app still shows up.
        collectBackups(in: sandboxBackupDir, into: &list, seen: &seen)
        if let scopedURL = scopedURL {
            scopedURL.stopAccessingSecurityScopedResource()
        }
        backups = list.sorted { $0.createdAt > $1.createdAt }
    }

    private func collectBackups(in dir: URL, into list: inout [BackupFileItem], seen: inout Set<String>) {
        let fm = FileManager.default
        let urls = (try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        )) ?? []
        for u in urls {
            let name = u.lastPathComponent
            guard name.hasPrefix(Self.backupPrefix), u.pathExtension.lowercased() == "zip" else { continue }
            guard !seen.contains(u.path) else { continue }
            seen.insert(u.path)
            let size = Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            let mode = name.contains("-full") ? "full" : "data"
            list.append(BackupFileItem(url: u, fileName: name, createdAt: date, size: size, mode: mode))
        }
    }

    // MARK: - Create backup

    static func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    func autoBackupIfNeeded(apps: [MiniAppItem]) async {
        let interval = AppSettings.backupIntervalDays
        guard interval > 0 else { return }
        if let last = AppSettings.lastBackupAt,
           Date().timeIntervalSince(last) < Double(interval) * 86400 - 120 {
            return
        }
        guard apps.contains(where: { !$0.isBuiltIn }) else { return }
        let mode = AppSettings.autoBackupMode == "full" ? "full" : "data"
        await createBackup(apps: apps, mode: mode)
    }

    /// Create a backup zip. When `forExport` is true the zip is kept in the temp directory and returned
    /// (for the share sheet), instead of being copied into the backup folder.
    @discardableResult
    func createBackup(apps: [MiniAppItem], mode: String, forExport: Bool = false) async -> URL? {
        if isBusy { return nil }
        isBusy = true
        errorText = nil
        statusText = forExport ? "正在打包备份…" : "正在备份（\(mode == "full" ? "完整" : "仅数据")）…"

        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("dm-backup-stage-\(UUID().uuidString)", isDirectory: true)
        let zipURL = fm.temporaryDirectory.appendingPathComponent("\(Self.backupPrefix)\(Self.timestamp())-\(mode).zip")
        var exportedURL: URL?
        defer {
            try? fm.removeItem(at: staging)
            if exportedURL == nil {
                try? fm.removeItem(at: zipURL)
            }
            isBusy = false
        }

        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let userApps = apps.filter { !$0.isBuiltIn }

            // 1. WebStorage (per-app localStorage snapshot)
            let webDir = staging.appendingPathComponent("WebStorage", isDirectory: true)
            try fm.createDirectory(at: webDir, withIntermediateDirectories: true)
            var webSaved: Set<String> = []
            for app in userApps {
                if let json = await HiddenWebStorage.readLocalStorage(for: app), !json.isEmpty, json != "{}" {
                    let file = webDir.appendingPathComponent("\(app.id).json")
                    try? json.write(to: file, atomically: true, encoding: .utf8)
                    webSaved.insert(app.id)
                }
            }

            // 2. Native storage (Documents/MiniAppData/<id>/storage.json)
            var nativeSaved: Set<String> = []
            for app in userApps {
                let src = MiniAppDataStore.storageFile(for: app.id)
                if fm.fileExists(atPath: src.path) {
                    let dest = staging.appendingPathComponent("AppData/\(app.id)/storage.json")
                    try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? fm.copyItem(at: src, to: dest)
                    nativeSaved.insert(app.id)
                }
            }

            // 3. App files (full mode only, skip .cache)
            var filesSaved: Set<String> = []
            if mode == "full" {
                for app in userApps {
                    let dest = staging.appendingPathComponent("MiniApps/\(app.id)", isDirectory: true)
                    try copyDirectorySkippingCache(from: app.rootURL, to: dest)
                    filesSaved.insert(app.id)
                }
            }

            // 4. Settings snapshot
            var prefs: [String: Any] = [:]
            if let hidden = UserDefaults.standard.array(forKey: "DamengBox.hiddenBuiltInIds") {
                prefs["hiddenBuiltInIds"] = hidden
            }
            if let storeURL = UserDefaults.standard.string(forKey: "DamengBox.storeCatalogURL"), !storeURL.isEmpty {
                prefs["storeCatalogURL"] = storeURL
            }
            prefs["threeFingerExitEnabled"] = AppSettings.threeFingerExitEnabled
            prefs["backupIntervalDays"] = AppSettings.backupIntervalDays
            prefs["autoBackupMode"] = AppSettings.autoBackupMode
            let prefsURL = staging.appendingPathComponent("Settings/prefs.json")
            try fm.createDirectory(at: prefsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: prefs, options: [.prettyPrinted])
                .write(to: prefsURL)

            // 5. backup.json meta
            let meta = BackupMeta(
                schema: 1,
                createdAt: Date(),
                boxVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.6.0",
                mode: mode,
                apps: userApps.map { app in
                    BackupAppInfo(
                        id: app.id,
                        name: app.name,
                        version: app.version,
                        versionCode: app.versionCode,
                        hasFiles: filesSaved.contains(app.id),
                        hasNativeStorage: nativeSaved.contains(app.id),
                        hasWebStorage: webSaved.contains(app.id)
                    )
                }
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(meta).write(to: staging.appendingPathComponent("backup.json"))

            // 6. Zip staging dir
            try? fm.removeItem(at: zipURL)
            try fm.zipItem(at: staging, to: zipURL, shouldKeepParent: false)

            if forExport {
                exportedURL = zipURL
                statusText = "备份已打包，可在分享面板里存到「文件」或 iCloud 云盘"
                return zipURL
            }

            // 7. Copy into target backup directory
            let dest = resolvedBackupDirectory()
            defer { if dest.scoped { dest.url.stopAccessingSecurityScopedResource() } }
            try fm.createDirectory(at: dest.url, withIntermediateDirectories: true)
            let finalURL = dest.url.appendingPathComponent(zipURL.lastPathComponent)
            if fm.fileExists(atPath: finalURL.path) {
                try? fm.removeItem(at: finalURL)
            }
            do {
                try fm.copyItem(at: zipURL, to: finalURL)
            } catch {
                let data = try Data(contentsOf: zipURL)
                try data.write(to: finalURL, options: .atomic)
            }
            pruneOldBackups(in: dest.url)

            AppSettings.lastBackupAt = Date()
            lastBackupDate = AppSettings.lastBackupAt
            refreshBackups()
            statusText = "备份完成：\(zipURL.lastPathComponent)"
            return nil
        } catch {
            errorText = "备份失败：\(error.localizedDescription)"
            statusText = nil
            return nil
        }
    }

    private func pruneOldBackups(in dir: URL) {
        let fm = FileManager.default
        let urls = ((try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(Self.backupPrefix) && $0.pathExtension.lowercased() == "zip" }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return da > db
            }
        for old in urls.dropFirst(Self.maxBackupsToKeep) {
            try? fm.removeItem(at: old)
        }
    }

    private func copyDirectorySkippingCache(from src: URL, to dst: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        let items = try fm.contentsOfDirectory(at: src, includingPropertiesForKeys: [.isDirectoryKey], options: [])
        for item in items {
            let name = item.lastPathComponent
            if name == ".cache" || name == ".DS_Store" { continue }
            let target = dst.appendingPathComponent(name)
            let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                try copyDirectorySkippingCache(from: item, to: target)
            } else {
                try fm.copyItem(at: item, to: target)
            }
        }
    }

    // MARK: - Restore

    func restore(from backupURL: URL, into store: MiniAppStore) async {
        if isBusy { return }
        isBusy = true
        errorText = nil
        statusText = "正在读取备份…"

        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("dm-restore-\(UUID().uuidString)", isDirectory: true)
        let scoped = backupURL.startAccessingSecurityScopedResource()
        defer {
            if scoped { backupURL.stopAccessingSecurityScopedResource() }
            try? fm.removeItem(at: temp)
            isBusy = false
        }

        do {
            try fm.createDirectory(at: temp, withIntermediateDirectories: true)
            let localZip = temp.appendingPathComponent("backup.zip")
            if fm.fileExists(atPath: localZip.path) { try? fm.removeItem(at: localZip) }
            try fm.copyItem(at: backupURL, to: localZip)

            let extract = temp.appendingPathComponent("extract", isDirectory: true)
            try fm.unzipItem(at: localZip, to: extract)
            let root = Self.findMetaRoot(in: extract)

            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let metaData = try Data(contentsOf: root.appendingPathComponent("backup.json"))
            let meta = try decoder.decode(BackupMeta.self, from: metaData)

            // 1. Settings
            let prefsURL = root.appendingPathComponent("Settings/prefs.json")
            if let data = try? Data(contentsOf: prefsURL),
               let prefs = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                if let hidden = prefs["hiddenBuiltInIds"] as? [String] {
                    UserDefaults.standard.set(hidden, forKey: "DamengBox.hiddenBuiltInIds")
                }
                if let storeURL = prefs["storeCatalogURL"] as? String, !storeURL.isEmpty {
                    UserDefaults.standard.set(storeURL, forKey: "DamengBox.storeCatalogURL")
                }
                if let three = prefs["threeFingerExitEnabled"] as? Bool {
                    AppSettings.threeFingerExitEnabled = three
                }
                if let interval = prefs["backupIntervalDays"] as? Int {
                    AppSettings.backupIntervalDays = interval
                }
                if let autoMode = prefs["autoBackupMode"] as? String {
                    AppSettings.autoBackupMode = autoMode
                }
            }

            // 2. Mini-app files (full backup)
            var restoredApps = 0
            let miniRoot = root.appendingPathComponent("MiniApps", isDirectory: true)
            if fm.fileExists(atPath: miniRoot.path) {
                let ids = (try? fm.contentsOfDirectory(atPath: miniRoot.path)) ?? []
                for id in ids where !id.hasPrefix(".") {
                    let src = miniRoot.appendingPathComponent(id, isDirectory: true)
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: src.path, isDirectory: &isDir), isDir.boolValue else { continue }
                    let dst = store.userAppsDir.appendingPathComponent(id, isDirectory: true)
                    let staged = store.userAppsDir.appendingPathComponent(".restore-\(UUID().uuidString)", isDirectory: true)
                    try? fm.removeItem(at: staged)
                    try fm.copyItem(at: src, to: staged)
                    if fm.fileExists(atPath: dst.path) {
                        let old = store.userAppsDir.appendingPathComponent(".old-\(UUID().uuidString)", isDirectory: true)
                        try? fm.removeItem(at: old)
                        try fm.moveItem(at: dst, to: old)
                        do {
                            try fm.moveItem(at: staged, to: dst)
                            try? fm.removeItem(at: old)
                        } catch {
                            try? fm.moveItem(at: old, to: dst)
                            try? fm.removeItem(at: staged)
                            throw error
                        }
                    } else {
                        try fm.moveItem(at: staged, to: dst)
                    }
                    MiniAppWebViewPool.shared.evict(id)
                    restoredApps += 1
                }
            }

            // 3. Native storage
            let dataRoot = root.appendingPathComponent("AppData", isDirectory: true)
            if fm.fileExists(atPath: dataRoot.path) {
                let ids = (try? fm.contentsOfDirectory(atPath: dataRoot.path)) ?? []
                for id in ids where !id.hasPrefix(".") {
                    let srcFile = dataRoot.appendingPathComponent(id).appendingPathComponent("storage.json")
                    guard fm.fileExists(atPath: srcFile.path) else { continue }
                    let destFile = MiniAppDataStore.storageFile(for: id)
                    try? fm.createDirectory(at: destFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? fm.removeItem(at: destFile)
                    try? fm.copyItem(at: srcFile, to: destFile)
                }
            }

            // 4. Refresh app list before restoring WebStorage
            store.refreshHiddenBuiltInsFromDefaults()
            let appsNow = store.apps
            let webRoot = root.appendingPathComponent("WebStorage", isDirectory: true)
            var restoredWeb = 0
            if fm.fileExists(atPath: webRoot.path) {
                let files = (try? fm.contentsOfDirectory(at: webRoot, includingPropertiesForKeys: nil)) ?? []
                for f in files where f.pathExtension.lowercased() == "json" {
                    let id = f.deletingPathExtension().lastPathComponent
                    guard let app = appsNow.first(where: { $0.id == id && !$0.isBuiltIn }) else { continue }
                    guard let json = try? String(contentsOf: f, encoding: .utf8), !json.isEmpty else { continue }
                    let ok = await HiddenWebStorage.writeLocalStorage(for: app, json: json)
                    if ok {
                        restoredWeb += 1
                        MiniAppWebViewPool.shared.evict(id)
                    }
                }
            }

            store.reload()
            statusText = "恢复完成：\(restoredApps) 个小程序文件、\(restoredWeb) 份页面数据（备份模式：\(meta.mode == "full" ? "完整" : "仅数据")）。请完全退出盒子再重新打开，让数据生效。"
        } catch {
            errorText = "恢复失败：\(error.localizedDescription)"
            statusText = nil
        }
    }

    private static func findMetaRoot(in extractDir: URL) -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: extractDir.appendingPathComponent("backup.json").path) {
            return extractDir
        }
        let items = (try? fm.contentsOfDirectory(at: extractDir, includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? []
        if let sub = items.first(where: {
            let isDir = (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return isDir && fm.fileExists(atPath: $0.appendingPathComponent("backup.json").path)
        }) {
            return sub
        }
        return extractDir
    }
}

// MARK: - Hidden WebView helpers for per-app localStorage snapshot / restore

@MainActor
final class HiddenWebStorage: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var pendingJS: String?
    private var completion: ((String?) -> Void)?
    private var timeoutWork: DispatchWorkItem?

    static func readLocalStorage(for app: MiniAppItem) async -> String? {
        let js = "(function(){var o={};for(var i=0;i<localStorage.length;i++){var k=localStorage.key(i);o[k]=localStorage.getItem(k);}return JSON.stringify(o);})()"
        let session = HiddenWebStorage()
        return await session.run(app: app, js: js)
    }

    static func writeLocalStorage(for app: MiniAppItem, json: String) async -> Bool {
        guard let data = json.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return false
        }
        guard let jsData = try? JSONSerialization.data(withJSONObject: obj, options: []),
              let raw = String(data: jsData, encoding: .utf8) else {
            return false
        }
        let safe = raw
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        let js = "(function(){var d=\(safe);localStorage.clear();for(var k in d){if(Object.prototype.hasOwnProperty.call(d,k)){localStorage.setItem(k,String(d[k]));}}return 'ok';})()"
        let session = HiddenWebStorage()
        let result = await session.run(app: app, js: js)
        return result == "ok"
    }

    private func run(app: MiniAppItem, js: String) async -> String? {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: config)
        wv.navigationDelegate = self
        self.webView = wv

        return await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            self.completion = { value in continuation.resume(returning: value) }
            self.pendingJS = js
            let work = DispatchWorkItem { [weak self] in self?.finish(nil) }
            self.timeoutWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
            wv.loadFileURL(app.entryURL, allowingReadAccessTo: app.rootURL)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let js = pendingJS else { return finish(nil) }
        pendingJS = nil
        webView.evaluateJavaScript(js) { [weak self] result, _ in
            self?.finish(result as? String)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(nil)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(nil)
    }

    private func finish(_ value: String?) {
        timeoutWork?.cancel()
        timeoutWork = nil
        let cb = completion
        completion = nil
        pendingJS = nil
        webView = nil
        cb?(value)
    }
}
