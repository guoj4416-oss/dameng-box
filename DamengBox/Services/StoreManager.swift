import Foundation
import Combine
import CryptoKit

/// One entry of the remote catalog (`catalog.json`).
struct StoreCatalogEntry: Codable, Identifiable, Equatable {
    var id: String
    var name: String?
    var icon: String?
    var iconUrl: String?
    var version: String?
    var versionCode: Int?
    var description: String?
    var category: String?
    var orientation: String?
    var fullscreen: Bool?
    var showCloseButton: Bool?
    var size: Int?
    var sha256: String?
    var zipUrl: String
    var updatedAt: String?

    var displayName: String {
        if let n = name, !n.isEmpty { return n }
        return id
    }

    var displayVersion: String {
        if let v = version, !v.isEmpty { return v }
        return "1.0.0"
    }

    var displayIcon: String {
        if let i = icon, !i.isEmpty { return i }
        return "🧩"
    }
}

struct StoreCatalogFile: Codable {
    var schema: Int?
    var updatedAt: String?
    var apps: [StoreCatalogEntry]
}

enum StoreEntryStatus {
    case updateAvailable
    case installedLatest
    case localNewer
    case builtInOnly
    case notInstalled
}

struct StoreRow: Identifiable {
    let entry: StoreCatalogEntry
    let status: StoreEntryStatus
    let installedVersion: String?
    var id: String { entry.id }
}

/// Fetches the remote catalog, compares versions against installed apps, and installs / updates via the existing import pipeline.
final class StoreManager: ObservableObject {
    static let catalogURLKey = "DamengBox.storeCatalogURL"

    @Published var catalogURLString: String
    @Published var rows: [StoreRow] = []
    @Published var isLoading = false
    @Published var busyIds: Set<String> = []
    @Published var lastError: String?
    @Published var statusMessage: String?
    @Published var lastSyncedAt: Date?

    private weak var appStore: MiniAppStore?
    private var catalogEntries: [StoreCatalogEntry] = []
    private var catalogBaseURL: URL?
    private var catalogQuery: String?
    private var didAutoCheck = false

    init() {
        let raw = UserDefaults.standard.string(forKey: Self.catalogURLKey) ?? ""
        let fixed = Self.normalizedCatalogURL(from: raw)
        catalogURLString = fixed
        // 自动修正旧版本保存的错误地址（如 ?sharecode=xxx/catalog.json）
        if !fixed.isEmpty && fixed != raw {
            UserDefaults.standard.set(fixed, forKey: Self.catalogURLKey)
        }
    }

    var updateCount: Int {
        rows.filter { $0.status == .updateAvailable }.count
    }

    var hasCatalogURL: Bool {
        !Self.normalizedCatalogURL(from: catalogURLString).isEmpty
    }

    func attach(_ store: MiniAppStore) {
        appStore = store
        refreshRows()
    }

    // MARK: - Catalog URL

