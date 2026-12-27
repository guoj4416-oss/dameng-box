import Foundation

struct MiniAppManifest: Codable {
    var id: String
    var name: String
    var icon: String?
    var iconFile: String?
    var version: String?
    var versionCode: Int?
    var orientation: String?
    var entry: String?
    var description: String?
    var category: String?
    var fullscreen: Bool?
    var showCloseButton: Bool?
    var defaultHeaders: [String: String]?
}

struct MiniAppItem: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: String
    let iconFile: String?
    let version: String
    let versionCode: Int?
    let orientation: String // "portrait" | "landscape" | "auto"
    let entryURL: URL
    let rootURL: URL
    let description: String
    let category: String
    let fullscreen: Bool
    let showCloseButton: Bool
    let defaultHeaders: [String: String]
    let isBuiltIn: Bool

    var orientationLabel: String {
        switch orientation.lowercased() {
        case "landscape": return "横屏"
        case "auto": return "自适应"
        default: return "竖屏"
        }
    }
}
