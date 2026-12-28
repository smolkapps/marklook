import Foundation

public struct MarkLookMaintenancePolicy: Codable, Equatable {
    public var enabled: Bool?
    public var title: String?
    public var message: String?

    public init(enabled: Bool? = nil, title: String? = nil, message: String? = nil) {
        self.enabled = enabled
        self.title = title
        self.message = message
    }
}

public struct MarkLookVersionPolicy: Codable, Equatable {
    public var app_id: String?
    public var min_supported_version: String
    public var latest_version: String
    public var blocked_versions: [String]?
    public var maintenance: MarkLookMaintenancePolicy?
    public var maintenance_mode: Bool?
    public var download_url: String?
    public var store_url_fallback: String?
    public var maintenance_title: String?
    public var maintenance_message: String?
    public var hard_update_title: String?
    public var hard_update_message: String?
    public var i18n: [String: [String: String]]?
}

public enum MarkLookVersionEvaluation: Equatable {
    case allowed(softUpdateVersion: String?, downloadURL: URL)
    case blocked(title: String, message: String, downloadURL: URL, isMaintenance: Bool)
}

public enum MarkLookVersionChecker {
    public static let expectedAppId = "marklook"
    public static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.1.4"
    }
    public static let defaultPolicyURL = URL(string: "https://smolkapps.com/api/versions/marklook.json")!
    public static let defaultDownloadURL = URL(string: "https://github.com/smolkapps/marklook/releases/latest")!
    private static let allowedDownloadHosts: Set<String> = [
        "smolkapps.com",
        "www.smolkapps.com",
        "github.com",
        "apps.apple.com",
    ]

    private static let promptedKey = "updateCheckPrompted"
    private static let autoCheckKey = "autoCheckUpdates"

    public static var hasPromptedForUpdateChecks: Bool {
        let d = UserDefaults(suiteName: MarkLookSettings.suiteName) ?? .standard
        return d.bool(forKey: promptedKey)
    }

    public static var autoCheckUpdates: Bool {
        get {
            let d = UserDefaults(suiteName: MarkLookSettings.suiteName) ?? .standard
            return d.object(forKey: autoCheckKey) as? Bool ?? true
        }
        set {
            let d = UserDefaults(suiteName: MarkLookSettings.suiteName) ?? .standard
            d.set(newValue, forKey: autoCheckKey)
            d.set(true, forKey: promptedKey)
        }
    }

    public static func validatedDownloadURL(_ raw: String?) -> URL {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let url = URL(string: raw),
              url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              let host = url.host?.lowercased(),
              allowedDownloadHosts.contains(host) else {
            return defaultDownloadURL
        }
        let path = url.path
        if host == "github.com" {
            let lowerPath = path.lowercased()
            guard lowerPath == "/smolkapps/marklook" || lowerPath.hasPrefix("/smolkapps/marklook/") else {
                return defaultDownloadURL
            }
        } else if host == "smolkapps.com" || host == "www.smolkapps.com" {
            let lowerPath = path.lowercased()
            guard lowerPath.isEmpty
                || lowerPath == "/"
                || lowerPath == "/marklook"
                || lowerPath.hasPrefix("/marklook/")
                || lowerPath == "/apps/marklook"
                || lowerPath.hasPrefix("/apps/marklook/") else {
                return defaultDownloadURL
            }
        }
        return url
    }

    public static func compareSemVer(_ lhs: String, _ rhs: String) -> Int {
        let cleanL = lhs.split(separator: "-").first.map(String.init) ?? lhs
        let cleanR = rhs.split(separator: "-").first.map(String.init) ?? rhs
        let partsL = cleanL.split(separator: ".").map { Int($0) ?? 0 }
        let partsR = cleanR.split(separator: ".").map { Int($0) ?? 0 }
        let count = max(partsL.count, partsR.count)
        for idx in 0..<count {
            let a = idx < partsL.count ? partsL[idx] : 0
            let b = idx < partsR.count ? partsR[idx] : 0
            if a < b { return -1 }
            if a > b { return 1 }
        }
        return 0
    }

    private static func localizedOverride(
        policy: MarkLookVersionPolicy,
        key: String,
        preferredLocale: String?
    ) -> String? {
        if let map = policy.i18n, let tag = preferredLocale ?? Bundle.main.preferredLocalizations.first {
            if let exact = map[tag]?[key], !exact.isEmpty {
                return exact
            }
            let lang = String(tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? Substring(tag))
            if let base = map[lang]?[key], !base.isEmpty {
                return base
            }
        }
        return nil
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    /// Evaluates a decoded policy. Returns `nil` unless `app_id` literally equals `"marklook"`.
    public static func evaluate(
        policy: MarkLookVersionPolicy,
        installedVersion: String = currentVersion,
        preferredLocale: String? = nil
    ) -> MarkLookVersionEvaluation? {
        guard let appId = policy.app_id, appId == expectedAppId else {
            return nil
        }

        let preferredURL = nonEmpty(policy.download_url) ?? nonEmpty(policy.store_url_fallback)
        let targetURL = validatedDownloadURL(preferredURL)

        let isMaintenance = (policy.maintenance?.enabled == true) || (policy.maintenance_mode == true)
        if isMaintenance {
            let title = localizedOverride(policy: policy, key: "maintenance_title", preferredLocale: preferredLocale)
                ?? nonEmpty(policy.maintenance?.title)
                ?? nonEmpty(policy.maintenance_title)
                ?? String(localized: "MarkLook Maintenance")
            let msg = localizedOverride(policy: policy, key: "maintenance_message", preferredLocale: preferredLocale)
                ?? nonEmpty(policy.maintenance?.message)
                ?? nonEmpty(policy.maintenance_message)
                ?? String(localized: "MarkLook update services are temporarily undergoing maintenance.")
            return .blocked(title: title, message: msg, downloadURL: targetURL, isMaintenance: true)
        }

        let isBlockedVersion = (policy.blocked_versions ?? []).contains(installedVersion)
        let isBelowMinimum = compareSemVer(installedVersion, policy.min_supported_version) < 0
        if isBlockedVersion || isBelowMinimum {
            let title = localizedOverride(policy: policy, key: "hard_update_title", preferredLocale: preferredLocale)
                ?? nonEmpty(policy.hard_update_title)
                ?? String(localized: "Update Required")
            let msg = localizedOverride(policy: policy, key: "hard_update_message", preferredLocale: preferredLocale)
                ?? nonEmpty(policy.hard_update_message)
                ?? String(localized: "Please install the latest version of MarkLook to continue using the preferences app.")
            return .blocked(title: title, message: msg, downloadURL: targetURL, isMaintenance: false)
        }

        if compareSemVer(installedVersion, policy.latest_version) < 0 {
            return .allowed(softUpdateVersion: policy.latest_version, downloadURL: targetURL)
        }
        return .allowed(softUpdateVersion: nil, downloadURL: targetURL)
    }

    /// Fetches remote policy. Returns `nil` on transient network/HTTP/decode error or mismatched `app_id`
    /// so cold offline launches stay fail-open without wiping an already-active blocked state.
    public static func checkRemote(
        url: URL = defaultPolicyURL,
        installedVersion: String = currentVersion
    ) async -> MarkLookVersionEvaluation? {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3.0
        cfg.timeoutIntervalForResource = 3.0
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3.0
        do {
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            let decoded = try JSONDecoder().decode(MarkLookVersionPolicy.self, from: data)
            return evaluate(policy: decoded, installedVersion: installedVersion)
        } catch {
            return nil
        }
    }
}