    static func normalizedCatalogURL(from raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "https://" + s
        }
        // 兼容修复旧版本误拼出的 ".../?sharecode=xxx/catalog.json" 地址
        if s.contains("?"), s.lowercased().hasSuffix("/catalog.json") {
            s = String(s.dropLast("/catalog.json".count))
        }
        guard var comp = URLComponents(string: s) else { return s }
        // 只判断/修改 path，保留查询串（如托管站的 ?sharecode=...）
        if !comp.path.lowercased().hasSuffix(".json") {
            var path = comp.path
            if !path.hasSuffix("/") { path += "/" }
            path += "catalog.json"
            comp.path = path
        }
        return comp.string ?? s
    }

    func saveCatalogURL(_ raw: String) {
        let normalized = Self.normalizedCatalogURL(from: raw)
        catalogURLString = normalized
        UserDefaults.standard.set(normalized, forKey: Self.catalogURLKey)
    }

    // MARK: - Row building / version compare

    func refreshRows() {
        let installed = appStore?.apps ?? []
        rows = Self.buildRows(entries: catalogEntries, installed: installed)
    }

    private static func buildRows(entries: [StoreCatalogEntry], installed: [MiniAppItem]) -> [StoreRow] {
        var built: [StoreRow] = []
        for entry in entries {
            var status: StoreEntryStatus = .notInstalled
            var installedVersion: String? = nil
            if let app = installed.first(where: { $0.id == entry.id && !$0.isBuiltIn }) {
                installedVersion = app.version
                let cmp = compare(entry: entry, installed: app)
                if cmp > 0 {
                    status = .updateAvailable
                } else if cmp < 0 {
                    status = .localNewer
                } else {
                    status = .installedLatest
                }
            } else if installed.contains(where: { $0.id == entry.id && $0.isBuiltIn }) {
                status = .builtInOnly
            }
            built.append(StoreRow(entry: entry, status: status, installedVersion: installedVersion))
        }
        return built.sorted { rank($0.status) < rank($1.status) }
    }

    private static func rank(_ status: StoreEntryStatus) -> Int {
        switch status {
        case .updateAvailable: return 0
        case .notInstalled: return 1
        case .installedLatest: return 2
        case .localNewer: return 3
        case .builtInOnly: return 4
        }
    }

    /// Positive when the catalog entry is newer than the installed app.
    static func compare(entry: StoreCatalogEntry, installed: MiniAppItem) -> Int {
        if let cv = entry.versionCode, let iv = installed.versionCode, cv != iv {
            return cv > iv ? 1 : -1
        }
        return compareVersionStrings(entry.displayVersion, installed.version)
    }

    /// Numeric-aware version comparison: "1.10.0" > "1.9.0".
    static func compareVersionStrings(_ a: String, _ b: String) -> Int {
        let pa = a.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        let pb = b.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        let count = max(pa.count, pb.count)
        if count == 0 { return 0 }
        for i in 0..<count {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x > y ? 1 : -1 }
        }
        return 0
    }

    // MARK: - Catalog loading

    static func decodeCatalog(_ data: Data) throws -> [StoreCatalogEntry] {
        let decoder = JSONDecoder()
        if let file = try? decoder.decode(StoreCatalogFile.self, from: data) {
            return file.apps
        }
        if let array = try? decoder.decode([StoreCatalogEntry].self, from: data) {
            return array
        }
        throw NSError(
            domain: "DamengBox",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "catalog.json 格式不正确（需要 {apps:[...]} 或数组）"]
        )
    }

    func loadCatalog(showErrors: Bool = true) async {
        let normalized = Self.normalizedCatalogURL(from: catalogURLString)
        guard !normalized.isEmpty, let url = URL(string: normalized) else {
            if showErrors { lastError = "请先填写商店地址（catalog.json 的网址）" }
            return
        }
        isLoading = true
        if showErrors {
            lastError = nil
            statusMessage = nil
        }
        defer { isLoading = false }
        do {
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw NSError(
                    domain: "DamengBox",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "服务器返回 HTTP \(http.statusCode)"]
                )
            }
            let entries = try Self.decodeCatalog(data)
            catalogEntries = entries
            var baseComp = URLComponents(url: url, resolvingAgainstBaseURL: false)
            catalogQuery = baseComp?.percentEncodedQuery
            baseComp?.percentEncodedQuery = nil
            baseComp?.percentEncodedFragment = nil
            catalogBaseURL = baseComp?.url?.deletingLastPathComponent()
            refreshRows()
            lastSyncedAt = Date()
            if showErrors {
                statusMessage = entries.isEmpty ? "目录为空" : "已获取 \(entries.count) 个应用"
            }
        } catch {
            if showErrors {
                lastError = "读取商店目录失败：\(error.localizedDescription)"
            }
        }
    }

    /// Called once per app launch after attach; never surfaces network errors.
    func silentAutoCheckIfNeeded() async {
        guard !didAutoCheck else { return }
        didAutoCheck = true
        guard hasCatalogURL else { return }
        await loadCatalog(showErrors: false)
    }

    // MARK: - Install / update

    /// Streaming SHA-256 so multi-hundred-MB zips do not get loaded into memory at once.
    static func sha256Hex(ofFile url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Hosted storefronts (e.g. WorkBuddy Sites) authorize every file via `?sharecode=...`.
    /// If the catalog URL carried a query and the resolved zip URL has none, inherit it.
    private func appendingCatalogQueryIfNeeded(_ url: URL) -> URL {
        guard url.query == nil, let q = catalogQuery, !q.isEmpty else { return url }
        guard var comp = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        comp.percentEncodedQuery = q
        return comp.url ?? url
    }

    private func resolveZipURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return appendingCatalogQueryIfNeeded(url)
        }
        if let base = catalogBaseURL,
           let resolved = URL(string: trimmed, relativeTo: base)?.absoluteURL {
            return appendingCatalogQueryIfNeeded(resolved)
        }
        if let url = URL(string: trimmed) { return appendingCatalogQueryIfNeeded(url) }
        return nil
    }

    func install(_ entry: StoreCatalogEntry, overwrite: Bool) async {
        guard !busyIds.contains(entry.id) else { return }
        guard let zipURL = resolveZipURL(entry.zipUrl) else {
            lastError = "「\(entry.displayName)」的 zipUrl 无效"
            return
        }

        busyIds.insert(entry.id)
        lastError = nil
        statusMessage = nil
        defer { busyIds.remove(entry.id) }

        do {
            var request = URLRequest(url: zipURL, timeoutInterval: 60)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (downloadedURL, response) = try await URLSession.shared.download(for: request)
            defer { try? FileManager.default.removeItem(at: downloadedURL) }

            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw NSError(
                    domain: "DamengBox",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: "下载失败：HTTP \(http.statusCode)"]
                )
            }

            if let expected = entry.sha256?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !expected.isEmpty {
                let actual = try Self.sha256Hex(ofFile: downloadedURL)
                if actual != expected {
                    throw NSError(
                        domain: "DamengBox",
                        code: 3,
                        userInfo: [NSLocalizedDescriptionKey: "sha256 校验失败，文件可能损坏或被改动"]
                    )
                }
            }

            guard let store = appStore else {
                throw NSError(
                    domain: "DamengBox",
                    code: 4,
                    userInfo: [NSLocalizedDescriptionKey: "本地存储未就绪"]
                )
            }

            let outcome = try store.importZip(
                from: downloadedURL,
                overwriteExistingId: overwrite ? entry.id : nil
            )
            if let item = outcome.item {
                statusMessage = overwrite
                    ? "已更新「\(item.name)」到 \(item.version)"
                    : "已安装「\(item.name)」\(item.version)"
            } else if outcome.conflict != nil {
                throw NSError(
                    domain: "DamengBox",
                    code: 5,
                    userInfo: [NSLocalizedDescriptionKey: "存在同 ID 应用冲突，请到首页用 .zip 导入并选择处理方式"]
                )
            }
            refreshRows()
        } catch {
            lastError = "「\(entry.displayName)」处理失败：\(error.localizedDescription)"
            refreshRows()
        }
    }

    func updateAll() async {
        let targets = rows.filter { $0.status == .updateAvailable }
        for row in targets {
            await install(row.entry, overwrite: true)
        }
        refreshRows()
    }
}
