import Foundation

enum AppSettingKeys {
    static let threeFingerExit = "DamengBox.threeFingerExitEnabled"
    static let backupIntervalDays = "DamengBox.backupIntervalDays"
    static let autoBackupMode = "DamengBox.autoBackupMode"
    static let backupFolderBookmark = "DamengBox.backupFolderBookmark"
    static let backupFolderName = "DamengBox.backupFolderName"
    static let lastBackupAt = "DamengBox.lastBackupAt"
}

enum AppSettings {
    static var threeFingerExitEnabled: Bool {
        get { UserDefaults.standard.object(forKey: AppSettingKeys.threeFingerExit) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: AppSettingKeys.threeFingerExit) }
    }

    /// 0 = off, 1 = daily, 2 = every 2 days, 3 = every 3 days. Default 2.
    static var backupIntervalDays: Int {
        get {
            if UserDefaults.standard.object(forKey: AppSettingKeys.backupIntervalDays) == nil {
                return 2
            }
            return UserDefaults.standard.integer(forKey: AppSettingKeys.backupIntervalDays)
        }
        set { UserDefaults.standard.set(newValue, forKey: AppSettingKeys.backupIntervalDays) }
    }

    /// "data" (default, light) or "full" (includes mini-app files).
    static var autoBackupMode: String {
        get { UserDefaults.standard.string(forKey: AppSettingKeys.autoBackupMode) ?? "data" }
        set { UserDefaults.standard.set(newValue, forKey: AppSettingKeys.autoBackupMode) }
    }

    static var lastBackupAt: Date? {
        get { UserDefaults.standard.object(forKey: AppSettingKeys.lastBackupAt) as? Date }
        set {
            if let date = newValue {
                UserDefaults.standard.set(date, forKey: AppSettingKeys.lastBackupAt)
            } else {
                UserDefaults.standard.removeObject(forKey: AppSettingKeys.lastBackupAt)
            }
        }
    }

    static var backupFolderName: String? {
        get { UserDefaults.standard.string(forKey: AppSettingKeys.backupFolderName) }
        set {
            if let name = newValue {
                UserDefaults.standard.set(name, forKey: AppSettingKeys.backupFolderName)
            } else {
                UserDefaults.standard.removeObject(forKey: AppSettingKeys.backupFolderName)
            }
        }
    }

    static var backupFolderBookmark: Data? {
        get { UserDefaults.standard.data(forKey: AppSettingKeys.backupFolderBookmark) }
        set {
            if let data = newValue {
                UserDefaults.standard.set(data, forKey: AppSettingKeys.backupFolderBookmark)
            } else {
                UserDefaults.standard.removeObject(forKey: AppSettingKeys.backupFolderBookmark)
            }
        }
    }
}
